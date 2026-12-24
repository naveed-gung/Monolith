import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import '../../../data/platform_channels/media_import_channel.dart';

import 'package:audio_session/audio_session.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart' hide RepeatMode;
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_background/just_audio_background.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/models/music_models.dart';
import '../theme/design_tokens.dart';
import '../../core/services/download_store.dart';
import '../../core/services/local_media_service.dart';
import '../../core/services/media_downloader.dart';
import '../../core/services/media_downloader_models.dart';
import '../../core/services/manual_audio_import_service.dart';
import '../../core/services/haptics_service.dart';

class MonolithController extends ChangeNotifier {
  // SharedPreferences keys
  static const _kTheme = 'pref_theme';
  static const _kAccent = 'pref_accent';
  static const _kWifi = 'pref_wifi_only';
  static const _kNormalize = 'pref_normalize';
  static const _kTransitions = 'pref_transitions';
  static const _kCanvas = 'pref_canvas';
  static const _kReduceEffects = 'pref_reduce_effects';
  static const _kHaptics = 'pref_haptics';
  static const _kEqEnabled = 'pref_eq_enabled';
  static const _kEqGains = 'pref_eq_gains';
  static const _kSeenImportPrompt = 'pref_seen_import_prompt';
  static const _kRepeat = 'pref_repeat';
  static const _kShuffle = 'pref_shuffle';
  static const _kRecent = 'pref_recently_played';
  static const _kDevicePlays = 'pref_device_play_counts';
  static const favoritesPlaylist = 'Favorites';
  static const _kPlaylists = 'pref_playlists_v1';
  static const _kDownloadHistory = 'download_history_v1';

  MonolithController({
    LocalMediaService? localMediaService,
    DownloadStore? downloadStore,
    AudioPlayer? audioPlayer,
    MediaDownloader? mediaDownloader,
    ManualAudioImportService? manualAudioImportService,
    MediaImportChannel? mediaImportChannel,
  }) : _mediaImport = mediaImportChannel ?? MediaImportChannel(),
       _localMediaService = localMediaService ?? LocalMediaService(),
       _downloadStore = downloadStore ?? DownloadStore(),
       _youtubeDL = mediaDownloader ?? MediaDownloader.platform(),
       _manualAudioImportService =
           manualAudioImportService ?? ManualAudioImportService() {
    // Attach the Android EQ to the pipeline (Android only); other platforms
    // get a plain player. An injected player (tests) is used as-is.
    _audioPlayer =
        audioPlayer ??
        AudioPlayer(
          audioPipeline: _supportsEqualizer
              ? AudioPipeline(androidAudioEffects: [_equalizer])
              : null,
        );
    _bindAudioPlayer();
    _bindDownloader();
    _bindConnectivity();
    _ready = _bootstrap();
  }

  /// Completes once preferences are loaded and the initial library scan has
  /// run. Used by the startup Apple Music import prompt so it only decides
  /// after the persisted "seen" flag is available.
  late final Future<void> _ready;
  Future<void> get whenReady => _ready;

  final LocalMediaService _localMediaService;
  final DownloadStore _downloadStore;
  late final AudioPlayer _audioPlayer;
  // Android-only graphic EQ; attached to the player pipeline on Android.
  final AndroidEqualizer _equalizer = AndroidEqualizer();
  final MediaDownloader _youtubeDL;
  final ManualAudioImportService _manualAudioImportService;
  final MediaImportChannel _mediaImport;
  bool _isCancellingImport = false;
  bool _nativeImportActive = false;
  bool get canCancelImport => _nativeImportActive && !_isCancellingImport;
  bool get isCancellingImport => _isCancellingImport;
  String? _lastImportSummary;
  String? get lastImportSummary => _lastImportSummary;
  List<ImportedItemResult> _importFailures = [];
  List<ImportedItemResult> get importFailures =>
      List.unmodifiable(_importFailures);
  SharedPreferences? _prefs;
  List<DownloadHistoryEntry> _downloadHistory = [];
  List<DownloadHistoryEntry> get downloadHistory =>
      List.unmodifiable(_downloadHistory);
  final Map<String, String> _replacementTrackIds = {};
  final Set<String> _historyRequests = {};

  String? _trackSourceUrl(Track track) {
    if (track.source != TrackSource.downloaded) return null;
    if (track.sourceUrl != null) return track.sourceUrl;
    // Older manifests kept the source's YouTube artwork URL, but not its link.
    final artwork = Uri.tryParse(track.artworkUrl ?? '');
    if (artwork?.host == 'i.ytimg.com' &&
        artwork!.pathSegments.length >= 2 &&
        const ['vi', 'vi_webp'].contains(artwork.pathSegments.first) &&
        RegExp(r'^[a-zA-Z0-9_-]{11}$').hasMatch(artwork.pathSegments[1])) {
      return 'https://www.youtube.com/watch?v=${artwork.pathSegments[1]}';
    }
    return null;
  }

  Future<Track?> downloadedTrackForUrl(String url) async {
    final key = downloadSourceKey(url);
    for (final track in _downloadedTracks) {
      final source = _trackSourceUrl(track);
      if (source == null || downloadSourceKey(source) != key) continue;
      final path = await _downloadStore.resolveTrackPath(track.filePath);
      if (path != null && await File(path).exists()) return track;
    }
    return null;
  }

  Future<void> _historyWrite = Future<void>.value();
  Future<void> _saveDownloadHistory(List<DownloadHistoryEntry> entries) async {
    final previous = _downloadHistory;
    _downloadHistory = entries;
    final write = _historyWrite.catchError((Object _) {}).then((_) async {
      final prefs = _prefs ??= await SharedPreferences.getInstance();
      if (!await prefs.setString(
        _kDownloadHistory,
        jsonEncode(entries.map((e) => e.toJson()).toList()),
      )) {
        throw StateError('Could not save download history.');
      }
    });
    _historyWrite = write;
    try {
      await write;
    } catch (_) {
      if (identical(_downloadHistory, entries)) _downloadHistory = previous;
      rethrow;
    } finally {
      if (!_isDisposed) notifyListeners();
    }
  }

  Future<void> clearDownloadHistory() => _saveDownloadHistory([]);

  Future<void> redownloadHistoryEntry(
    DownloadHistoryEntry entry, {
    bool replaceExisting = false,
  }) async {
    final key = downloadSourceKey(entry.url);
    if (!_historyRequests.add(key)) {
      throw StateError('This song is already being prepared.');
    }
    try {
      if (_downloadTasks.any(
        (t) =>
            downloadSourceKey(t.url) == key &&
            (t.isActive || t.status == DownloadTaskStatus.paused),
      )) {
        throw StateError('This song already has a download in progress.');
      }
      final existing = await downloadedTrackForUrl(entry.url);
      if (existing != null && !replaceExisting) {
        throw StateError('You already have this song.');
      }
      final knownTrack =
          existing ??
          _downloadedTracks.where((track) {
            final source = _trackSourceUrl(track);
            return source != null && downloadSourceKey(source) == key;
          }).firstOrNull;
      await _checkConnectivity();
      final preview = await inspectDownload(entry.url);
      await startAudioDownload(
        preview: preview,
        fileName: preview.suggestedFileName,
        replaceTrackId: knownTrack?.id,
      );
    } finally {
      _historyRequests.remove(key);
    }
  }

  late final StreamSubscription<PlayerState> _playerStateSubscription;
  late final StreamSubscription<int?> _playerIndexSubscription;
  late final StreamSubscription<Duration> _playerPositionSubscription;
  late final StreamSubscription<Duration?> _playerDurationSubscription;
  late final StreamSubscription<DownloadProgress> _downloadProgressSubscription;
  late final StreamSubscription<DownloadState> _downloadStateSubscription;
  late final StreamSubscription<DownloadError> _downloadErrorSubscription;
  late final StreamSubscription<LogMessage> _downloadLogSubscription;
  late final StreamSubscription<List<ConnectivityResult>>
  _connectivitySubscription;

  AppTab _currentTab = AppTab.library;
  LibraryCategory _selectedCategory = LibraryCategory.tracks;
  ThemePreference _themePreference = ThemePreference.system;
  AccentPreset _accentPreset = AccentSwatch.fallback;
  RepeatMode _repeatMode = RepeatMode.off;

  bool _isDisposed = false;
  String? _loadedTrackId;
  int _sourceGeneration = 0;
  int _queueRevision = 0;
  int _loadedQueueRevision = -1;
  List<String> _audioQueueIds = const [];
  final Set<String> _dismissedDownloadIds = {};
  final Set<String> _cancelledDownloadIds = {};
  int _refreshGeneration = 0;
  int _selectedTrackIndex = 0;
  bool _isPlaying = false;
  bool _shuffleEnabled = false;
  List<String>? _collectionQueue;
  final List<String> _shuffledQueue = [];
  Future<void> _queueSync = Future<void>.value();
  List<String> _recentIds = const [];

  /// Device songs have no manifest entry, so their play counts live in prefs.
  Map<String, int> _devicePlays = {};
  String _searchQuery = '';

  List<Track> _tracks = const [];
  List<Track> _deviceTracks = const [];
  List<Track> _downloadedTracks = const [];
  List<DownloadTaskInfo> _downloadTasks = const [];

  bool _isLibraryLoading = true;
  bool _hasLibraryPermission = false;
  String? _libraryError;
  bool _isImportingAudio = false;
  double? _importProgress;
  int _importCurrent = 0;
  int _importTotal = 0;
  String? _importStatus;
  bool _isDownloaderReady = false;
  String? _downloaderError;

  Duration _currentPosition = Duration.zero;
  Duration? _currentTrackDuration;
  bool _completionHandled = false;
  String? _lastRegisteredPlayId;

  /// Live playback position + [0,1] progress, exposed as listenables so the
  /// seek bar and time labels can repaint in isolation instead of rebuilding
  /// the whole shell on every position tick. This is the big heat/battery win:
  /// the position stream no longer calls notifyListeners().
  final ValueNotifier<Duration> positionListenable = ValueNotifier<Duration>(
    Duration.zero,
  );
  final ValueNotifier<double> progress = ValueNotifier<double>(0);

  List<ConnectivityResult> _connectivityResults = const [
    ConnectivityResult.wifi,
  ];

  bool _downloadsOnWifi = true;
  bool _normalizeAudio = true;
  bool _smoothTransitions = true;
  bool _immersiveCanvas = true;
  // When on, every BackdropFilter blur in the shell is replaced by a flat
  // translucent fill. Blur readback is the single most expensive GPU primitive
  // on older A-series chips (iPhone X / A11), so this is the biggest heat win on
  // low-power hardware. See [[project-release-103]] heat notes.
  bool _reduceVisualEffects = true;
  bool _hapticsEnabled = true;
  bool _equalizerEnabled = false;
  final HapticsService _haptics = HapticsService();
  bool _isPlayerOpen = false;
  bool _iosAppleMusicImportEnabled =
      defaultTargetPlatform != TargetPlatform.iOS;
  bool _hasSeenImportPrompt = false;
  final Set<String> _pauseRequestedProcessIds = <String>{};
  final Map<String, String> _fatalDownloadErrors = <String, String>{};
  final Map<String, Set<String>> _playlistTrackIds = {'Favorites': <String>{}};

  List<Track> get tracks => _tracks;

  AppTab get currentTab => _currentTab;
  LibraryCategory get selectedCategory => _selectedCategory;
  ThemePreference get themePreference => _themePreference;
  AccentPreset get accentPreset => _accentPreset;
  RepeatMode get repeatMode => _repeatMode;
  Track? get currentTrack => _tracks.isEmpty
      ? null
      : _tracks[_selectedTrackIndex.clamp(0, _tracks.length - 1)];
  bool get hasCurrentTrack => _tracks.isNotEmpty;
  bool get isPlaying => _isPlaying;
  bool get shuffleEnabled => _shuffleEnabled;
  Duration get currentTrackDuration =>
      _currentTrackDuration ?? currentTrack?.duration ?? Duration.zero;
  double get playbackProgress {
    final totalMilliseconds = currentTrackDuration.inMilliseconds;
    if (totalMilliseconds == 0) {
      return 0;
    }
    return (_currentPosition.inMilliseconds / totalMilliseconds).clamp(0, 1);
  }

