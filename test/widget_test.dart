import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:monolith/src/app/state/app_controller.dart';
import 'package:monolith/src/app/monolith_app.dart';
import 'package:monolith/src/core/models/music_models.dart';
import 'package:monolith/src/core/services/download_store.dart';
import 'package:monolith/src/core/services/local_media_service.dart';
import 'package:monolith/src/core/services/manual_audio_import_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Platform-plugin stubs: no real plugins exist under the test binding, and
  // unhandled MissingPluginExceptions from controller bootstrap would fail
  // every test.
  SharedPreferences.setMockInitialValues({});
  TestWidgetsFlutterBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        const MethodChannel('dev.fluttercommunity.plus/connectivity_status'),
        (call) async => null,
      );
  TestWidgetsFlutterBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        const MethodChannel('dev.fluttercommunity.plus/connectivity'),
        (call) async => <String>['none'],
      );

  testWidgets('expanded import activity stays below narrow library header', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 900);
    addTearDown(() => _resetSurface(tester));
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
    final controller = await _buildTestController(tester);
    await tester.pumpWidget(MonolithApp(controller: controller));
    await tester.pumpAndSettle();
    final work = controller.importAllFromMusicLibrary();
    await tester.pump();
    final title = tester.getRect(find.text('Your library'));
    final activity = tester.getRect(
      find.byKey(const Key('activity-menu-button')).first,
    );
    expect(activity.top, greaterThan(title.bottom));
    expect(title.width, greaterThan(160));
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 125));
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const Key('activity-menu-button')).first);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Activity'), findsOneWidget);
    native.complete([]);
    await tester.pump();
    await work;
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('Songs sorted Z to A passes its visible order into playback', (
    tester,
  ) async {
    final controller = await _buildTestController(tester);
    controller.selectTab(AppTab.songs);
    await tester.pumpWidget(MonolithApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Sort songs'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Z → A'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Weightless Dreams').first);
    await tester.pumpAndSettle();
    expect(controller.currentTrack?.id, 'track-aether');
    expect(controller.upNextTracks.map((t) => t.id), ['track-luna']);
    controller.nextTrack();
    await tester.pumpAndSettle();
    expect(controller.currentTrack?.id, 'track-luna');
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });

  testWidgets('Monolith opens on the library page', (tester) async {
    final controller = await _buildTestController(tester);

    await tester.pumpWidget(MonolithApp(controller: controller));
    await tester.pumpAndSettle();

    expect(find.text('Downloads'), findsWidgets);
    expect(controller.currentTab, AppTab.library);
    expect(controller.selectedCategory, LibraryCategory.tracks);
    expect(controller.currentTrack?.title, 'Midnight Breeze');
    expect(controller.currentTrack?.artist, 'Luna Sol');
  });

  testWidgets('Downloads excludes imports and searches downloaded tracks', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(430, 1600);
    addTearDown(() => _resetSurface(tester));

    final controller = await _buildTestController(
      tester,
      downloadedTracks: const [
        Track(
          id: 'download-zulu',
          title: 'Zulu Wave',
          artist: 'North Echo',
          album: 'Offline Cuts',
          genre: 'Electronic',
          duration: Duration(minutes: 3, seconds: 14),
          colors: [Color(0xFF9FE3D8), Color(0xFF0D6E6E), Color(0xFF18212F)],
          blurb: 'Saved for offline listening.',
          source: TrackSource.downloaded,
        ),
        Track(
          id: 'import-aurora',
          title: 'Aurora Bloom',
          artist: 'Glass Fields',
          album: 'Imports',
          genre: 'Ambient',
          duration: Duration(minutes: 4, seconds: 2),
          colors: [Color(0xFFB8F2E6), Color(0xFF145DA0), Color(0xFF0C1B2A)],
          blurb: 'Imported from Files.',
          source: TrackSource.imported,
        ),
      ],
    );

    await tester.pumpWidget(MonolithApp(controller: controller));
    await tester.pumpAndSettle();

    controller.selectTab(AppTab.downloads);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('downloads-search-field')),
      'Zulu',
    );
    await tester.pumpAndSettle();

    expect(controller.offlineTracks.length, 2);
    expect(controller.downloadedTracks.length, 1);
    expect(find.text('Aurora Bloom'), findsNothing);
    expect(
      find.byKey(const Key('downloaded-track-download-zulu')),
      findsOneWidget,
    );
  });

  testWidgets('Mini deck opens the player overlay on a phone layout', (
    tester,
  ) async {
    await _setPhoneSurface(tester);
    addTearDown(() => _resetSurface(tester));

    final controller = await _buildTestController(tester);

    await tester.pumpWidget(MonolithApp(controller: controller));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('mini-player')), findsOneWidget);

    await tester.tap(find.byKey(const Key('mini-player')));
    await tester.pumpAndSettle();

    expect(controller.isPlayerOpen, isTrue);
    expect(find.byKey(const Key('player-overlay-sheet')), findsOneWidget);
    expect(find.byKey(const Key('player-deck')), findsOneWidget);
    expect(find.byKey(const Key('player-play-toggle')), findsOneWidget);
    // The tab bar stays mounted under the player, but nothing can reach it.
    expect(
      find.byKey(const Key('nav-search-icon')).hitTestable(),
      findsNothing,
    );
    controller.closePlayer();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('nav-search-icon')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Library narrow shell keeps the mini player flush to nav bar', (
    tester,
  ) async {
    await _setPhoneSurface(tester);
    addTearDown(() => _resetSurface(tester));

    final controller = await _buildTestController(tester);

    await tester.pumpWidget(MonolithApp(controller: controller));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('nav-library-icon')));
    await tester.pumpAndSettle();

    expect(find.text('Library'), findsWidgets);
    expect(find.text('Tracks'), findsWidgets);
    expect(find.byKey(const Key('mini-player')), findsOneWidget);

    final miniPlayerRect = tester.getRect(find.byKey(const Key('mini-player')));
    final navRect = tester.getRect(find.byKey(const Key('bottom-nav')));

    expect(navRect.top - miniPlayerRect.bottom >= 6, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Search screen still shows the mini deck for player access', (
    tester,
  ) async {
    await _setPhoneSurface(tester);
    addTearDown(() => _resetSurface(tester));

    final controller = await _buildTestController(tester);

    await tester.pumpWidget(MonolithApp(controller: controller));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('nav-search-icon')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('mini-player')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Settings page updates controller preferences', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(430, 1400);
    addTearDown(() => _resetSurface(tester));

    final controller = await _buildTestController(tester);

    await tester.pumpWidget(MonolithApp(controller: controller));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('nav-library-icon')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('settings-button')));
    await tester.pumpAndSettle();

    expect(find.text('Settings'), findsWidgets);

    await tester.tap(find.text('Dark').last);
    await tester.pumpAndSettle();
    expect(controller.themePreference, ThemePreference.dark);

    await tester.tap(find.byKey(const Key('normalize-audio-switch')));
    await tester.pumpAndSettle();
    expect(controller.normalizeAudio, isFalse);
  });

  testWidgets('Search filters tracks and opens matching result', (
    tester,
  ) async {
    final controller = await _buildTestController(tester);

    await tester.pumpWidget(MonolithApp(controller: controller));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('nav-search-icon')));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('search-field')), 'Luna');
    await tester.pump();
    expect(tester.testTextInput.isVisible, isTrue);

    expect(controller.currentTab, AppTab.search);
    expect(controller.searchResults, hasLength(1));
    expect(controller.searchResults.single.title, 'Midnight Breeze');

    await tester.tap(find.byKey(const Key('search-track-track-luna')));
    await tester.pumpAndSettle();

    expect(controller.currentTab, AppTab.search);
    expect(controller.isPlayerOpen, isTrue);
    expect(tester.testTextInput.isVisible, isFalse);
    // The tab bar stays mounted under the player, but nothing can reach it.
    expect(
      find.byKey(const Key('nav-search-icon')).hitTestable(),
      findsNothing,
    );
    expect(find.byKey(const Key('player-overlay-sheet')), findsOneWidget);
    expect(controller.currentTrack?.title, 'Midnight Breeze');
    expect(controller.currentTrack?.artist, 'Luna Sol');
  });

  test('Controller imports audio files into the offline library', () async {
    final controller = MonolithController(
      localMediaService: _FakeLocalMediaService(_sampleTracks),
      downloadStore: _FakeDownloadStore(const []),
      manualAudioImportService: _FakeManualAudioImportService([
        ImportedAudioFile(
          name: 'night-drive.mp3',
          bytes: Uint8List.fromList([0, 1, 2, 3]),
        ),
      ]),
    );

    await controller.whenReady;
    final message = await controller.importAudioFiles();

    expect(message, 'Imported 1 audio file from Files.');
    expect(
      controller.tracks.any(
        (track) =>
            track.source == TrackSource.imported &&
            track.title == 'night drive' &&
            track.canPlay,
      ),
      isTrue,
    );
  });
}

