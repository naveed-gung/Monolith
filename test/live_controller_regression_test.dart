import 'package:monolith/data/platform_channels/media_import_channel.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:monolith/src/app/state/app_controller.dart';
import 'package:monolith/src/core/models/music_models.dart';
import 'package:monolith/src/core/services/download_store.dart';
import 'package:monolith/src/core/services/local_media_service.dart';
import 'package:monolith/src/core/services/media_downloader.dart';
import 'package:monolith/src/core/services/media_downloader_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Player implements AudioPlayer {
  final ended = Completer<void>();
  final indexEvents = StreamController<int?>.broadcast(sync: true);
  List<AudioSource> sources = const [];
  int? selectedIndex;
  LoopMode selectedLoopMode = LoopMode.off;
  int loads = 0;
  int rewinds = 0;
  @override
  Future<void> seek(Duration? position, {int? index}) async {
    if (position == Duration.zero) rewinds++;
    if (index != null) {
      selectedIndex = index;
      indexEvents.add(index);
    }
  }

  double volumeAtPlay = -1;
  @override
  double volume = 1;
  @override
  bool playing = false;
  @override
  Duration? get duration => const Duration(seconds: 84);
  @override
  Stream<PlayerState> get playerStateStream => const Stream.empty();
  @override
  Stream<int?> get currentIndexStream => indexEvents.stream;
  @override
  Stream<Duration?> get durationStream => const Stream.empty();
  @override
  Stream<Duration> createPositionStream({
    int steps = 800,
    Duration minPeriod = const Duration(milliseconds: 16),
    Duration maxPeriod = const Duration(milliseconds: 200),
  }) => const Stream.empty();
  @override
  Future<Duration?> setAudioSources(
    List<AudioSource> audioSources, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
    ShuffleOrder? shuffleOrder,
  }) async {
    loads++;
    sources = audioSources;
    selectedIndex = initialIndex;
    indexEvents.add(initialIndex);
    return duration;
  }

  @override
  Future<void> removeAudioSourceRange(int start, int end) async {
    sources = [...sources]..removeRange(start, end);
  }

  @override
  Future<void> addAudioSources(List<AudioSource> audioSources) async {
    sources = [...sources, ...audioSources];
  }

  List<Object?> get queueIds => [
    for (final source in sources) (source as IndexedAudioSource).tag.id,
  ];

  @override
  Future<void> setLoopMode(LoopMode mode) async => selectedLoopMode = mode;

  void skipFromSystem(int index) {
    selectedIndex = index;
    indexEvents.add(index);
  }

  @override
  Future<void> setVolume(double value) async {
    volume = value;
  }

  @override
  Future<void> play() {
    playing = true;
    volumeAtPlay = volume;
    return ended.future;
  }

  @override
  Future<void> pause() async {
    playing = false;
  }

  @override
  Future<void> stop() async {
    playing = false;
  }

  @override
  Future<void> dispose() async {
    if (!ended.isCompleted) ended.complete();
    await indexEvents.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Store extends DownloadStore {
  _Store(this.root, this.tracks);
  final Directory root;
  List<Track> tracks;
  @override
  Future<List<Track>> loadTracksMergingDisk() async => tracks;
  @override
  Future<void> saveTracks(List<Track> value) async {
    tracks = value;
  }

  @override
  Future<Directory> getDownloadDirectory() async => root;
  @override
  Future<String?> resolveTrackPath(String? saved) async => saved;
  @override
  Future<Map<Object?, Object?>> readAudioMetadata(String path) async => {};
}

class _Media extends LocalMediaService {
  _Media([this.tracks = const []]);

  final List<Track> tracks;

  @override
  Future<LocalMediaSnapshot> loadTracks({
    bool retryRequest = false,
    bool requestPermission = true,
  }) async => LocalMediaSnapshot(permissionGranted: true, tracks: tracks);
}

class _Downloader implements MediaDownloader {
  final states = StreamController<DownloadState>.broadcast(sync: true);
  final result = Completer<DownloadResult>();
  String? processId;
  @override
  Stream<DownloadState> get onStateChanged => states.stream;
  @override
  Stream<DownloadProgress> get onProgress => const Stream.empty();
  @override
  Stream<DownloadError> get onError => const Stream.empty();
  @override
  Stream<LogMessage> get onLog => const Stream.empty();
  @override
  Future<InitResult> initialize({
    bool enableFFmpeg = true,
    bool enableAria2c = false,
  }) async => InitResult(success: true);
  @override
  Future<DownloadResult> download(DownloadRequest request) {
    processId = request.processId;
    return result.future;
  }

  @override
  Future<VideoInfo> getVideoInfo(String url) async =>
      VideoInfo(title: 'Fresh song', duration: 84);

  @override
  Future<bool> cancelDownload(String processId) async => false; // Provider still resolving metadata.
  @override
  void dispose() {
    states.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late _Player player;
  late _Store store;
  late _Downloader downloader;
  late MonolithController controller;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/connectivity_status'),
      (_) async => null,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/connectivity'),
      (_) async => ['wifi'],
    );
    root = await Directory.systemTemp.createTemp('monolith_live_regression');
    final audio = File('${root.path}/song.m4a')..writeAsBytesSync([1, 2, 3]);
    final track = Track(
      id: 'imported',
      title: 'Song',
      artist: 'Artist',
      album: 'Album',
      genre: '',
      duration: Duration.zero,
      colors: Track.paletteForSeed('song'),
      blurb: '',
      source: TrackSource.imported,
      filePath: audio.path,
    );
    player = _Player();
    downloader = _Downloader();
    controller = MonolithController(
      audioPlayer: player,
      downloadStore: store = _Store(root, [
        track,
        track.copyWith(
          id: 'second',
          filePath: audio.copySync('${root.path}/second.m4a').path,
        ),
      ]),
      localMediaService: _Media(),
      mediaDownloader: downloader,
    );
    await controller.whenReady;
  });
  tearDown(() async {
    controller.dispose();
    if (!downloader.result.isCompleted) {
      downloader.result.complete(
        DownloadResult(status: OperationStatus.cancelled),
      );
    }
    await Future<void>.delayed(Duration.zero);
    await root.delete(recursive: true);
  });
  test(
    'displayed queue BCAD plays C then A then D; Up Next keeps that queue',
    () async {
      final seed = controller.tracks.first;
      store.tracks = [
        for (final id in ['a', 'b', 'c', 'd']) seed.copyWith(id: id, title: id),
      ];
      await controller.refreshLibrary();
      final order = [
        for (final id in ['b', 'c', 'a', 'd'])
          controller.tracks.firstWhere((t) => t.id == id),
      ];
      controller.selectTrack(order[1], queue: order, autoplay: false);
      expect(controller.upNextTracks.map((t) => t.id), ['a', 'd']);
      controller.selectQueuedTrack(order[2]);
      expect(controller.upNextTracks.map((t) => t.id), ['d']);
      controller.previousTrack();
      expect(controller.currentTrack?.id, 'c');
      controller.nextTrack();
      expect(controller.currentTrack?.id, 'a');
      controller.nextTrack();
      expect(controller.currentTrack?.id, 'd');
      expect(controller.upNextTracks, isEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 30));
    },
  );

  group('queue and shuffle', () {
    List<Track> songs(String ids) => [
      for (final id in ids.split(''))
        controller.tracks.firstWhere((t) => t.id == id),
    ];
    String queue() => controller.queueTracks.map((t) => t.id).join();
    Future<void> settle(bool Function() done) async {
      for (var i = 0; i < 100 && !done(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(done(), isTrue);
    }

    setUp(() async {
      final seed = controller.tracks.first;
      store.tracks = [
        for (final id in 'abcdef'.split(''))
          seed.copyWith(
            id: id,
            title: id,
            artist: 'abc'.contains(id) ? 'One' : 'Two',
            filePath: File(
              '${root.path}/song.m4a',
            ).copySync('${root.path}/$id.m4a').path,
          ),
      ];
      await controller.refreshLibrary();
    });

    test('edits change what plays without reloading the song', () async {
      controller.selectTrack(songs('a').single, queue: songs('abcd'));
      await settle(() => player.queueIds.join() == 'abcd' && player.playing);
      final loads = player.loads;

      controller.playNext(songs('e'));
      expect(queue(), 'ebcd');
      controller.playLast(songs('f'));
      expect(queue(), 'ebcdf');
      controller.playNext(songs('d')); // Already queued: moves, no duplicate.
      expect(queue(), 'debcf');
      controller.moveInQueue(0, 2);
      expect(queue(), 'ebdcf');
      controller.removeFromQueue(songs('b').single);
      expect(queue(), 'edcf');
      controller.playNext(songs('a')); // The current song stays put.
      expect(queue(), 'edcf');

      await settle(() => player.queueIds.join() == 'aedcf');
      expect(player.loads, loads);
      player.skipFromSystem(1);
      expect(controller.currentTrack?.id, 'e');

      controller.clearQueue();
      expect(queue(), isEmpty);
      await settle(() => player.queueIds.join() == 'ae');
      expect(player.loads, loads);
      expect(player.playing, isTrue);
    });

    test('replaying an earlier song next does not leave a duplicate', () async {
      controller.selectTrack(songs('b').single, queue: songs('abc'));
      await settle(() => player.queueIds.join() == 'abc');
      controller.playNext(songs('a'));
      expect(queue(), 'ac');
      await settle(() => player.queueIds.join() == 'bac');
      expect(controller.currentTrack?.id, 'b');
    });

    test('shuffled collection keeps its songs and its original order', () {
      controller.playCollection(songs('bcde'), shuffle: true);
      expect(controller.shuffleEnabled, isTrue);
      final current = controller.currentTrack!.id;
      expect({current, ...queue().split('')}, {'b', 'c', 'd', 'e'});

      controller.playNext(songs('f'));
      expect(queue(), startsWith('f'));
      controller.toggleShuffle();
      expect(controller.shuffleEnabled, isFalse);
      expect(queue(), 'bcdef'.split(current).last);

      controller.playCollection(songs('bcde'), shuffle: true);
      controller.playCollection(songs('bcde'));
      expect(controller.shuffleEnabled, isFalse);
      expect(controller.currentTrack?.id, 'b');
      expect(queue(), 'cde');
    });

    test('shuffle keeps the same artist apart while it can', () {
      for (var run = 0; run < 30; run++) {
        controller.playCollection(songs('abde'), shuffle: true);
        final artists = [
          controller.currentTrack!.artist,
          ...controller.queueTracks.map((t) => t.artist),
        ];
        // Two of each artist: the first three always alternate.
        expect(artists[0], isNot(artists[1]));
        expect(artists[1], isNot(artists[2]));
      }
    });

    test('smart mixes count plays of device songs across restarts', () async {
      final device = [
        for (final (i, id) in ['x', 'y'].indexed)
          songs('a').single.copyWith(
            id: id,
            title: id,
            source: TrackSource.device,
            addedAt: DateTime(2026, 1, 1 + i),
          ),
      ];
      store.tracks = [];
      Future<MonolithController> start(_Player player) async {
        final c = MonolithController(
          audioPlayer: player,
          downloadStore: store,
          localMediaService: _Media(device),
          mediaDownloader: _Downloader(),
        );
        await c.whenReady;
        return c;
      }

      final p = _Player();
      final first = await start(p);
      expect(first.recentlyAdded.map((t) => t.id), ['y', 'x']);
      expect(first.neverPlayed, hasLength(2));
      first.selectTrack(
        first.tracks.firstWhere((t) => t.id == 'y'),
        queue: first.tracks.reversed,
      );
      await settle(() => p.playing);
      p.skipFromSystem(1); // The fake player only reports plays on a skip.
      expect(first.currentTrack?.id, 'x');
      first.dispose();

      final again = await start(_Player());
      expect(again.mostPlayed.map((t) => t.id), ['x']);
      expect(again.neverPlayed.map((t) => t.id), ['y']);
      again.dispose();
    });

    test(
      'shuffle, recents, favourites and playlists survive restart',
      () async {
        controller.toggleShuffle();
        controller.toggleFavorite(songs('c').single);
        controller.createEmptyPlaylist('Gym');
        controller.addTrackToPlaylist(
          track: songs('d').single,
          playlistName: 'Gym',
        );
        controller.addTrackToPlaylist(
          track: songs('a').single,
          playlistName: 'Gym',
        );
        expect(controller.renamePlaylist('Gym', 'Favorites'), isFalse);
        expect(controller.renamePlaylist('Favorites', 'Loved'), isFalse);
        expect(controller.renamePlaylist('Gym', ' Run '), isTrue);
        controller.selectTrack(songs('a').single);
        await settle(() => player.playing);
        player.skipFromSystem(1);
        final second = controller.currentTrack!.id;
        expect(controller.recentlyPlayed.first.id, second);
        await Future<void>.delayed(const Duration(milliseconds: 30));

        final restarted = MonolithController(
          audioPlayer: _Player(),
          downloadStore: store,
          localMediaService: _Media(),
          mediaDownloader: _Downloader(),
        );
        await restarted.whenReady;
        expect(restarted.shuffleEnabled, isTrue);
        expect(restarted.recentlyPlayed.first.id, second);
        expect(restarted.isFavorite(songs('c').single), isTrue);
        expect(restarted.tracksForPlaylist('Run').map((t) => t.id), ['d', 'a']);
        restarted.deletePlaylist('Run');
        restarted.deletePlaylist('Favorites');
        expect(restarted.playlistNames, ['Favorites']);
        expect(restarted.tracks, hasLength(6));
        restarted.dispose();
      },
    );
  });

  test(
    'lock-screen skip follows displayed queue and updates in-app selection',
    () async {
      final seed = controller.tracks.first;
      store.tracks = [
        for (final id in ['a', 'b', 'c', 'd'])
          seed.copyWith(
            id: id,
            title: id,
            filePath: File(
              '${root.path}/song.m4a',
            ).copySync('${root.path}/$id.m4a').path,
          ),
      ];
      await controller.refreshLibrary();
      final displayed = [
        for (final id in ['b', 'c', 'a', 'd'])
          controller.tracks.firstWhere((track) => track.id == id),
      ];
      controller.selectTrack(displayed[1], queue: displayed);
      for (
        var i = 0;
        i < 50 &&
            (player.sources.length != 4 ||
                (player.sources.first as IndexedAudioSource).tag.id != 'b');
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(
        player.sources.map((source) => (source as IndexedAudioSource).tag.id),
        ['b', 'c', 'a', 'd'],
      );
      expect(player.selectedIndex, 1);
      player.skipFromSystem(2);
      expect(controller.currentTrack?.id, 'a');
      expect(controller.upNextTracks.map((track) => track.id), ['d']);
      player.skipFromSystem(1);
      expect(controller.currentTrack?.id, 'c');
      controller.cycleRepeatMode();
      expect(player.selectedLoopMode, LoopMode.all);
      controller.toggleShuffle();
      for (
        var i = 0;
        i < 50 && (player.sources.first as IndexedAudioSource).tag.id != 'c';
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      final shuffledNext = controller.upNextTracks.first.id;
      expect((player.sources[1] as IndexedAudioSource).tag.id, shuffledNext);
      player.skipFromSystem(1);
      expect(controller.currentTrack?.id, shuffledNext);
    },
  );

  test(
    'history persists links, normalizes duplicates, and clearing does not delete audio',
    () async {
      const url = 'https://youtu.be/jNQXAC9IVRw';
      await controller.startAudioDownload(
        preview: const DownloadPreview(
          url: url,
          title: 'Remember me',
          suggestedFileName: 'song',
        ),
        fileName: 'song',
      );
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(controller.downloadHistory.single.title, 'Remember me');
      final prefs = await SharedPreferences.getInstance();
      expect(
        (jsonDecode(prefs.getString('download_history_v1')!) as List)
            .single['url'],
        url,
      );
      final restarted = MonolithController(
        audioPlayer: _Player(),
        downloadStore: store,
        localMediaService: _Media(),
        mediaDownloader: _Downloader(),
      );
      await restarted.whenReady;
      expect(restarted.downloadHistory.single.url, url);
      await restarted.clearDownloadHistory();
      restarted.dispose();
      expect(prefs.getString('download_history_v1'), '[]');
      expect(await File(controller.tracks.first.filePath!).exists(), isTrue);
      expect(
        downloadSourceKey(url),
        downloadSourceKey(
          'https://www.youtube.com/watch?v=jNQXAC9IVRw&list=ignored',
        ),
      );
    },
  );

  test(
    'history repairs a missing audio file without duplicating its library entry',
    () async {
      const url = 'https://www.youtube.com/watch?v=jNQXAC9IVRw';
      final original = controller.tracks.first.copyWith(
        id: 'missing',
        source: TrackSource.downloaded,
        sourceUrl: url,
      );
      store.tracks = [original];
      await controller.refreshLibrary();
      await File(original.filePath!).delete();
      expect(await controller.downloadedTrackForUrl(url), isNull);
      await controller.redownloadHistoryEntry(
        const DownloadHistoryEntry(title: 'Missing', url: url),
      );
      final fresh = File('${root.path}/repaired.m4a')
        ..writeAsBytesSync([1, 2, 3]);
      downloader.result.complete(
        DownloadResult(status: OperationStatus.success, outputPath: fresh.path),
      );
      for (
        var i = 0;
        i < 100 && controller.downloadTasks.any((t) => t.isActive);
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(controller.downloadedTracks.single.id, original.id);
      expect(controller.downloadedTracks.single.filePath, fresh.path);
    },
  );

  for (final succeeds in [false, true]) {
    test(
      'history replacement preserves old audio until valid success ($succeeds)',
      () async {
        const url = 'https://www.youtube.com/watch?v=jNQXAC9IVRw';
        final original = controller.tracks.first.copyWith(
          id: 'saved',
          source: TrackSource.downloaded,
          sourceUrl: url,
        );
        store.tracks = [original];
        await controller.refreshLibrary();
        const entry = DownloadHistoryEntry(title: 'Saved', url: url);
        await expectLater(
          controller.redownloadHistoryEntry(entry),
          throwsStateError,
        );
        expect(downloader.processId, isNull);
        await controller.redownloadHistoryEntry(entry, replaceExisting: true);
        expect(await File(original.filePath!).exists(), isTrue);
        final fresh = File('${root.path}/fresh.m4a')
          ..writeAsBytesSync([1, 2, 3]);
        downloader.result.complete(
          DownloadResult(
            status: succeeds ? OperationStatus.success : OperationStatus.error,
            outputPath: succeeds ? fresh.path : null,
            errorMessage: succeeds ? null : 'Source unavailable',
          ),
        );
        for (
          var i = 0;
          i < 100 && controller.downloadTasks.any((t) => t.isActive);
          i++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(await File(original.filePath!).exists(), !succeeds);
        expect(controller.downloadedTracks.single.id, original.id);
        expect(
          controller.downloadedTracks.single.filePath,
          succeeds ? fresh.path : original.filePath,
        );
        expect(controller.downloadedTracks.single.sourceUrl, url);
        expect(controller.downloadHistory.single.url, url);
      },
    );
  }

  test(
    'repeat defaults off and remembers each explicit choice on restart',
    () async {
      expect(controller.repeatMode, RepeatMode.off);
      for (final expected in [RepeatMode.all, RepeatMode.one, RepeatMode.off]) {
        controller.cycleRepeatMode();
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString('pref_repeat'), expected.name);
        final restarted = MonolithController(
          audioPlayer: _Player(),
          downloadStore: _Store(root, []),
          localMediaService: _Media(),
          mediaDownloader: _Downloader(),
        );
        await restarted.whenReady;
        expect(restarted.repeatMode, expected);
        restarted.dispose();
      }
    },
  );
  test(
    'import cancellation retains busy lock and preserves completed songs with failure reasons',
    () async {
      final native = Completer<Object?>();
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        const MethodChannel('monolith/media_import'),
        (call) async {
          if (call.method == 'importAllFromMusicLibrary') return native.future;
          return null;
        },
      );
      addTearDown(
        () => messenger.setMockMethodCallHandler(
          const MethodChannel('monolith/media_import'),
          null,
        ),
      );
      final work = controller.importAllFromMusicLibrary();
      await Future<void>.delayed(Duration.zero);
      await controller.cancelImport();
      expect(controller.isImportingAudio, isTrue);
      expect(await controller.importAllFromMusicLibrary(), isNull);
      final copied = File('${root.path}/copied.m4a')
        ..writeAsBytesSync([1, 2, 3]);
      native.complete([
        {
          'status': 'copied',
          'path': copied.path,
          'title': 'Kept song',
          'durationMs': 30000,
        },
        {'status': 'failed', 'title': 'Bad song', 'reason': 'Export timed out'},
      ]);
      final message = await work;
      expect(controller.tracks.any((t) => t.title == 'Kept song'), isTrue);
      expect(message, contains('Export timed out'));
      expect(controller.isImportingAudio, isFalse);
      expect(controller.importFailures.single.title, 'Bad song');
    },
  );
  test(
    'notification bridge construction does not replace the import progress handler',
    () async {
      final bridge = MediaImportChannel();
      var seen = 0;
      bridge.onProgress = (current, total, title) {
        seen = current;
      };
      MediaImportChannel(); // Notifications/storage used to replace the handler here.
      final reply = Completer<void>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            'monolith/media_import',
            const StandardMethodCodec().encodeMethodCall(
              const MethodCall('onImportProgress', {
                'current': 7,
                'total': 10,
                'title': 'Song',
              }),
            ),
            (_) => reply.complete(),
          );
      await reply.future;
      expect(seen, 7);
      bridge.onProgress = null;
    },
  );
  test(
    'audio is audible before play future completes and refresh preserves playback',
    () async {
      await controller.togglePlayback().timeout(const Duration(seconds: 1));
      expect(player.ended.isCompleted, isFalse);
      expect(player.volumeAtPlay, greaterThan(0));
      expect(player.playing, isTrue);
      controller.selectTrack(controller.tracks.last, openPlayer: false);
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(
        player.volumeAtPlay,
        greaterThan(0),
        reason:
            'Changing sources must not await song completion at zero volume.',
      );
      expect(player.volume, closeTo(0.84, 0.01));
      final initialLoads = player.loads;
      await controller.refreshLibrary();
      expect(player.loads, initialLoads);
      expect(player.playing, isTrue);
    },
  );
  test(
    'finishing a download adds it immediately without replacing the playing song',
    () async {
      await controller.togglePlayback();
      final playingId = controller.currentTrack!.id;
      final loads = player.loads;
      await controller.startAudioDownload(
        preview: const DownloadPreview(
          url: 'https://youtube.com/watch?v=test',
          title: 'Downloaded',
          suggestedFileName: 'Downloaded',
          duration: Duration(seconds: 19),
        ),
        fileName: 'Downloaded',
      );
      await Future<void>.delayed(Duration.zero);
      final finished = File('${root.path}/finished.m4a')
        ..writeAsBytesSync([1, 2, 3]);
      downloader.result.complete(
        DownloadResult(
          status: OperationStatus.success,
          outputPath: finished.path,
        ),
      );
      for (var i = 0; i < 30 && controller.downloadedTracks.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      for (var i = 0; i < 100 && player.sources.length != 3; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(controller.downloadedTracks.single.title, 'Downloaded');
      expect(controller.downloadedTracks.single.duration.inSeconds, 19);
      expect(controller.currentTrack!.id, playingId);
      expect(player.loads, greaterThan(loads));
      expect(player.sources.length, 3);
      expect(player.playing, isTrue);
      await controller.refreshLibrary();
      expect(controller.downloadedTracks.length, 1);
    },
  );

  test(
    'explicitly selecting the loaded song rewinds without reloading',
    () async {
      final loads = player.loads;
      controller.selectTrack(controller.currentTrack!, openPlayer: false);
      await Future<void>.delayed(Duration.zero);
      expect(player.rewinds, 1);
      expect(player.loads, loads);
      expect(player.playing, isTrue);
    },
  );

  test(
    'cancel during preparation is terminal and dismissed jobs cannot return',
    () async {
      await controller.startAudioDownload(
        preview: const DownloadPreview(
          url: 'https://youtube.com/watch?v=test',
          title: 'Test',
          suggestedFileName: 'Test',
        ),
        fileName: 'Test',
      );
      await Future<void>.delayed(Duration.zero);
      final id = controller.downloadTasks.single.processId;
      await controller.cancelDownload(id);
      expect(
        controller.downloadTasks.single.status,
        DownloadTaskStatus.cancelled,
      );
      downloader.states.add(
        DownloadState(processId: id, state: DownloadStateType.started),
      );
      expect(
        controller.downloadTasks.single.status,
        DownloadTaskStatus.cancelled,
      );
      controller.dismissDownloadTask(id);
      downloader.states.add(
        DownloadState(processId: id, state: DownloadStateType.completed),
      );
      downloader.result.complete(
        DownloadResult(status: OperationStatus.cancelled),
      );
      await Future<void>.delayed(Duration.zero);
      expect(controller.downloadTasks, isEmpty);
      expect(controller.downloadedTracks, isEmpty);
      expect(controller.offlineTracks.length, 2);
    },
  );
}