  String get searchQuery => _searchQuery;
  bool get isOnline =>
      _connectivityResults.any((r) => r != ConnectivityResult.none);
  bool get downloadsOnWifi => _downloadsOnWifi;
  bool get normalizeAudio => _normalizeAudio;
  bool get smoothTransitions => _smoothTransitions;
  bool get immersiveCanvas => _immersiveCanvas;
  bool get reduceVisualEffects => _reduceVisualEffects;
  bool get hapticsEnabled => _hapticsEnabled;
  bool get isPlayerOpen => _isPlayerOpen;
  bool get supportsAppleMusicImportPrompt =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
  bool get isAppleMusicImportEnabled => _iosAppleMusicImportEnabled;

  /// Whether the one-time "Import from Apple Music" prompt should still be
  /// shown on iOS. False once dismissed/acted on (persisted) or off-platform.
  bool get shouldShowImportPrompt =>
      supportsAppleMusicImportPrompt && !_hasSeenImportPrompt;

  Future<void> markImportPromptSeen() async {
    if (_hasSeenImportPrompt) return;
    _hasSeenImportPrompt = true;
    await _prefs?.setBool(_kSeenImportPrompt, true);
  }

  /// Clear the "seen" flag so the first-visit Apple Music import prompt shows
  /// again on the next launch (used by the Settings re-trigger row).
  Future<void> resetImportPrompt() async {
    _hasSeenImportPrompt = false;
    await _prefs?.remove(_kSeenImportPrompt);
    notifyListeners();
  }

  bool get isLibraryLoading => _isLibraryLoading;
  bool get hasLibraryPermission => _hasLibraryPermission;
  String? get libraryError => _libraryError;
  bool get isImportingAudio => _isImportingAudio;
  double? get importProgress => _importProgress;
  int get importCurrent => _importCurrent;
  int get importTotal => _importTotal;
  String? get importStatus => _importStatus;

  Future<void> cancelImport() async {
    if (!canCancelImport) return;
    _isCancellingImport = true;
    _importStatus = 'Stopping import; keeping completed copies…';
    notifyListeners();
    try {
      await _mediaImport.cancelImport();
    } catch (_) {
      _isCancellingImport = false;
      _importStatus = 'Could not stop the import. Try again.';
      if (!_isDisposed) notifyListeners();
    }
    // Retain the busy lock until native code returns its completed copies.
  }

  bool get isDownloaderReady => _isDownloaderReady;
  String? get downloaderError => _downloaderError;
  List<DownloadTaskInfo> get downloadTasks => _downloadTasks;
  List<Track> get offlineTracks => _downloadedTracks;
  List<Track> get downloadedTracks => _downloadedTracks
      .where((track) => track.source == TrackSource.downloaded)
      .toList();

  // ── Smart playlists (computed; no storage of their own) ──────────────────
  static final DateTime _epoch = DateTime.fromMillisecondsSinceEpoch(0);
  List<Track> get recentlyAdded =>
      (tracks
              .where((t) => t.addedAt != null || t.source != TrackSource.device)
              .toList()
            ..sort(
              (a, b) => (b.addedAt ?? _epoch).compareTo(a.addedAt ?? _epoch),
            ))
          .take(50)
          .toList();
  List<Track> get mostPlayed =>
      tracks.where((t) => _playsOf(t) > 0).toList()
        ..sort((a, b) => _playsOf(b).compareTo(_playsOf(a)));
  List<Track> get neverPlayed => tracks.where((t) => _playsOf(t) == 0).toList();

  int _playsOf(Track track) => track.source == TrackSource.device
      ? _devicePlays[track.id] ?? 0
      : track.playCount;

  /// Last played first. Kept as IDs so device songs are remembered too.
  List<Track> get recentlyPlayed => _tracksFor(_recentIds);

  List<Track> _tracksFor(Iterable<String> ids) {
    final byId = {for (final track in tracks) track.id: track};
    return [for (final id in ids) ?byId[id]];
  }

  List<Track> tracksForArtist(String artist) {
    final key = artist.trim().toLowerCase();
    return tracks.where((t) => t.artist.trim().toLowerCase() == key).toList();
  }

  List<Track> tracksForAlbum(String album) {
    final key = album.toLowerCase();
    return tracks.where((t) => t.album.toLowerCase() == key).toList();
  }

  /// Bump play count + lastPlayed for a downloaded/imported track and persist.
  void _registerPlay(Track track) {
    _recentIds = [
      track.id,
      ..._recentIds.where((id) => id != track.id),
    ].take(50).toList();
    unawaited(_prefs?.setStringList(_kRecent, _recentIds));
    if (track.source == TrackSource.device) {
      _devicePlays[track.id] = (_devicePlays[track.id] ?? 0) + 1;
      unawaited(_prefs?.setString(_kDevicePlays, jsonEncode(_devicePlays)));
    }
    if (track.source != TrackSource.downloaded &&
        track.source != TrackSource.imported) {
      return;
    }
    final updated = track.copyWith(
      playCount: track.playCount + 1,
      lastPlayed: DateTime.now(),
    );
    _downloadedTracks = _downloadedTracks
        .map((t) => t.id == track.id ? updated : t)
        .toList(growable: false);
    // Keep both lists in step: a later duration save copies from _tracks and
    // would otherwise write the old play count back.
    _tracks = [for (final t in _tracks) t.id == track.id ? updated : t];
    unawaited(_downloadStore.saveTracks(_downloadedTracks));
  }

  List<String> get playlistNames =>
      _playlistTrackIds.keys.toList(growable: false);
  List<Track> tracksForPlaylist(String playlistName) {
    // Playlist order is the order songs were added, not library order.
    return _tracksFor(_playlistTrackIds[playlistName] ?? const {});
  }

  bool isFavorite(Track track) =>
      _playlistTrackIds[favoritesPlaylist]?.contains(track.id) ?? false;

  void toggleFavorite(Track track) {
    if (isFavorite(track)) {
      removeTrackFromPlaylist(track: track, playlistName: favoritesPlaylist);
    } else {
      addTrackToPlaylist(track: track, playlistName: favoritesPlaylist);
    }
  }

  /// False when the name is empty, taken, or the playlist is built in.
  bool renamePlaylist(String from, String to) {
    final name = to.trim();
    if (from == favoritesPlaylist ||
        name.isEmpty ||
        !_playlistTrackIds.containsKey(from) ||
        _playlistTrackIds.containsKey(name)) {
      return false;
    }
    final renamed = {
      for (final entry in _playlistTrackIds.entries)
        entry.key == from ? name : entry.key: entry.value,
    };
    _playlistTrackIds
      ..clear()
      ..addAll(renamed);
    _savePlaylists();
    notifyListeners();
    return true;
  }

  /// Removes the list only; its songs stay in the library.
  void deletePlaylist(String name) {
    if (name == favoritesPlaylist || _playlistTrackIds.remove(name) == null) {
      return;
    }
    _savePlaylists();
    notifyListeners();
  }

  Track? leadTrackForPlaylist(String playlistName) {
    final playlistTracks = tracksForPlaylist(playlistName);
    if (playlistTracks.isEmpty) {
      return null;
    }
    return playlistTracks.first;
  }

  bool get hasSearchFilters => _searchQuery.isNotEmpty;
  bool get hasPlayableTracks => tracks.any((track) => track.canPlay);

  ThemeMode get themeMode {
    switch (_themePreference) {
      case ThemePreference.system:
        return ThemeMode.system;
      case ThemePreference.light:
        return ThemeMode.light;
      case ThemePreference.dark:
        return ThemeMode.dark;
    }
  }

  String get queueLabel {
    switch (currentTrack?.source) {
      case TrackSource.mock:
        return 'Placeholder';
      case TrackSource.device:
        return 'On device';
      case TrackSource.downloaded:
        return 'Downloaded';
      case TrackSource.imported:
        return 'Imported';
      case null:
        return '';
    }
  }

  Duration get currentPosition => _currentPosition;

  List<Track> get highlightedTracks {
    return tracks.take(4).toList(growable: false);
  }

  List<String> get libraryArtists {
    final artists = <String>{};
    for (final track in tracks) {
      artists.add(track.artist);
    }
    return artists.toList(growable: false);
  }

  List<Track> get albumHighlights {
    final seen = <String>{};
    final albums = <Track>[];
    for (final track in tracks) {
      final albumKey = track.album.toLowerCase();
      if (seen.add(albumKey)) {
        albums.add(track);
      }
    }
    return albums;
  }

  List<Track> get searchResults {
    if (_searchQuery.isEmpty) {
      return tracks;
    }

    final query = _searchQuery.toLowerCase();
    return tracks.where((track) {
      final haystack = [
        track.title,
        track.artist,
        track.album,
        track.genre,
        track.blurb,
      ].join(' ').toLowerCase();
      return haystack.contains(query);
    }).toList();
  }

  List<Track> get upNextTracks {
    final queue = _queueIndicesForNavigation();
    if (queue.length <= 1) {
      return const [];
    }

    final currentPosition = queue.indexOf(_selectedTrackIndex);
    if (currentPosition == -1) {
      return const [];
    }

    final rotated = [
      ...queue.skip(currentPosition + 1),
      if (_repeatMode == RepeatMode.all) ...queue.take(currentPosition),
    ];

    if (_repeatMode == RepeatMode.one) return [tracks[_selectedTrackIndex]];

    return rotated.take(3).map((index) => tracks[index]).toList();
  }

  /// Everything after the current song in the order it will play.
  List<Track> get queueTracks {
    final queue = _queueIndicesForNavigation();
    final at = queue.indexOf(_selectedTrackIndex);
    if (at < 0) return const [];
    return [for (final index in queue.skip(at + 1)) tracks[index]];
  }

  /// Plays a whole collection: in order, or shuffled from a random song.
  void playCollection(Iterable<Track> collection, {bool shuffle = false}) {
    final playable = collection.where((t) => t.canPlay).toList();
    if (playable.isEmpty) return;
    if (_shuffleEnabled != shuffle) {
      _shuffleEnabled = shuffle;
      _queueRevision++;
      unawaited(_prefs?.setBool(_kShuffle, shuffle));
    }
    selectTrack(
      shuffle
          ? playable[math.Random().nextInt(playable.length)]
          : playable.first,
      queue: playable,
    );
  }

  void playNext(Iterable<Track> items) => _enqueue(items, next: true);

  void playLast(Iterable<Track> items) => _enqueue(items, next: false);

  void _enqueue(Iterable<Track> items, {required bool next}) {
    final currentId = currentTrack?.id;
    final ids = {
      for (final t in items)
        if (t.canPlay && t.id != currentId) t.id,
    };
    if (ids.isEmpty) return;
    final order = _playOrder..removeWhere(ids.contains);
    // indexOf is -1 when nothing is current, which inserts at the front.
    order.insertAll(
      next && currentId != null ? order.indexOf(currentId) + 1 : order.length,
      ids,
    );
    _setPlayOrder(order);
  }

  void removeFromQueue(Track track) {
    if (track.id == currentTrack?.id) return;
    _setPlayOrder(_playOrder..remove(track.id), removed: {track.id});
  }