Future<void> _setPhoneSurface(WidgetTester tester) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(375, 812);
  await tester.pump();
}

Future<void> _resetSurface(WidgetTester tester) async {
  tester.view.resetPhysicalSize();
  tester.view.resetDevicePixelRatio();
  await tester.pump();
}

Future<MonolithController> _buildTestController(
  WidgetTester tester, {
  List<Track> downloadedTracks = const [],
}) async {
  // DownloadStore.loadTracksMergingDisk() streams real filesystem I/O
  // (Directory.list), which never completes inside the FakeAsync zone that
  // wraps testWidgets bodies. runAsync lifts the bootstrap onto the real
  // event loop so the disk scan can finish.
  final controller = await tester.runAsync(() async {
    final fresh = MonolithController(
      localMediaService: _FakeLocalMediaService(_sampleTracks),
      downloadStore: _FakeDownloadStore(downloadedTracks),
    );

    await fresh.whenReady;
    return fresh;
  });
  return controller!;
}

const _sampleTracks = [
  Track(
    id: 'track-luna',
    title: 'Midnight Breeze',
    artist: 'Luna Sol',
    album: 'Mock Album',
    genre: 'Ambient',
    duration: Duration(minutes: 4, seconds: 12),
    colors: [Color(0xFFB8F2E6), Color(0xFF0D6E6E), Color(0xFF18212F)],
    blurb: 'Breathing-room ambience with a polished studio sheen.',
    source: TrackSource.device,
  ),
  Track(
    id: 'track-aether',
    title: 'Weightless Dreams',
    artist: 'Aether Velocity',
    album: 'Mock Album',
    genre: 'Electronic',
    duration: Duration(minutes: 3, seconds: 45),
    colors: [Color(0xFF5CE1D8), Color(0xFF145DA0), Color(0xFF0C1B2A)],
    blurb: 'Low-gravity synthwork for late-night focus windows.',
    source: TrackSource.device,
  ),
];

