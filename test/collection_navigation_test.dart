import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:monolith/src/app/monolith_app.dart';
import 'package:monolith/src/app/state/app_controller.dart';
import 'package:monolith/src/core/models/music_models.dart';
import 'package:monolith/src/core/services/download_store.dart';
import 'package:monolith/src/core/services/local_media_service.dart';
import 'package:monolith/src/features/library/presentation/collection_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestWidgetsFlutterBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(
    const MethodChannel('dev.fluttercommunity.plus/connectivity_status'),
    (call) async => null,
  );
  messenger.setMockMethodCallHandler(
    const MethodChannel('dev.fluttercommunity.plus/connectivity'),
    (call) async => <String>['none'],
  );
  setUp(() => SharedPreferences.setMockInitialValues({}));

  /// Pumps the app on a small phone, runs [body], then cleans up.
  void appTest(
    String name,
    Future<void> Function(WidgetTester, MonolithController) body,
  ) {
    testWidgets(name, (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final controller = (await tester.runAsync(() async {
        final c = MonolithController(
          localMediaService: _Media(),
          downloadStore: _Store(),
        );
        await c.whenReady;
        return c;
      }))!;
      try {
        await tester.pumpWidget(MonolithApp(controller: controller));
        await tester.pumpAndSettle();
        expect(controller.tracks, hasLength(6));
        await body(tester, controller);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox());
        controller.dispose();
      }
    });
  }

  appTest('collection pages open above the tab bar and back returns', (
    tester,
    controller,
  ) async {
    openCollection(
      tester.element(find.byType(Scaffold).first),
      CollectionKind.artist,
      'Artist A',
    );
    await tester.pumpAndSettle();
    expect(find.byType(CollectionPage), findsOneWidget);
    expect(find.byKey(const Key('bottom-nav')), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(CollectionPage), findsNothing);
    expect(controller.currentTab, AppTab.library);
  });

  appTest('tapping a tab leaves the open collection page', (
    tester,
    controller,
  ) async {
    openCollection(
      tester.element(find.byType(Scaffold).first),
      CollectionKind.album,
      'Album 1',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('nav-library-icon')));
    await tester.pumpAndSettle();
    expect(find.byType(CollectionPage), findsNothing);
  });

  appTest('back closes the player first, then the collection page', (
    tester,
    controller,
  ) async {
    openCollection(
      tester.element(find.byType(Scaffold).first),
      CollectionKind.artist,
      'Artist A',
    );
    await tester.pumpAndSettle();
    controller.openPlayer();
    await tester.pumpAndSettle();
    expect(controller.isPlayerOpen, isTrue);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(controller.isPlayerOpen, isFalse);
    expect(find.byType(CollectionPage), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(CollectionPage), findsNothing);
  });

  appTest('a page opened from the player goes back to the player', (
    tester,
    controller,
  ) async {
    controller.openPlayer();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Artist A').last);
    await tester.pumpAndSettle();
    expect(controller.isPlayerOpen, isFalse);
    expect(find.byType(CollectionPage), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    expect(controller.isPlayerOpen, isTrue);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(controller.isPlayerOpen, isFalse);
    expect(find.byType(CollectionPage), findsNothing);
  });

  appTest('both pages move during a page change, forward and back', (
    tester,
    controller,
  ) async {
    final home = find.text('Your library');
    final rest = tester.getTopLeft(home).dx;
    openCollection(tester.element(home), CollectionKind.artist, 'Artist A');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(tester.getTopLeft(home).dx, lessThan(rest));
    await tester.pumpAndSettle();

    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(tester.getTopLeft(home).dx, lessThan(rest));
    expect(find.byType(CollectionPage), findsOneWidget);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(home).dx, rest);
  });

  appTest('Play on an artist page queues only that artist', (
    tester,
    controller,
  ) async {
    openCollection(
      tester.element(find.byType(Scaffold).first),
      CollectionKind.artist,
      'Artist A',
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(CollectionPage),
        matching: find.byKey(const Key('collection-play')),
      ),
    );
    await tester.pumpAndSettle();
    expect(controller.currentTrack?.artist, 'Artist A');
    expect(controller.queueTracks, hasLength(2));
    expect(controller.queueTracks.every((t) => t.artist == 'Artist A'), isTrue);
  });

  appTest('player heart adds to Favorites and the queue sheet opens', (
    tester,
    controller,
  ) async {
    controller.openPlayer();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Add to Favorites').first);
    await tester.pumpAndSettle();
    expect(
      controller.tracksForPlaylist(MonolithController.favoritesPlaylist),
      hasLength(1),
    );

    final queue = find.byKey(const Key('player-queue'));
    await tester.scrollUntilVisible(
      queue,
      200,
      scrollable: find
          .ancestor(
            of: find.byTooltip('Remove from Favorites').first,
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.tap(queue);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Remove from queue'), findsWidgets);
  });
}

final _tracks = [
  for (var i = 0; i < 6; i++)
    Track(
      id: 't$i',
      title: 'Song $i',
      artist: i.isEven ? 'Artist A' : 'Artist B',
      album: 'Album ${i % 3}',
      genre: 'Test',
      duration: const Duration(minutes: 3),
      colors: const [Colors.blue, Colors.black],
      blurb: '',
      source: TrackSource.device,
      filePath: '/test/$i.mp3',
      addedAt: DateTime.utc(2026, 1, i + 1),
    ),
];

class _Media extends LocalMediaService {
  @override
  Future<LocalMediaSnapshot> loadTracks({
    bool retryRequest = false,
    bool requestPermission = true,
  }) async =>
      LocalMediaSnapshot(permissionGranted: true, tracks: _tracks, error: null);

  @override
  Future<void> scanMedia(String path) async {}
}

class _Store extends DownloadStore {
  _Store() {
    addTearDown(() => _directory.deleteSync(recursive: true));
  }
  final _directory = Directory.systemTemp.createTempSync('monolith_test_');

  @override
  Future<Directory> getDownloadDirectory() async => _directory;

  @override
  Future<List<Track>> loadTracks() async => [];

  @override
  Future<void> saveTracks(List<Track> tracks) async {}
}