  /// Moves an upcoming song. Both positions index into [queueTracks], and [to]
  /// is the final position.
  void moveInQueue(int from, int to) {
    final upcoming = [for (final t in queueTracks) t.id];
    if (from < 0 || from >= upcoming.length || from == to) return;
    final order = _playOrder;
    final played = order.take(order.length - upcoming.length).toList();
    final id = upcoming.removeAt(from);
    upcoming.insert(to.clamp(0, upcoming.length), id);
    _setPlayOrder([...played, ...upcoming]);
  }

  void clearQueue() {
    final upcoming = {for (final t in queueTracks) t.id};
    if (upcoming.isEmpty) return;
    _setPlayOrder(
      _playOrder..removeWhere(upcoming.contains),
      removed: upcoming,
    );
  }

  List<String> get _playOrder => [
    for (final index in _queueIndicesForNavigation()) tracks[index].id,
  ];

  void _setPlayOrder(List<String> order, {Set<String> removed = const {}}) {
    if (_shuffleEnabled) {
      // The unshuffled order survives, so turning shuffle off returns to it.
      final base = (_collectionQueue ?? [for (final t in tracks) t.id])
          .where((id) => !removed.contains(id))
          .toList();
      final known = base.toSet();
      _collectionQueue = [...base, ...order.where((id) => !known.contains(id))];
      _shuffledQueue
        ..clear()
        ..addAll(order);
    } else {
      _collectionQueue = order;
    }
    _queueRevision++;
    _queueSync = _queueSync.then((_) => _syncUpcoming());
    notifyListeners();
  }

  void selectTab(AppTab tab) {
    final nextCategory = switch (tab) {
      AppTab.library =>
        _selectedCategory == LibraryCategory.playlists
            ? LibraryCategory.tracks
            : _selectedCategory,
      AppTab.downloads =>
        _selectedCategory == LibraryCategory.playlists
            ? LibraryCategory.tracks
            : _selectedCategory,
      AppTab.songs => LibraryCategory.tracks,
      AppTab.search => _selectedCategory,
    };

    if (_currentTab == tab &&
        _selectedCategory == nextCategory &&
        !_isPlayerOpen) {
      return;
    }

    _currentTab = tab;
    _selectedCategory = nextCategory;
    _isPlayerOpen = false;
    notifyListeners();
  }

  void selectLibraryCategory(LibraryCategory category) {
    final nextTab =
        (_currentTab == AppTab.downloads || _currentTab == AppTab.songs)
        ? AppTab.library
        : _currentTab;

    if (_selectedCategory == category && nextTab == _currentTab) {
      return;
    }

    _selectedCategory = category;
    _currentTab = nextTab;
    notifyListeners();
  }

  void selectTrack(
    Track track, {
    bool openPlayer = false,
    bool autoplay = true,
    Iterable<Track>? queue,
  }) {
    final index = tracks.indexWhere((candidate) => candidate.id == track.id);
    if (index == -1) {
      return;
    }
    final nextQueue = queue?.map((t) => t.id).toSet().toList();
    if (nextQueue != null && !nextQueue.contains(track.id)) {
      nextQueue.insert(0, track.id);
    }
    final queueChanged = !listEquals(_collectionQueue, nextQueue);
    _collectionQueue = nextQueue;
    _shuffledQueue.clear();
    if (_shuffleEnabled) _resetShuffle(track.id);
    if (queueChanged || _shuffleEnabled) _queueRevision++;
    unawaited(
      _activateTrackIndex(index, openPlayer: openPlayer, autoplay: autoplay),
    );
  }

  void selectQueuedTrack(Track track) {
    final index = tracks.indexWhere((t) => t.id == track.id);
    if (index >= 0) {
      unawaited(_activateTrackIndex(index, openPlayer: true, autoplay: true));
    }
  }

  void openPlayer() {
    FocusManager.instance.primaryFocus?.unfocus();
    if (_isPlayerOpen || currentTrack == null) {
      return;
    }

    _isPlayerOpen = true;
    notifyListeners();
  }

  void closePlayer() {
    if (!_isPlayerOpen) {
      return;
    }

    _isPlayerOpen = false;
    notifyListeners();
  }

  Future<void> togglePlayback() async {
    if (currentTrack?.canPlay != true) {
      return;
    }

    if (_audioPlayer.playing) {
      await _audioPlayer.pause();
    } else {
      await _syncSelectedTrack(autoplay: true);
    }
  }

  void nextTrack({bool openPlayer = false}) {
    unawaited(_moveQueue(1, openPlayer: openPlayer, autoplay: true));
  }

  void previousTrack() {
    if (_currentPosition > const Duration(seconds: 8)) {
      unawaited(_audioPlayer.seek(Duration.zero));
      return;
    }
    unawaited(_moveQueue(-1, autoplay: _isPlaying));
  }

  void toggleShuffle() {
    _shuffleEnabled = !_shuffleEnabled;
    unawaited(_prefs?.setBool(_kShuffle, _shuffleEnabled));
    _shuffledQueue.clear();
    if (_shuffleEnabled) _resetShuffle(currentTrack?.id);
    _queueRevision++;
    if (_loadedTrackId != null) {
      unawaited(_syncSelectedTrack(autoplay: _audioPlayer.playing));
    }
    notifyListeners();
  }

  void cycleRepeatMode() {
    switch (_repeatMode) {
      case RepeatMode.off:
        _repeatMode = RepeatMode.all;
      case RepeatMode.all:
        _repeatMode = RepeatMode.one;
      case RepeatMode.one:
        _repeatMode = RepeatMode.off;
    }
    _prefs?.setString(_kRepeat, _repeatMode.name);
    unawaited(_audioPlayer.setLoopMode(_nativeLoopMode));
    notifyListeners();
  }

  LoopMode get _nativeLoopMode => switch (_repeatMode) {
    RepeatMode.off => LoopMode.off,
    RepeatMode.one => LoopMode.one,
    RepeatMode.all => LoopMode.all,
  };

  Future<void> setPlaybackProgress(double value) async {
    final totalDuration = currentTrackDuration;
    if (currentTrack?.canPlay != true || totalDuration == Duration.zero) {
      return;
    }

    final nextPosition = Duration(
      milliseconds: (totalDuration.inMilliseconds * value.clamp(0.0, 1.0))
          .round(),
    );
    await _audioPlayer.seek(nextPosition);
  }

  void setSearchQuery(String query) {
    final next = query.trimLeft();
    if (next == _searchQuery) {
      return;
    }
    _searchQuery = next;
    notifyListeners();
  }

  void clearSearchFilters() {
    _searchQuery = '';
    notifyListeners();
  }

  void setThemePreference(ThemePreference preference) {
    if (_themePreference == preference) return;
    _themePreference = preference;
    _prefs?.setString(_kTheme, preference.name);
    notifyListeners();
  }

  void setAccentPreset(AccentPreset preset) {
    if (_accentPreset == preset) return;
    _accentPreset = preset;
    _prefs?.setString(_kAccent, preset.name);
    notifyListeners();
  }

  void setDownloadsOnWifi(bool value) {
    if (_downloadsOnWifi == value) return;
    _downloadsOnWifi = value;
    _prefs?.setBool(_kWifi, value);
    notifyListeners();
  }

  void setNormalizeAudio(bool value) {
    if (_normalizeAudio == value) return;
    _normalizeAudio = value;
    _prefs?.setBool(_kNormalize, value);
    unawaited(_applyAudioVolume());
    notifyListeners();
  }

  void setSmoothTransitions(bool value) {
    if (_smoothTransitions == value) return;
    _smoothTransitions = value;
    _prefs?.setBool(_kTransitions, value);
    notifyListeners();
  }

  void setImmersiveCanvas(bool value) {
    if (_immersiveCanvas == value) return;
    _immersiveCanvas = value;
    _prefs?.setBool(_kCanvas, value);
    notifyListeners();
  }

  void setReduceVisualEffects(bool value) {
    if (_reduceVisualEffects == value) return;
    _reduceVisualEffects = value;
    _prefs?.setBool(_kReduceEffects, value);
    notifyListeners();
  }

  void setHapticsEnabled(bool value) {
    if (_hapticsEnabled == value) return;
    _hapticsEnabled = value;
    _haptics.enabled = value;
    _prefs?.setBool(_kHaptics, value);
    // Confirm the new state with a tap when turning it on.
    if (value) _haptics.tap(HapticStrength.selection);
    notifyListeners();
  }

  /// Fire a haptic tap for a user interaction (respects the global toggle).
  /// Call this from UI gesture handlers — never from audio/stream callbacks.
  void hapticTap([HapticStrength strength = HapticStrength.light]) =>
      _haptics.tap(strength);

  // ── Equalizer (Android only) ─────────────────────────────────────────────
  bool get _supportsEqualizer =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  bool get supportsEqualizer => _supportsEqualizer;
  bool get equalizerEnabled => _equalizerEnabled;
  AndroidEqualizer get equalizer => _equalizer;

  Future<void> setEqEnabled(bool value) async {
    _equalizerEnabled = value;
    _prefs?.setBool(_kEqEnabled, value);
    if (_supportsEqualizer) {
      await _equalizer.setEnabled(value);
    }
    notifyListeners();
  }

  /// Persist the current per-band gains (call after the user adjusts a band).
  Future<void> persistEqGains() async {
    if (!_supportsEqualizer) return;
    try {
      final params = await _equalizer.parameters;
      final gains = params.bands.map((b) => b.gain).toList();
      await _prefs?.setString(_kEqGains, jsonEncode(gains));
    } catch (_) {
      /* EQ not available */
    }
  }

  Future<void> _restoreEqualizer() async {
    if (!_supportsEqualizer) return;
    try {
      await _equalizer.setEnabled(_equalizerEnabled);
      final raw = _prefs?.getString(_kEqGains);
      if (raw == null) return;
      final gains = (jsonDecode(raw) as List)
          .cast<num>()
          .map((e) => e.toDouble())
          .toList();
      final params = await _equalizer.parameters;
      for (var i = 0; i < params.bands.length && i < gains.length; i++) {
        await params.bands[i].setGain(gains[i]);
      }
    } catch (_) {
      /* EQ not available */
    }
  }

  // Convenience wrappers so UI files don't need to import HapticStrength.
  void hapticSelection() => _haptics.tap(HapticStrength.selection);
  void hapticLight() => _haptics.tap(HapticStrength.light);
  void hapticMedium() => _haptics.tap(HapticStrength.medium);
  void hapticHeavy() => _haptics.tap(HapticStrength.heavy);

  // ── Audio helpers ──────────────────────────────────────────────────────

  Future<void> _applyAudioVolume() async {
    // Normalize: mild gain reduction (~−1.5 dB) to tame hot masters.
    await _audioPlayer.setVolume(_normalizeAudio ? 0.84 : 1.0);
  }

  Future<void> _checkConnectivity() async {
    if (!_downloadsOnWifi) return;
    final results = await Connectivity().checkConnectivity();
    if (results.any((r) => r == ConnectivityResult.wifi)) return;
    throw StateError(
      'Downloads are set to Wi-Fi only. Connect to Wi-Fi and try again.',
    );
  }

  Future<void> setAppleMusicImportEnabled(
    bool value, {
    bool retryPermissionRequest = false,
  }) async {
    if (!supportsAppleMusicImportPrompt) {
      return;
    }

    if (_iosAppleMusicImportEnabled == value &&
        (!value || _hasLibraryPermission || _deviceTracks.isNotEmpty)) {
      return;
    }

    _iosAppleMusicImportEnabled = value;

    if (!value && _deviceTracks.isEmpty && !_hasLibraryPermission) {
      return;
    }

    await refreshLibrary(
      retryPermissionRequest: value && retryPermissionRequest,
    );
  }