class _FakeLocalMediaService extends LocalMediaService {
  _FakeLocalMediaService(this._tracks);

  final List<Track> _tracks;

  @override
  Future<LocalMediaSnapshot> loadTracks({
    bool retryRequest = false,
    bool requestPermission = true,
  }) async {
    return LocalMediaSnapshot(permissionGranted: true, tracks: _tracks);
  }

  @override
  Future<void> scanMedia(String path) async {}
}

class _FakeDownloadStore extends DownloadStore {
  _FakeDownloadStore(this._tracks)
    : _directory = Directory.systemTemp.createTempSync('monolith_test_');

  final Directory _directory;
  List<Track> _tracks;

  @override
  Future<Directory> getDownloadDirectory() async {
    return _directory;
  }

  @override
  Future<List<Track>> loadTracks() async {
    return _tracks;
  }

  @override
  Future<void> saveTracks(List<Track> tracks) async {
    _tracks = tracks;
  }

  @override
  Future<File> saveImportedAudio({
    required String preferredFileName,
    String? sourcePath,
    Uint8List? bytes,
  }) async {
    final file = File(
      '${_directory.path}${Platform.pathSeparator}$preferredFileName',
    );
    if (sourcePath != null && sourcePath.trim().isNotEmpty) {
      return File(sourcePath).copy(file.path);
    }

    await file.writeAsBytes(bytes!, flush: true);
    return file;
  }

  @override
  Future<String?> findArtworkForAudio(String audioFilePath) async {
    return null;
  }
}

class _FakeManualAudioImportService extends ManualAudioImportService {
  _FakeManualAudioImportService(this._files);

  final List<ImportedAudioFile> _files;

  @override
  Future<List<ImportedAudioFile>> pickAudioFiles() async {
    return _files;
  }
}