  Future<void> refreshLibrary({bool retryPermissionRequest = false}) async {
    final refreshGeneration = ++_refreshGeneration;
    _isLibraryLoading = true;
    notifyListeners();

    final previousTrackId = currentTrack?.id;
    try {
      final shouldLoadDeviceLibrary = !supportsAppleMusicImportPrompt;

      // Audio permission first: after a reinstall, songs in public
      // Music/Monolith belong to the old install and are only listable once
      // it is granted.
      final mediaSnapshot = await _localMediaService.loadTracks(
        retryRequest: retryPermissionRequest,
        requestPermission: shouldLoadDeviceLibrary,
      );
      // Merge in any audio files found on disk that aren't in the manifest, so
      // the library repopulates from surviving files after a reinstall (Task D).
      final storedTracks = await _downloadStore.loadTracksMergingDisk();

      if (refreshGeneration != _refreshGeneration) return;
      _downloadedTracks = storedTracks;
      _hasLibraryPermission =
          shouldLoadDeviceLibrary && mediaSnapshot.permissionGranted;
      _libraryError = shouldLoadDeviceLibrary ? mediaSnapshot.error : null;
      _deviceTracks = mediaSnapshot.tracks;
      _rebuildTracks(preferredTrackId: previousTrackId);

      await _syncSelectedTrack(autoplay: false);
    } catch (error) {
      _libraryError = 'Unable to refresh your library: $error';
    } finally {
      if (refreshGeneration == _refreshGeneration) {
        _isLibraryLoading = false;
        notifyListeners();
      }
    }
  }

  void clearLibraryError() {
    _libraryError = null;
    notifyListeners();
  }

  Future<String?> importAudioFiles() async {
    if (_isImportingAudio) {
      return null;
    }

    _isImportingAudio = true;
    notifyListeners();

    try {
      final pickedFiles = await _manualAudioImportService.pickAudioFiles();
      if (pickedFiles.isEmpty) {
        return null;
      }

      final previousTrackId = currentTrack?.id;
      final importedTracks = <Track>[];
      var failedCount = 0;

      for (var index = 0; index < pickedFiles.length; index++) {
        final pickedFile = pickedFiles[index];
        if (!pickedFile.hasReadableContent) {
          failedCount += 1;
          continue;
        }

        try {
          final safeFileName = _sanitizeImportedFileName(pickedFile.name);
          final storedFile = await _downloadStore.saveImportedAudio(
            preferredFileName: safeFileName,
            sourcePath: pickedFile.path,
            bytes: pickedFile.bytes,
          );
          final artworkFilePath = await _downloadStore.findArtworkForAudio(
            storedFile.path,
          );
          final displayTitle = _titleFromFileName(safeFileName);

          importedTracks.add(
            await _downloadStore.resolveMetadata(
              Track(
                id: 'import-${DateTime.now().microsecondsSinceEpoch}-$index',
                title: displayTitle,
                artist: 'Files import',
                album: 'Imported audio',
                genre: 'Imported audio',
                duration: Duration.zero,
                colors: Track.paletteForSeed(storedFile.path),
                blurb: 'Imported from Files for offline playback.',
                source: TrackSource.imported,
                filePath: storedFile.path,
                artworkFilePath: artworkFilePath,
                addedAt: DateTime.now(),
              ),
            ),
          );
        } catch (_) {
          failedCount += 1;
        }
      }

      if (importedTracks.isEmpty) {
        throw StateError(
          'No audio files were imported. Try exporting the audio to the Files app first.',
        );
      }

      _downloadedTracks = [
        ...importedTracks,
        ..._downloadedTracks.where(
          (existing) => importedTracks.every(
            (track) => track.filePath != existing.filePath,
          ),
        ),
      ];
      await _downloadStore.saveTracks(_downloadedTracks);

      _rebuildTracks(
        preferredTrackId: previousTrackId ?? importedTracks.first.id,
      );
      await _syncSelectedTrack(autoplay: false);
      notifyListeners();

      final importedCount = importedTracks.length;
      if (failedCount == 0) {
        return importedCount == 1
            ? 'Imported 1 audio file from Files.'
            : 'Imported $importedCount audio files from Files.';
      }

      return importedCount == 1
          ? 'Imported 1 audio file. $failedCount file(s) could not be added.'
          : 'Imported $importedCount audio files. $failedCount file(s) could not be added.';
    } catch (error) {
      final message = error is StateError
          ? error.message.toString()
          : 'Could not import audio from Files.';
      throw StateError(message);
    } finally {
      _isImportingAudio = false;
      notifyListeners();
    }
  }

  Future<String?> importFromMusicLibrary() => _importMusic(all: false);
  Future<String?> importAllFromMusicLibrary() => _importMusic(all: true);

  Future<String?> _importMusic({required bool all}) async {
    if (_isImportingAudio) return null;
    _isImportingAudio = true;
    _isCancellingImport = false;
    _nativeImportActive = true;
    _importProgress = null;
    _importCurrent = 0;
    _importTotal = 0;
    _importFailures = [];
    _lastImportSummary = null;
    _importStatus = all ? 'Scanning Music library…' : 'Select songs in Music…';
    notifyListeners();
    _mediaImport.onProgress = (current, total, title) {
      if (_isDisposed || !_isImportingAudio || _isCancellingImport) return;
      _importCurrent = current;
      _importTotal = total;
      _importProgress = total > 0 ? (current / total).clamp(0, 1) : null;
      _importStatus = '$current of $total · $title';
      notifyListeners();
    };
    try {
      final items = all
          ? await _mediaImport.importAllFromMusicLibrary()
          : await _mediaImport.pickFromMusicLibrary();
      if (_isDisposed) return null;
      final previousId = currentTrack?.id;
      final imported = <Track>[];
      final existingPaths = _downloadedTracks.map((t) => t.filePath).toSet();
      final existingIds = _downloadedTracks.map((t) => t.id).toSet();
      for (final item in items) {
        if (item.status != ImportedItemStatus.copied || item.path == null) {
          _importFailures.add(item);
          continue;
        }
        if (!existingPaths.add(item.path)) continue;
        final id = item.sourceId == null
            ? 'music-${DateTime.now().microsecondsSinceEpoch}-${imported.length}'
            : 'music-native-${item.sourceId}';
        if (!existingIds.add(id)) continue;
        imported.add(
          Track(
            id: id,
            title: item.title,
            artist: item.artist,
            album: 'Music library',
            genre: 'Imported audio',
            duration: Duration(milliseconds: item.durationMs),
            colors: Track.paletteForSeed(item.path!),
            blurb: 'Saved from your Music library for offline listening.',
            source: TrackSource.imported,
            filePath: item.path,
            artworkFilePath: await _downloadStore.findArtworkForAudio(
              item.path!,
            ),
            addedAt: DateTime.now(),
          ),
        );
      }
      if (imported.isNotEmpty) {
        _selectedCategory = LibraryCategory.tracks;
        _downloadedTracks = [...imported, ..._downloadedTracks];
        await _downloadStore.saveTracks(_downloadedTracks);
        _rebuildTracks(preferredTrackId: previousId);
        if (previousId == null) await _syncSelectedTrack(autoplay: false);
      }
      final failures = _importFailures.length;
      final detail = _importFailures
          .take(3)
          .map((item) => '${item.title}: ${item.reason ?? item.status.name}')
          .join('\n');
      _lastImportSummary = items.isEmpty && !_isCancellingImport
          ? (all
                ? 'No accessible local songs found. Download originals in Music or import from Files.'
                : 'No songs selected.')
          : '${_isCancellingImport ? 'Stopped. ' : ''}Imported ${imported.length} songs.'
                '${failures > 0 ? ' $failures could not be imported.\n$detail' : ''}';
      return _lastImportSummary;
    } catch (error) {
      final reason = error is PlatformException
          ? error.message ?? error.code
          : error.toString();
      _importFailures = [
        ImportedItemResult(status: ImportedItemStatus.failed, reason: reason),
      ];
      _lastImportSummary = 'Music import failed: $reason';
      return _lastImportSummary;
    } finally {
      _mediaImport.onProgress = null;
      _nativeImportActive = false;
      _isImportingAudio = false;
      _isCancellingImport = false;
      _importProgress = null;
      _importStatus = null;
      if (!_isDisposed) notifyListeners();
    }
  }

  Future<String> renameTrackMetadata({
    required Track track,
    required String title,
    String? artist,
    String? album,
  }) async {
    final resolvedTitle = title.trim().isEmpty ? track.title : title.trim();
    final resolvedArtist = artist == null || artist.trim().isEmpty
        ? track.artist
        : artist.trim();
    final resolvedAlbum = album == null || album.trim().isEmpty
        ? track.album
        : album.trim();

    final updatedTrack = track.copyWith(
      title: resolvedTitle,
      artist: resolvedArtist,
      album: resolvedAlbum,
    );

    final tIdx = _tracks.indexWhere((t) => t.id == track.id);
    if (tIdx != -1) {
      final updated = List<Track>.of(_tracks);
      updated[tIdx] = updatedTrack;
      _tracks = List.unmodifiable(updated);
    }

    if (track.source == TrackSource.downloaded ||
        track.source == TrackSource.imported) {
      final dIdx = _downloadedTracks.indexWhere((t) => t.id == track.id);
      if (dIdx != -1) {
        final updated = List<Track>.of(_downloadedTracks);
        updated[dIdx] = updatedTrack;
        _downloadedTracks = List.unmodifiable(updated);
      }
      await _downloadStore.saveTracks(_downloadedTracks);
    }

    notifyListeners();
    return 'Updated ${updatedTrack.title}.';
  }

  Future<String> deleteTrack(Track track) async {
    if (track.source == TrackSource.device) {
      return 'Device tracks cannot be deleted from Monolith yet.';
    }

    final previousTrackId = currentTrack?.id == track.id
        ? null
        : currentTrack?.id;
    _downloadedTracks = _downloadedTracks
        .where((existing) => existing.id != track.id)
        .toList(growable: false);
    await _downloadStore.saveTracks(_downloadedTracks);
    await _downloadStore.deleteArtifactsForTrack(track);
    _removeTrackFromPlaylists(track.id);

    _rebuildTracks(preferredTrackId: previousTrackId);
    await _syncSelectedTrack(autoplay: false);
    notifyListeners();
    return 'Removed ${track.title} from your library.';
  }

  String addTrackToPlaylist({
    required Track track,
    required String playlistName,
  }) {
    final normalizedName = playlistName.trim();
    if (normalizedName.isEmpty) {
      return 'Choose a playlist name first.';
    }

    final trackIds = _playlistTrackIds.putIfAbsent(
      normalizedName,
      () => <String>{},
    );
    final inserted = trackIds.add(track.id);
    _savePlaylists();
    notifyListeners();

    if (inserted) {
      return 'Added ${track.title} to $normalizedName.';
    }

    return '${track.title} is already in $normalizedName.';
  }

  Future<String> getDownloadDirectoryPath() async {
    final dir = await _downloadStore.getDownloadDirectory();
    return dir.path;
  }

  void createEmptyPlaylist(String name) {
    final n = name.trim();
    if (n.isEmpty) return;
    _playlistTrackIds.putIfAbsent(n, () => <String>{});
    _savePlaylists();
    notifyListeners();
  }

  String removeTrackFromPlaylist({
    required Track track,
    required String playlistName,
  }) {
    final trackIds = _playlistTrackIds[playlistName];
    if (trackIds == null) return 'Playlist not found.';
    trackIds.remove(track.id);
    _savePlaylists();
    notifyListeners();
    return 'Removed ${track.title} from $playlistName.';
  }

  Future<DownloadPreview> inspectDownload(String rawUrl) async {
    final url = rawUrl.trim();
    if (url.isEmpty) {
      throw StateError('Paste a media link first.');
    }

    await _ensureDownloaderReady();

    final info = await _youtubeDL.getVideoInfo(url);
    final title = (info.title == null || info.title!.trim().isEmpty)
        ? 'Downloaded audio'
        : info.title!.trim();

    return DownloadPreview(
      url: url,
      title: title,
      suggestedFileName: _sanitizeFileName(title),
      uploader: info.uploader,
      thumbnailUrl: info.thumbnail,
      duration: info.duration == null
          ? null
          : Duration(seconds: info.duration!),
      estimatedSizeBytes: _estimateDownloadSize(info),
    );
  }

  Future<void> startAudioDownload({
    required DownloadPreview preview,
    required String fileName,
    String? replaceTrackId,
  }) async {
    await _checkConnectivity();
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      unawaited(_mediaImport.requestNotificationPermission());
    }
    final sanitizedName = _sanitizeFileName(
      fileName.trim().isEmpty ? preview.suggestedFileName : fileName.trim(),
    );
    final processId = 'audio_${DateTime.now().microsecondsSinceEpoch}';
    if (replaceTrackId != null) {
      _replacementTrackIds[processId] = replaceTrackId;
    }

    final task = DownloadTaskInfo(
      processId: processId,
      url: preview.url,
      title: preview.title,
      fileName: sanitizedName,
      uploader: preview.uploader,
      thumbnailUrl: preview.thumbnailUrl,
      status: DownloadTaskStatus.ready,
      mediaDuration: preview.duration,
      totalBytes: preview.estimatedSizeBytes,
    );
    _upsertDownloadTask(task);
    unawaited(_runQueuedDownload(task));
  }

  Future<void> _runQueuedDownload(DownloadTaskInfo task) async {
    try {
      await _startManagedDownload(task);
    } catch (error) {
      _upsertDownloadTask(
        task.copyWith(
          status: DownloadTaskStatus.failed,
          errorMessage:
              'Download could not start. Check your connection and try again.',
        ),
      );
    }
  }

  Future<void> pauseDownload(String processId) async {
    final task = _downloadTaskById(processId);
    if (!task.canPause) {
      return;
    }

    _pauseRequestedProcessIds.add(processId);
    _upsertDownloadTask(
      task.copyWith(
        status: DownloadTaskStatus.paused,
        errorMessage: null,
        detailLog: _appendTaskLog(
          task.detailLog,
          'Download paused. Tap play to continue.',
          LogLevel.info,
        ),
      ),
    );

    final cancelled = await _youtubeDL.cancelDownload(processId);
    if (cancelled) {
      return;
    }

    _pauseRequestedProcessIds.remove(processId);
    _upsertDownloadTask(
      task.copyWith(
        status: DownloadTaskStatus.downloading,
        detailLog: _appendTaskLog(
          task.detailLog,
          'Pause failed. Download kept running.',
          LogLevel.warning,
        ),
      ),
    );
  }

  Future<void> resumeDownload(String processId) async {
    final task = _downloadTaskById(processId);
    if (!task.canResume) {
      return;
    }

    await _startManagedDownload(
      task.copyWith(
        status: DownloadTaskStatus.ready,
        eta: Duration.zero,
        errorMessage: null,
        detailLog: _appendTaskLog(
          task.detailLog,
          'Resuming download.',
          LogLevel.info,
        ),
      ),
    );
  }

  Future<void> retryDownload(String processId) async {
    final task = _downloadTaskById(processId);
    if (!task.canRetry) {
      return;
    }

    await _startManagedDownload(
      task.copyWith(
        status: DownloadTaskStatus.ready,
        progress: 0,
        eta: Duration.zero,
        errorMessage: null,
        detailLog: _appendTaskLog(
          task.detailLog,
          'Retrying download.',
          LogLevel.info,
        ),
      ),
    );
  }

  void dismissDownloadTask(String processId) {
    _dismissedDownloadIds.add(processId);
    unawaited(cancelDownload(processId));
    _downloadTasks = _downloadTasks
        .where((t) => t.processId != processId)
        .toList();
    notifyListeners();
  }

  void clearRecentDownloadTasks() {
    _downloadTasks = _downloadTasks
        .where((t) => t.isActive || t.status == DownloadTaskStatus.paused)
        .toList();
    notifyListeners();
  }

  Future<void> _startManagedDownload(DownloadTaskInfo task) async {
    // All entry points, including retry/resume, must enforce the same policy.
    await _checkConnectivity();
    _dismissedDownloadIds.remove(task.processId);
    _cancelledDownloadIds.remove(task.processId);
    _pauseRequestedProcessIds.remove(task.processId);
    _fatalDownloadErrors.remove(task.processId);
    _upsertDownloadTask(task);

    try {
      final key = downloadSourceKey(task.url);
      await _saveDownloadHistory([
        DownloadHistoryEntry(title: task.title, url: task.url),
        ..._downloadHistory.where((e) => downloadSourceKey(e.url) != key),
      ]);
    } catch (_) {
      _libraryError =
          'Download history could not be saved. Check available storage.';
    }
    await _ensureDownloaderReady();
    if (_cancelledDownloadIds.contains(task.processId)) return;
    final outputDirectory = await _downloadStore.getDownloadDirectory();
    if (_cancelledDownloadIds.contains(task.processId)) return;
    Directory? artworkDirectory;
    try {
      artworkDirectory = await _downloadStore.artworkDirectory();
    } catch (_) {
      // Artwork is decorative; the downloader falls back to a sidecar.
    }
    if (_cancelledDownloadIds.contains(task.processId)) return;
    final request = _buildAudioDownloadRequest(
      processId: task.processId,
      url: task.url,
      fileName: task.fileName,
      outputDirectoryPath: outputDirectory.path,
      artworkDirectoryPath: artworkDirectory?.path,
    );
    final preview = DownloadPreview(
      url: task.url,
      title: task.title,
      suggestedFileName: task.fileName,
      uploader: task.uploader,
      thumbnailUrl: task.thumbnailUrl,
      duration: task.mediaDuration,
      estimatedSizeBytes: task.totalBytes,
    );

    final result = await _runAudioDownloadWithRecovery(
      request: request,
      preview: preview,
      processId: task.processId,
    );
    if (_isDisposed || _cancelledDownloadIds.contains(task.processId)) return;
    final fatalError = _fatalDownloadErrors.remove(task.processId);
    final wasPauseRequested = _pauseRequestedProcessIds.remove(task.processId);
    if (result.status != OperationStatus.success || result.outputPath == null) {
      final failedTask = _downloadTaskById(task.processId);
      final nextStatus = fatalError != null
          ? DownloadTaskStatus.failed
          : wasPauseRequested
          ? DownloadTaskStatus.paused
          : result.status == OperationStatus.cancelled
          ? DownloadTaskStatus.cancelled
          : DownloadTaskStatus.failed;

      _upsertDownloadTask(
        failedTask.copyWith(
          status: nextStatus,
          errorMessage: nextStatus == DownloadTaskStatus.failed
              ? fatalError ??
                    result.errorMessage ??
                    failedTask.errorMessage ??
                    'Download failed.'
              : null,
        ),
      );
      return;
    }

    final hasValidAudioFile = await _downloadStore.hasValidAudioFile(
      result.outputPath!,
    );
    if (!hasValidAudioFile) {
      _upsertDownloadTask(
        _downloadTaskById(task.processId).copyWith(
          status: DownloadTaskStatus.failed,
          errorMessage: 'Download did not produce a playable audio file.',
        ),
      );
      return;
    }

    // Public audio can't carry image sidecars reliably; move them private.
    await _downloadStore.moveArtworkBeside(result.outputPath!);
    final artworkFilePath = await _downloadStore.findArtworkForAudio(
      result.outputPath!,
    );
    final replacementId = _replacementTrackIds[task.processId];
    final oldTrack = _downloadedTracks
        .where(
          (t) => t.id == replacementId && t.source == TrackSource.downloaded,
        )
        .firstOrNull;
    final track = Track(
      id: oldTrack?.id ?? 'download-${task.processId}',
      sourceUrl: task.url,
      playCount: oldTrack?.playCount ?? 0,
      lastPlayed: oldTrack?.lastPlayed,
      title: preview.title,
      artist: preview.uploader ?? 'Unknown source',
      album: 'Downloads',
      genre: 'Downloaded audio',
      duration: preview.duration ?? Duration.zero,
      colors: Track.paletteForSeed('${preview.title}-${preview.url}'),
      blurb:
          'Downloaded from ${Uri.tryParse(preview.url)?.host ?? preview.url}',
      source: TrackSource.downloaded,
      filePath: result.outputPath,
      artworkFilePath: artworkFilePath,
      artworkUrl: preview.thumbnailUrl,
      addedAt: DateTime.now(),
    );

    final nextTracks = [
      track,
      ..._downloadedTracks.where(
        (existing) =>
            existing.filePath != track.filePath && existing.id != oldTrack?.id,
      ),
    ];
    _fatalDownloadErrors.remove(task.processId);
    await _downloadStore.saveTracks(nextTracks);
    _downloadedTracks = nextTracks;
    await _localMediaService.scanMedia(result.outputPath!);

    final replacingCurrent =
        oldTrack != null && currentTrack?.id == oldTrack.id;
    final wasPlaying = _audioPlayer.playing;
    final resumePosition = _currentPosition;
    _rebuildTracks(preferredTrackId: currentTrack?.id ?? track.id);

    // INVARIANT: the download path has ZERO lyric dependency. Lyrics (.lrc
    // sidecar / embedded USLT) are read lazily at display time in the player,
    // never fetched here. A track must download, persist, and become playable
    // whether or not lyrics exist. If lyrics fetching is ever wired into a
    // download, it MUST be best-effort (try/catch, non-blocking) and must not
    // fail or delay the audio. See test/lyrics_download_independence_test.dart
    // and TASK C in MONOLITH_1.0.4.

    // Replace only after the new audio and manifest are safe; retain queue IDs.
    if (replacingCurrent) _loadedTrackId = null;
    await _syncSelectedTrack(autoplay: replacingCurrent && wasPlaying);
    if (replacingCurrent && currentTrack?.id == track.id) {
      await _audioPlayer.seek(
        resumePosition > currentTrackDuration ? Duration.zero : resumePosition,
      );
    }
    if (oldTrack != null && oldTrack.filePath != track.filePath) {
      try {
        await _downloadStore.deleteArtifactsForTrack(oldTrack);
      } catch (_) {
        _libraryError =
            'The new copy is saved, but the old file could not be removed.';
      }
    }
    _replacementTrackIds.remove(task.processId);

    _upsertDownloadTask(
      _downloadTaskById(task.processId).copyWith(
        status: DownloadTaskStatus.completed,
        progress: 1,
        outputPath: result.outputPath,
        errorMessage: null,
      ),
    );
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      unawaited(
        _mediaImport.updateDownloadNotification(
          id: task.processId,
          title: 'Download complete',
          body: '${track.title} is ready to play in Monolith',
          isComplete: true,
        ),
      );
    }
    notifyListeners();
  }

  Future<void> cancelDownload(String processId) async {
    _cancelledDownloadIds.add(processId);
    _pauseRequestedProcessIds.remove(processId);
    _upsertDownloadTask(
      _downloadTaskById(
        processId,
      ).copyWith(status: DownloadTaskStatus.cancelled, errorMessage: null),
    );
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      unawaited(_mediaImport.cancelDownloadNotification(processId));
    }
    await _youtubeDL.cancelDownload(processId);
  }

  Future<void> _moveQueue(
    int direction, {
    bool openPlayer = false,
    required bool autoplay,
  }) async {
    final queue = _queueIndicesForNavigation();
    if (queue.isEmpty) {
      return;
    }

    final currentPosition = queue.indexOf(_selectedTrackIndex);
    if (currentPosition == -1) {
      return;
    }

    var nextPosition = currentPosition;

    nextPosition = currentPosition + direction;

    if (nextPosition < 0) {
      nextPosition = _repeatMode == RepeatMode.all ? queue.length - 1 : 0;
    }

    if (nextPosition >= queue.length) {
      nextPosition = _repeatMode == RepeatMode.all ? 0 : queue.length - 1;
    }
    await _activateTrackIndex(
      queue[nextPosition],
      openPlayer: openPlayer,
      autoplay: autoplay,
    );
  }

  List<int> _queueIndicesForNavigation() {
    final byId = {for (var i = 0; i < tracks.length; i++) tracks[i].id: i};
    final ids = (_collectionQueue ?? tracks.map((t) => t.id))
        .where(byId.containsKey)
        .toList();
    if (!_shuffleEnabled) return ids.map((id) => byId[id]!).toList();
    // Preserve the visited order across refreshes and removals. New tracks go
    // at the end so Previous always reverses Next within this shuffle cycle.
    if (_shuffledQueue.isEmpty) _resetShuffle(currentTrack?.id);
    final wanted = ids.toSet();
    _shuffledQueue.removeWhere((id) => !wanted.contains(id));
    final known = _shuffledQueue.toSet();
    final added = ids.where((id) => !known.contains(id)).toList()
      ..shuffle(math.Random());
    _shuffledQueue.addAll(added);
    return _shuffledQueue.map((id) => byId[id]!).toList();
  }

  void _resetShuffle(String? currentId) {
    final ids =
        (_collectionQueue ?? tracks.map((t) => t.id))
            .where((id) => id != currentId)
            .toList()
          ..shuffle(math.Random());
    final order = [?currentId, ...ids];
    // Pure random clumps artists together. Swap in the next different artist
    // whenever two neighbours match, until only one artist is left.
    final artists = {for (final t in tracks) t.id: t.artist.toLowerCase()};
    for (var i = 1; i < order.length; i++) {
      final previous = artists[order[i - 1]];
      if (artists[order[i]] != previous) continue;
      final swap = order.indexWhere((id) => artists[id] != previous, i + 1);
      if (swap < 0) break;
      final id = order[i];
      order[i] = order[swap];
      order[swap] = id;
    }
    _shuffledQueue
      ..clear()
      ..addAll(order);
  }

  void _savePlaylists() {
    final prefs = _prefs;
    if (prefs == null) return;
    final payload = jsonEncode(
      _playlistTrackIds.map((name, ids) => MapEntry(name, ids.toList())),
    );
    unawaited(
      prefs
          .setString(_kPlaylists, payload)
          .then((saved) {
            if (!saved) throw StateError('Preferences could not be saved');
          })
          .catchError((Object error) {
            if (_isDisposed) return;
            _libraryError =
                'Could not save playlists. Check available storage and try again.';
            notifyListeners();
          }),
    );
  }

  Future<void> _bootstrap() async {
    await _loadPrefs();
    await _configureAudioSession();
    await _audioPlayer.setLoopMode(_nativeLoopMode);
    await refreshLibrary();
    if (!_prefs!.containsKey(_kDownloadHistory)) {
      final recovered = <String, DownloadHistoryEntry>{};
      for (final track in _downloadedTracks) {
        final url = _trackSourceUrl(track);
        if (url != null) {
          recovered.putIfAbsent(
            downloadSourceKey(url),
            () => DownloadHistoryEntry(title: track.title, url: url),
          );
        }
      }
      try {
        await _saveDownloadHistory(recovered.values.toList());
      } catch (_) {
        _libraryError = 'Download history could not be saved.';
      }
    }
    await _initializeDownloader();
  }

  Future<void> _loadPrefs() async {
    _prefs = await SharedPreferences.getInstance();
    final p = _prefs!;
    try {
      final decoded = jsonDecode(p.getString(_kDownloadHistory) ?? '[]');
      if (decoded is List) {
        _downloadHistory = [
          for (final entry in decoded)
            if (entry is Map &&
                entry['title'] is String &&
                entry['url'] is String &&
                const [
                  'https',
                  'http',
                ].contains(Uri.tryParse(entry['url'] as String)?.scheme))
              DownloadHistoryEntry(
                title: entry['title'] as String,
                url: entry['url'] as String,
              ),
        ];
      }
    } on FormatException {
      /* A damaged history must not block the library. */
    }

    final savedPlaylists = p.getString(_kPlaylists);
    if (savedPlaylists != null) {
      try {
        final decoded = jsonDecode(savedPlaylists);
        if (decoded is Map) {
          for (final entry in decoded.entries) {
            if (entry.key is String && entry.value is List) {
              _playlistTrackIds[entry.key as String] = (entry.value as List)
                  .whereType<String>()
                  .toSet();
            }
          }
        }
      } on FormatException {
        // Keep the damaged value for recovery; do not fail library startup.
      }
    }
    _repeatMode = RepeatMode.values.firstWhere(
      (mode) => mode.name == p.getString(_kRepeat),
      orElse: () => RepeatMode.off,
    );
    _shuffleEnabled = p.getBool(_kShuffle) ?? false;
    _recentIds = p.getStringList(_kRecent) ?? const [];
    try {
      _devicePlays = Map<String, int>.from(
        jsonDecode(p.getString(_kDevicePlays) ?? '{}') as Map,
      );
    } catch (_) {
      _devicePlays = {}; // Unreadable counts only cost the mixes their history.
    }
    _themePreference = ThemePreference.values.firstWhere(
      (e) => e.name == (p.getString(_kTheme) ?? ''),
      orElse: () => ThemePreference.system,
    );
    if (p.getInt('design_revision') != 3) {
      _themePreference = ThemePreference.light;
      await p.setString(_kTheme, 'light');
      await p.setInt('design_revision', 3);
    }
    _accentPreset = AccentPreset.values.firstWhere(
      (e) => e.name == (p.getString(_kAccent) ?? ''),
      orElse: () => AccentSwatch.fallback,
    );
    _downloadsOnWifi = p.getBool(_kWifi) ?? true;
    _normalizeAudio = p.getBool(_kNormalize) ?? true;
    _smoothTransitions = p.getBool(_kTransitions) ?? true;
    _immersiveCanvas = p.getBool(_kCanvas) ?? true;
    _reduceVisualEffects = p.getBool(_kReduceEffects) ?? true;
    _hapticsEnabled = p.getBool(_kHaptics) ?? true;
    _haptics.enabled = _hapticsEnabled;
    _equalizerEnabled = p.getBool(_kEqEnabled) ?? false;
    unawaited(_restoreEqualizer());
    _hasSeenImportPrompt = p.getBool(_kSeenImportPrompt) ?? false;
    notifyListeners();
  }

  Future<void> _configureAudioSession() async {
    try {
      final session = await AudioSession.instance;
      await session.configure(AudioSessionConfiguration.music());
    } catch (_) {
      // Platforms without an audio_session implementation (e.g. Windows
      // desktop, tests) keep OS-default audio behaviour.
    }
  }

  void _bindConnectivity() {
    _connectivitySubscription = Connectivity().onConnectivityChanged.listen((
      results,
    ) {
      _connectivityResults = results;
      notifyListeners();
    });
    unawaited(
      Connectivity().checkConnectivity().then((r) {
        _connectivityResults = r;
        notifyListeners();
      }),
    );
  }

  void _bindAudioPlayer() {
    _playerIndexSubscription = _audioPlayer.currentIndexStream.listen((index) {
      if (_isDisposed || index == null || index >= _audioQueueIds.length) {
        return;
      }
      final trackId = _audioQueueIds[index];
      final trackIndex = _tracks.indexWhere((track) => track.id == trackId);
      if (trackIndex < 0 ||
          (_selectedTrackIndex == trackIndex && _loadedTrackId == trackId)) {
        return;
      }
      _selectedTrackIndex = trackIndex;
      _loadedTrackId = trackId;
      _currentPosition = Duration.zero;
      positionListenable.value = Duration.zero;
      progress.value = 0;
      _currentTrackDuration = _tracks[trackIndex].duration;
      _completionHandled = false;
      if (_audioPlayer.playing && _lastRegisteredPlayId != trackId) {
        _lastRegisteredPlayId = trackId;
        _registerPlay(_tracks[trackIndex]);
      }
      notifyListeners();
    });
    _playerStateSubscription = _audioPlayer.playerStateStream.listen((state) {
      _isPlaying = state.playing;

      // Count a play once per track activation (when it actually starts), not
      // on every pause/resume — used by the "most/never played" smart lists.
      if (state.playing) {
        final track = currentTrack;
        if (track != null && track.id != _lastRegisteredPlayId) {
          _lastRegisteredPlayId = track.id;
          _registerPlay(track);
        }
      }

      if (state.processingState == ProcessingState.completed) {
        if (_completionHandled) {
          return;
        }
        _completionHandled = true;
        unawaited(_handleTrackCompletion());
      } else {
        _completionHandled = false;
      }

      notifyListeners();
    });

    _playerPositionSubscription = _audioPlayer
        .createPositionStream(
          minPeriod: const Duration(milliseconds: 250),
          maxPeriod: const Duration(milliseconds: 500),
        )
        .listen((position) {
          _currentPosition = position;
          positionListenable.value = position;
          final total = currentTrackDuration.inMilliseconds;
          progress.value = total == 0
              ? 0
              : (position.inMilliseconds / total).clamp(0.0, 1.0);
          // Intentionally NO notifyListeners() here — the seek bar and time labels
          // listen to positionListenable/progress and repaint on their own. Shell
          // rebuilds stay reserved for discrete events (play/pause, track change,
          // completion), so the SoC gets idle gaps back.
        });

    _playerDurationSubscription = _audioPlayer.durationStream.listen((
      duration,
    ) {
      _currentTrackDuration =
          duration ?? currentTrack?.duration ?? Duration.zero;
      if (duration != null && duration > Duration.zero) {
        _persistResolvedCurrentTrackDuration(duration);
      }
      // Total changed → recompute progress so the bar is correct immediately.
      final total = currentTrackDuration.inMilliseconds;
      progress.value = total == 0
          ? 0
          : (_currentPosition.inMilliseconds / total).clamp(0.0, 1.0);
      notifyListeners();
    });
  }

  void _bindDownloader() {
    _downloadProgressSubscription = _youtubeDL.onProgress.listen((progress) {
      final existingTask = _downloadTaskById(progress.processId);
      if (existingTask.status == DownloadTaskStatus.paused ||
          existingTask.status == DownloadTaskStatus.cancelled ||
          existingTask.status == DownloadTaskStatus.completed) {
        return;
      }

      _upsertDownloadTask(
        existingTask.copyWith(
          status: DownloadTaskStatus.downloading,
          progress: progress.progressFraction,
          eta: progress.eta,
          totalBytes: progress.totalBytes ?? existingTask.totalBytes,
          downloadSpeedBytesPerSecond: progress.speedBytesPerSecond,
        ),
      );

      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
        final pct = (progress.progressFraction * 100).round();
        final speed = progress.speedBytesPerSecond;
        final speedStr = (speed != null && speed > 0)
            ? (speed >= 1024 * 1024
                  ? ' · ${(speed / (1024 * 1024)).toStringAsFixed(1)} MB/s'
                  : ' · ${(speed / 1024).toStringAsFixed(0)} KB/s')
            : '';
        unawaited(
          _mediaImport.updateDownloadNotification(
            id: progress.processId,
            title: 'Downloading: ${existingTask.title}',
            body: '$pct%$speedStr',
          ),
        );
      }
    });

    _downloadStateSubscription = _youtubeDL.onStateChanged.listen((state) {
      final existingTask = _downloadTaskById(state.processId);
      final hasFatalFailure = _fatalDownloadErrors.containsKey(state.processId);
      final status = switch (state.state) {
        DownloadStateType.completed => DownloadTaskStatus.downloading,
        DownloadStateType.cancelled =>
          hasFatalFailure
              ? DownloadTaskStatus.failed
              : _pauseRequestedProcessIds.contains(state.processId)
              ? DownloadTaskStatus.paused
              : DownloadTaskStatus.cancelled,
        DownloadStateType.started => DownloadTaskStatus.downloading,
        DownloadStateType.unknown => DownloadTaskStatus.downloading,
      };

      if (existingTask.status == DownloadTaskStatus.completed) {
        return;
      }

      _upsertDownloadTask(
        existingTask.copyWith(
          status: status,
          errorMessage: status == DownloadTaskStatus.failed
              ? _fatalDownloadErrors[state.processId] ??
                    existingTask.errorMessage
              : null,
        ),
      );
    });

    _downloadErrorSubscription = _youtubeDL.onError.listen((error) {
      final existingTask = _downloadTaskById(error.processId);
      if (_pauseRequestedProcessIds.contains(error.processId) ||
          existingTask.status == DownloadTaskStatus.paused ||
          existingTask.status == DownloadTaskStatus.cancelled) {
        return;
      }

      final isFatalFailure = _looksLikeFatalDownloadFailure(error.error);
      final message = isFatalFailure
          ? _captureFatalDownloadError(error.processId, error.error)
          : error.error;

      if (isFatalFailure) {
        unawaited(_abortFailedDownload(error.processId));
      }

      _upsertDownloadTask(
        existingTask.copyWith(
          status: DownloadTaskStatus.failed,
          errorMessage: message,
          detailLog: _appendTaskLog(
            existingTask.detailLog,
            message,
            LogLevel.error,
          ),
        ),
      );
    });

    _downloadLogSubscription = _youtubeDL.onLog.listen((log) {
      final existingTask = _downloadTaskById(log.processId);
      final isTerminalFailure = _looksLikeFatalDownloadFailure(log.message);
      final message = isTerminalFailure
          ? _captureFatalDownloadError(log.processId, log.message)
          : log.message;
      final detailLog = _appendTaskLog(
        existingTask.detailLog,
        message,
        log.level,
      );

      if (isTerminalFailure &&
          existingTask.status != DownloadTaskStatus.failed &&
          existingTask.status != DownloadTaskStatus.completed &&
          existingTask.status != DownloadTaskStatus.cancelled) {
        unawaited(_abortFailedDownload(log.processId));
        _upsertDownloadTask(
          existingTask.copyWith(
            status: DownloadTaskStatus.failed,
            errorMessage: message,
            detailLog: detailLog,
          ),
        );
        return;
      }

      final metrics = _parseDownloadMetrics(log.message);

      _upsertDownloadTask(
        existingTask.copyWith(
          totalBytes: metrics.totalBytes ?? existingTask.totalBytes,
          downloadSpeedBytesPerSecond:
              metrics.speedBytesPerSecond ??
              existingTask.downloadSpeedBytesPerSecond,
          detailLog: detailLog,
        ),
      );
    });
  }

  DownloadRequest _buildAudioDownloadRequest({
    required String processId,
    required String url,
    required String fileName,
    required String outputDirectoryPath,
    String? artworkDirectoryPath,
  }) {
    return DownloadRequest(
      url: url,
      outputPath: outputDirectoryPath,
      outputTemplate: '$fileName.%(ext)s',
      format: 'bestaudio[acodec!=none]/bestaudio/best',
      noPlaylist: true,
      extractAudio: true,
      audioFormat: 'mp3',
      audioQuality: 0,
      embedThumbnail: true,
      embedMetadata: true,
      customOptions: {
        '--write-thumbnail': '',
        '--convert-thumbnails': 'jpg',
        '--no-playlist': '',
        '--extractor-retries': '3',
      },
      processId: processId,
      artworkDirectory: artworkDirectoryPath,
    );
  }

  Future<void> _initializeDownloader() async {
    if (kIsWeb) {
      _isDownloaderReady = false;
      _downloaderError = 'The downloader is unavailable on the web.';
      notifyListeners();
      return;
    }

    try {
      final initResult = await _youtubeDL.initialize(enableFFmpeg: true);
      _isDownloaderReady = initResult.success;
      _downloaderError = initResult.errorMessage;
    } catch (error) {
      _isDownloaderReady = false;
      _downloaderError =
          'The downloader is unavailable in this environment: $error';
    }
    notifyListeners();
  }

  Future<void> _ensureDownloaderReady() async {
    if (_isDownloaderReady) {
      return;
    }

    await _initializeDownloader();
    if (!_isDownloaderReady) {
      throw StateError(
        _downloaderError ?? 'The downloader could not be initialized.',
      );
    }
  }

  Future<DownloadResult> _runAudioDownloadWithRecovery({
    required DownloadRequest request,
    required DownloadPreview preview,
    required String processId,
  }) async {
    try {
      return await _youtubeDL.download(request);
    } catch (error) {
      return DownloadResult(
        status: OperationStatus.error,
        errorMessage: 'Download could not start: $error',
      );
    }
  }

  Future<void> _abortFailedDownload(String processId) async {
    if (_pauseRequestedProcessIds.contains(processId)) {
      return;
    }

    try {
      await _youtubeDL.cancelDownload(processId);
    } catch (_) {
      // Ignore cancellation failures for already-terminating processes.
    }
  }

  void _removeTrackFromPlaylists(String trackId) {
    for (final trackIds in _playlistTrackIds.values) {
      trackIds.remove(trackId);
    }
    _savePlaylists();
  }

  Future<void> _activateTrackIndex(
    int index, {
    required bool openPlayer,
    required bool autoplay,
  }) async {
    if (index < 0 || index >= tracks.length) {
      return;
    }

    _selectedTrackIndex = index;
    _currentPosition = Duration.zero;
    positionListenable.value = Duration.zero;
    progress.value = 0;
    _currentTrackDuration = currentTrack?.duration ?? Duration.zero;
    if (openPlayer) {
      FocusManager.instance.primaryFocus?.unfocus();
      _isPlayerOpen = true;
    }
    notifyListeners();

    if (autoplay && _loadedTrackId == currentTrack?.id) {
      await _audioPlayer.seek(Duration.zero);
    }
    await _syncSelectedTrack(autoplay: autoplay);
  }

  Future<void> _syncSelectedTrack({required bool autoplay}) async {
    final track = currentTrack;
    if (track != null &&
        _loadedTrackId == track.id &&
        _loadedQueueRevision == _queueRevision) {
      if (autoplay) _playLoadedTrack();
      return;
    }
    final generation = ++_sourceGeneration;
    final wasLoaded = _loadedTrackId == track?.id;
    final keepPlaying = wasLoaded && _audioPlayer.playing;
    final initialPosition = wasLoaded ? _currentPosition : Duration.zero;
    _loadedTrackId = null;
    _currentTrackDuration = track?.duration ?? Duration.zero;
    if (track == null || !track.canPlay) {
      await _audioPlayer.stop();
      return;
    }
    try {
      if (_loadedQueueRevision == _queueRevision &&
          _audioQueueIds.contains(track.id)) {
        await _audioPlayer.seek(
          Duration.zero,
          index: _audioQueueIds.indexOf(track.id),
        );
      } else {
        final built = await _buildSources(
          _queueIndicesForNavigation(),
          generation,
          requiredId: track.id,
        );
        if (built == null) return;
        final (ids, sources) = built;
        final selectedIndex = ids.indexOf(track.id);
        if (selectedIndex < 0) {
          throw StateError('The selected song is unavailable.');
        }
        if (generation != _sourceGeneration) return;
        _audioQueueIds = ids;
        _loadedQueueRevision = _queueRevision;
        await _audioPlayer.setAudioSources(
          sources,
          initialIndex: selectedIndex,
          initialPosition: initialPosition,
        );
      }
      if (generation != _sourceGeneration) return;
      _loadedTrackId = track.id;
      _libraryError = null;
      _currentTrackDuration = _audioPlayer.duration ?? track.duration;
      if (_currentTrackDuration! > Duration.zero) {
        _persistResolvedCurrentTrackDuration(_currentTrackDuration!);
      }
      final targetVolume = _normalizeAudio ? 0.84 : 1.0;
      await _audioPlayer.setVolume(
        (autoplay || keepPlaying) && _smoothTransitions
            ? targetVolume * 0.6
            : targetVolume,
      );
      if (autoplay || keepPlaying) {
        if (!_audioPlayer.playing) _playLoadedTrack();
        if (_smoothTransitions) {
          unawaited(_finishVolumeTransition(generation, targetVolume));
        }
      }
    } catch (error) {
      if (generation != _sourceGeneration) return;
      _loadedQueueRevision = -1;
      _audioQueueIds = const [];
      _isPlaying = false;
      _libraryError =
          'This audio could not be opened. Try importing it again from Music or Files.';
      debugPrint('Playback load failed for ${track.id}: $error');
    }
    notifyListeners();
  }

  /// Resolves playable files in order, skipping missing ones. Null when a newer
  /// load replaced this one; throws when [requiredId] has no file.
  Future<(List<String>, List<AudioSource>)?> _buildSources(
    List<int> indices,
    int generation, {
    String? requiredId,
  }) async {
    final sources = <AudioSource>[];
    final ids = <String>[];
    for (final candidate in [for (final i in indices) tracks[i]]) {
      if (!candidate.canPlay) continue;
      final path = await _downloadStore.resolveTrackPath(candidate.filePath);
      if (generation != _sourceGeneration) return null;
      final uri = path == null ? null : Uri.tryParse(path);
      final isMediaUri =
          uri?.scheme == 'content' || uri?.scheme == 'ipod-library';
      if (path == null || (!isMediaUri && !await File(path).exists())) {
        if (candidate.id == requiredId) {
          throw StateError('The original audio file is missing.');
        }
        continue;
      }
      if (candidate.id == requiredId && !isMediaUri) {
        await _downloadStore.readAudioMetadata(path);
      }
      ids.add(candidate.id);
      sources.add(
        AudioSource.uri(
          isMediaUri ? uri! : Uri.file(path),
          tag: _mediaItemForTrack(candidate.copyWith(filePath: path)),
        ),
      );
    }
    return generation == _sourceGeneration ? (ids, sources) : null;
  }

  /// Applies a queue edit to the native player without interrupting the song
  /// that is playing: only the part after it is replaced.
  Future<void> _syncUpcoming() async {
    final track = currentTrack;
    if (_isDisposed ||
        track == null ||
        _loadedTrackId != track.id ||
        _loadedQueueRevision == _queueRevision) {
      return; // Nothing loaded yet: the next play loads the edited queue.
    }
    final generation = _sourceGeneration;
    final revision = _queueRevision;
    final order = _queueIndicesForNavigation();
    final split = order.indexOf(_selectedTrackIndex);
    final at = _audioQueueIds.indexOf(track.id);
    final loaded = _audioQueueIds.toSet();
    final played = [
      for (final i in order.take(math.max(split, 0)))
        if (loaded.contains(tracks[i].id)) tracks[i].id,
    ];
    if (split >= 0 &&
        at >= 0 &&
        listEquals(played, _audioQueueIds.sublist(0, at))) {
      try {
        final built = await _buildSources(order.sublist(split + 1), generation);
        if (built == null || _isDisposed) return;
        if (currentTrack?.id == track.id) {
          final (ids, sources) = built;
          final end = _audioQueueIds.length;
          _audioQueueIds = [..._audioQueueIds.take(at + 1), ...ids];
          if (end > at + 1) {
            await _audioPlayer.removeAudioSourceRange(at + 1, end);
          }
          if (generation != _sourceGeneration) return;
          if (sources.isNotEmpty) await _audioPlayer.addAudioSources(sources);
          if (generation == _sourceGeneration) _loadedQueueRevision = revision;
          return;
        }
      } catch (error) {
        debugPrint('Queue edit fell back to a reload: $error');
        _loadedQueueRevision = -1;
      }
    }
    if (_isDisposed || generation != _sourceGeneration) return;
    await _syncSelectedTrack(autoplay: _audioPlayer.playing);
  }

  Future<void> _finishVolumeTransition(int generation, double target) async {
    for (var step = 1; step <= 6; step++) {
      await Future<void>.delayed(const Duration(milliseconds: 30));
      if (generation != _sourceGeneration) return;
      await _audioPlayer.setVolume(target * (0.6 + 0.4 * step / 6));
    }
  }

  void _playLoadedTrack() {
    // play() completes when playback stops, NOT when sound starts.
    unawaited(
      _audioPlayer.play().catchError((Object error) {
        if (_isDisposed) return;
        _isPlaying = false;
        _libraryError = 'Playback stopped. Select the song to try again.';
        _loadedTrackId = null;
        notifyListeners();
      }),
    );
  }

  MediaItem _mediaItemForTrack(Track track) {
    return MediaItem(
      id: track.id,
      album: track.album,
      title: track.title,
      artist: track.artist,
      genre: track.genre,
      duration: track.duration > Duration.zero ? track.duration : null,
      artUri: _artUriForTrack(track),
      extras: {
        'source': track.source.name,
        if (track.filePath != null) 'filePath': track.filePath,
      },
    );
  }

  Uri? _artUriForTrack(Track track) {
    final artworkFilePath = track.artworkFilePath;
    if (artworkFilePath != null && artworkFilePath.trim().isNotEmpty) {
      return Uri.file(artworkFilePath);
    }

    final artworkUrl = track.artworkUrl;
    if (artworkUrl != null && artworkUrl.trim().isNotEmpty) {
      return Uri.tryParse(artworkUrl);
    }

    return null;
  }

  void _persistResolvedCurrentTrackDuration(Duration duration) {
    final track = currentTrack;
    if (track == null ||
        track.id != _loadedTrackId ||
        track.duration == duration) {
      return;
    }

    final updatedTrack = track.copyWith(duration: duration);
    _tracks = [
      for (var index = 0; index < _tracks.length; index++)
        if (index == _selectedTrackIndex) updatedTrack else _tracks[index],
    ];

    if (track.source == TrackSource.downloaded ||
        track.source == TrackSource.imported) {
      _downloadedTracks = _downloadedTracks
          .map(
            (candidate) => candidate.id == track.id ? updatedTrack : candidate,
          )
          .toList(growable: false);
      unawaited(_downloadStore.saveTracks(_downloadedTracks));
    }
  }

  Future<void> _handleTrackCompletion() async {
    if (_repeatMode == RepeatMode.one) {
      await _audioPlayer.seek(Duration.zero);
      _playLoadedTrack();
      return;
    }

    final queue = _queueIndicesForNavigation();
    final currentQueueIndex = queue.indexOf(_selectedTrackIndex);
    final isLastTrack = currentQueueIndex == queue.length - 1;

    if (isLastTrack && _repeatMode == RepeatMode.off) {
      await _audioPlayer.pause();
      await _audioPlayer.seek(Duration.zero);
      return;
    }

    await _moveQueue(1, autoplay: true);
  }

  void _rebuildTracks({String? preferredTrackId}) {
    // Deliberate ordering (Task D1): downloaded/imported tracks first, device
    // library after. Within _downloadedTracks the order is newest-first — new
    // downloads are prepended at the source (see _startManagedDownload), and
    // disk-recovered orphans are appended after the known manifest entries by
    // loadTracksMergingDisk. This is intentional, not incidental.
    final localPaths = _downloadedTracks
        .map((t) => t.filePath)
        .whereType<String>()
        .toSet();
    final nextTracks = [
      ..._downloadedTracks,
      ..._deviceTracks.where((t) => !localPaths.contains(t.filePath)),
    ];
    final oldTrackId =
        preferredTrackId ??
        (_tracks.isNotEmpty
            ? _tracks[_selectedTrackIndex.clamp(0, _tracks.length - 1)].id
            : null);

    var queueChanged = _tracks.length != nextTracks.length;
    for (var i = 0; !queueChanged && i < _tracks.length; i++) {
      queueChanged =
          _tracks[i].id != nextTracks[i].id ||
          _tracks[i].filePath != nextTracks[i].filePath;
    }
    if (queueChanged) _queueRevision++;
    _tracks = nextTracks;
    final preferredIndex = oldTrackId == null
        ? -1
        : _tracks.indexWhere((track) => track.id == oldTrackId);
    _selectedTrackIndex = preferredIndex == -1 ? 0 : preferredIndex;
  }

  DownloadTaskInfo _downloadTaskById(String processId) {
    return _downloadTasks.firstWhere(
      (task) => task.processId == processId,
      orElse: () => DownloadTaskInfo(
        processId: processId,
        url: '',
        title: 'Download',
        fileName: 'audio',
        status: DownloadTaskStatus.ready,
      ),
    );
  }

  void _upsertDownloadTask(DownloadTaskInfo task) {
    if (_isDisposed || _dismissedDownloadIds.contains(task.processId)) return;
    if (_cancelledDownloadIds.contains(task.processId) &&
        task.status != DownloadTaskStatus.cancelled) {
      return;
    }
    final nextTasks = [..._downloadTasks];
    final existingIndex = nextTasks.indexWhere(
      (candidate) => candidate.processId == task.processId,
    );

    if (existingIndex == -1) {
      nextTasks.insert(0, task);
    } else {
      nextTasks[existingIndex] = task;
    }

    _downloadTasks = nextTasks;
    notifyListeners();
  }

  int? _estimateDownloadSize(VideoInfo info) {
    final durationInSeconds = info.duration;
    if (durationInSeconds == null || durationInSeconds <= 0) {
      return null;
    }

    final audioFormats =
        (info.formats ?? const <VideoFormat?>[])
            .whereType<VideoFormat>()
            .where(
              (format) =>
                  format.acodec != null &&
                  format.acodec != 'none' &&
                  (format.tbr ?? 0) > 0,
            )
            .toList()
          ..sort((left, right) => (right.tbr ?? 0).compareTo(left.tbr ?? 0));

    final bitrateKbps = audioFormats.isEmpty ? null : audioFormats.first.tbr;
    if (bitrateKbps == null || bitrateKbps <= 0) {
      return null;
    }

    final totalBits = durationInSeconds * bitrateKbps * 1000;
    return (totalBits / 8).round();
  }

  bool _looksLikeFatalDownloadFailure(String? message) {
    if (message == null || message.trim().isEmpty) {
      return false;
    }

    final lower = message.toLowerCase();
    return lower.contains('403') ||
        lower.contains('forbidden') ||
        lower.contains('challenge request') ||
        lower.contains('sign in to confirm you') ||
        lower.contains('unable to get player script') ||
        lower.contains('error solving') ||
        lower.contains('preprocessing: conversion failed') ||
        lower.contains('postprocessing: conversion failed');
  }

  String _captureFatalDownloadError(String processId, String message) {
    return _fatalDownloadErrors.putIfAbsent(
      processId,
      () => _normalizeFatalDownloadMessage(message),
    );
  }

  String _normalizeFatalDownloadMessage(String message) {
    final refusal = youtubeRefusalMessage(message);
    if (refusal != null) return refusal;

    final lower = message.toLowerCase();
    if (lower.contains('unable to get player script') ||
        lower.contains('error solving')) {
      return 'YouTube changed how this song is served. Update Monolith or import the audio from Files.';
    }

    if (lower.contains('preprocessing: conversion failed') ||
        lower.contains('postprocessing: conversion failed')) {
      return 'Audio conversion failed, so Monolith stopped the download before saving anything to your library.';
    }

    return message.trim();
  }

  _ParsedDownloadMetrics _parseDownloadMetrics(String line) {
    final sizeMatch = RegExp(
      r'of\s+(?:~\s*)?([0-9]+(?:\.[0-9]+)?)\s*([KMGT]?i?B)',
      caseSensitive: false,
    ).firstMatch(line);
    final speedMatch = RegExp(
      r'at\s+([0-9]+(?:\.[0-9]+)?)\s*([KMGT]?i?B)/s',
      caseSensitive: false,
    ).firstMatch(line);

    return _ParsedDownloadMetrics(
      totalBytes: sizeMatch == null
          ? null
          : _parseByteCount(sizeMatch.group(1)!, sizeMatch.group(2)!),
      speedBytesPerSecond: speedMatch == null
          ? null
          : _parseByteCount(speedMatch.group(1)!, speedMatch.group(2)!),
    );
  }

  int? _parseByteCount(String rawValue, String rawUnit) {
    final value = double.tryParse(rawValue);
    if (value == null) {
      return null;
    }

    final unit = rawUnit.toUpperCase();
    const multipliers = <String, int>{
      'B': 1,
      'KB': 1000,
      'MB': 1000 * 1000,
      'GB': 1000 * 1000 * 1000,
      'TB': 1000 * 1000 * 1000 * 1000,
      'KIB': 1024,
      'MIB': 1024 * 1024,
      'GIB': 1024 * 1024 * 1024,
      'TIB': 1024 * 1024 * 1024 * 1024,
    };

    final multiplier = multipliers[unit];
    if (multiplier == null) {
      return null;
    }

    return (value * multiplier).round();
  }

  String? _appendTaskLog(String? existing, String line, LogLevel level) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) {
      return existing;
    }

    final shouldKeep =
        level != LogLevel.info ||
        trimmed.contains('[download]') ||
        trimmed.contains('yt-dlp');
    if (!shouldKeep) {
      return existing;
    }

    final lines = [
      ...(existing?.split('\n').where((entry) => entry.trim().isNotEmpty) ??
          const <String>[]),
      trimmed,
    ];
    final collapsed = lines.length > 8
        ? lines.sublist(lines.length - 8)
        : lines;
    return collapsed.join('\n');
  }

  String _sanitizeFileName(String raw) {
    final compact = raw.replaceAll(RegExp(r'[<>:"/\\|?*]+'), ' ').trim();
    final normalized = compact.replaceAll(RegExp(r'\s+'), ' ');
    return normalized.isEmpty ? 'downloaded-audio' : normalized;
  }

  String _sanitizeImportedFileName(String raw) {
    final trimmed = raw.trim();
    final extensionIndex = trimmed.lastIndexOf('.');
    if (extensionIndex <= 0 || extensionIndex == trimmed.length - 1) {
      return _sanitizeFileName(trimmed);
    }

    final stem = _sanitizeFileName(trimmed.substring(0, extensionIndex));
    final extension = trimmed
        .substring(extensionIndex)
        .replaceAll(RegExp(r'[^A-Za-z0-9.]'), '')
        .toLowerCase();
    return '$stem$extension';
  }

  String _titleFromFileName(String fileName) {
    final extensionIndex = fileName.lastIndexOf('.');
    final stem = extensionIndex <= 0
        ? fileName
        : fileName.substring(0, extensionIndex);
    return stem.replaceAll(RegExp(r'[_-]+'), ' ');
  }

  @override
  void dispose() {
    _isDisposed = true;
    _sourceGeneration++;
    _refreshGeneration++;
    positionListenable.dispose();
    progress.dispose();
    unawaited(_audioPlayer.dispose());
    _playerStateSubscription.cancel();
    _playerIndexSubscription.cancel();
    _playerPositionSubscription.cancel();
    _playerDurationSubscription.cancel();
    _downloadProgressSubscription.cancel();
    _downloadStateSubscription.cancel();
    _downloadErrorSubscription.cancel();
    _downloadLogSubscription.cancel();
    _connectivitySubscription.cancel();
    _youtubeDL.dispose();
    super.dispose();
  }
}

class _ParsedDownloadMetrics {
  const _ParsedDownloadMetrics({this.totalBytes, this.speedBytesPerSecond});

  final int? totalBytes;
  final int? speedBytesPerSecond;
}
