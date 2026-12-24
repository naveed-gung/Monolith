# Changelog

All notable changes to Monolith are documented here.

## [1.6.0] — 2026-12-24

- Artist, album, playlist and mix pages open above the mini player and tab bar, each with Play, Shuffle and song actions. Artist and album names in the player and song menus link to them, and back returns to where you came from, including the player.
- Library home has shelves: Recently played, Made for you, Artists and Albums, with **See all** pages.
- Shuffle spreads artists apart and stays on after a restart. The queue opens in its own sheet: reorder, remove, **Play next** and **Add to queue** without interrupting the song.
- Favorites, playlist rename and delete, and smart mixes (Recently played, Recently added, Most played, Never played) that also count songs already on the device.
- Moving between player, artist, album and playlist animates both pages, forward and back, and can be interrupted. Covers no longer flash a placeholder when a page or the player opens, or lag behind after Next.
- YouTube downloads that YouTube blocks now fail with the real reason and an **Import from Files** action. Some songs, mostly official music videos, return HTTP 403 to every client outside YouTube's own app; Monolith cannot download those. Songs YouTube does not block download as before.
- A 403 on YouTube's video-only stream no longer stops an audio download that would have worked, and timeouts, sign-in checks and player changes each get their own message.
- Downloads page: full-width search with a clear button once there is something to search, failed downloads show why in Recent activity, larger touch targets, and an import button when the list is empty.
- Library: a first run shows one clear import action instead of empty tabs. Page edges line up and durations no longer shift.
- Player and mini player take a soft tint from the current song's artwork colors, songs without artwork get a gradient cover, and the bottom bar follows the theme surface in light and dark.

## [1.5.4] — 2026-12-21

- **iOS builds are discontinued. Monolith ships for Android only from this release on.** No IPA is attached; the iOS CI workflow is turned off.
- Wi-Fi sharing finds devices on more networks: the phone reads its real Wi-Fi/Ethernet address and prefix from Android (Dart's interface list can be empty on newer Android), sends the directed broadcast every burst and sweeps the subnet in paced chunks instead of one burst that overflowed the send buffer.
- Share hub shows this phone's IP, a "Not on Wi-Fi" state and a VPN warning, and adds **Connect by IP** (up to 5 remembered private IPv4 hosts) for networks that block discovery. Monolith Desktop 0.7.6 shows the address to type.
- Premium touch pass: spring press feedback on buttons and cards, a mini player that follows the finger (up opens, down hides, sideways skips), swipe the artwork to change track, drag-to-seek with a growing scrubber, pull down anywhere in the player to close, animated play/pause and nav indicators, a consistent haptic vocabulary, and platform page transitions (predictive back on Android). Honors reduce-animations.

## [1.5.3] — 2026-11-22

- One Share hub, reachable from the Library header and every song's Share sheet: this phone is visible to nearby Monolith devices while the hub is open (no separate Receive step), with a live device list, multi-song sending, per-song progress and an approval prompt for incoming songs.
- Cover art now travels with shared songs (backward-compatible protocol extension; older Monolith versions still exchange songs).
- More reliable device discovery on Wi-Fi: directed broadcast plus a local-subnet sweep in repeated bursts, so routers that drop plain broadcast no longer hide devices.
- CI pins Flutter 3.47.9 so release builds stay reproducible.

## [1.5.2] — 2026-11-11

- Fix YouTube downloads failing at 100% on Android 11+: in-progress files (`.part`, source video, extracted audio) and artwork are no longer written into public `Music` — scoped storage only permits audio files there. Downloads now stage privately and publish the finished audio file; thumbnails land in the private `Art` folder.

## [1.5.1] — 2026-11-10

- Release builds are now signed with Monolith's stable release key, so later versions install over this one — upgrading from 1.5.0 or older (debug-signed) needs one uninstall/reinstall.
- Songs now live in the public `Music/Monolith` folder and survive uninstall/reinstall; existing libraries migrate automatically on first launch, manifest and artwork stay private.
- Deleting a song saved to public Music by a previous install asks Android's permission instead of failing silently.

## [1.5.0] — Unreleased

- Share songs between Monolith devices over local Wi-Fi: a song's Share sheet gains "Monolith app" (send to a discovered device) and "Receive" (a five-minute foreground session). Discovery and the framed wire protocol match Monolith Desktop — TLS 1.3 with the discovery-provided certificate fingerprint pinned; every song needs explicit recipient consent and lands in the library through the existing importer.
- Premium player open/close: the mini player's artwork now morphs into the full player (shared-element flight plus fade/scale), drag-to-dismiss keeps tracking the finger with velocity settle, and closing replays the transition in reverse. Honors the system's reduce-animations setting.

## [1.4.6] — 2026-09-29

- Publish the visible listening queue to the system media player so lock-screen and notification Previous/Next controls work beyond a single track.
- Keep Monolith's current song and Up Next in sync when a system control skips, including sorted and shuffled collections.
- Keep the current position and play state when the library queue refreshes; apply Repeat mode to background playback.

## [1.4.5] — 2026-09-20

| Before | After |
| --- | --- |
| Activity touched the Add button and stayed visible after completion | 16px separation; settled activity fades out after five seconds and stays hidden when changing tabs |
| Download links were lost after removing a song | Clearable Settings → Download history remembers names and links; existing songs require Cancel / Get anyway confirmation |
| Getting a fresh copy needed manual deletion | Get anyway keeps the old audio until a valid new copy is saved, then removes the old file |
| Sorted Songs taps, search results, and other lists used the default queue | Playback follows the displayed collection; Up Next selections preserve that queue |

The standard iOS Lock Screen controls belong to iOS. Monolith cannot add custom shuffle/repeat buttons to that card using its supported media APIs; in-app controls remain available.

## [1.4.4] — 2026-09-10

### Fixed & Reliability
- Persist playlists and track memberships across app restarts into SharedPreferences.
- Recover audio files from disk even when manifest JSON is malformed or corrupted, safely quarantining corrupted metadata.
- Intercept Android Back gesture while the full player is open, closing the player instead of exiting the app.
- Enforce "Wi-Fi only" download setting consistently across initial starts, retries, and resumes.
- Fix shuffle queue traversal: keep stable visit history so the Previous button accurately reverses back.
- Deduplicate native Music imports using stable source IDs (`music-native-${item.sourceId}`) preventing redundant copies.
- Restore discoverable navigation on tablet screens (>880px) and fix text/button overflows across small phones and 200% font scaling.
- Expand disk recovery format whitelist (aiff, alac, amr, oga, weba) matching manual audio import capabilities.
- Support incoming shared audio intents on Android via `SharedAudioHandler`.
- Dismiss keyboard cleanly upon song selection from search.
- Hide bottom navigation bar when player is open, and persist repeat mode across sessions.
- Suppress repetitive activity indicator animations across tab changes and add 12px vertical clearance to activity popup.

## [1.4.3] — 2026-09-07

- Add a bounded fallback when audio-only streams fail: download the smallest compatible MP4, extract its AAC track locally without re-encoding, then discard the temporary video. Native extraction has separate cancellation and a two-minute deadline on iOS and Android.
- Keep the activity carrier at 44px high with one 180ms shrink. Remove icon swapping, touch ripples, and repeated pill expansion when concurrent tasks change; respect system reduced motion.
- Describe HTTP 403 accurately without assuming an anti-bot challenge or conversion failure.
- A previously rejected long public source completed its full 28,523,658-byte fallback transfer. Source availability can still vary by video and network; target-iPhone playback/import checks remain necessary.

## [1.4.2] — 2026-09-07

### Fixed
- Move activity below Library and Downloads headers so the expanding pill cannot squeeze the title. A themed dropdown shows concurrent jobs with individual stop controls.
- Replace unbounded audio retries with timed, cancellable transfers that validate byte counts and report empty, stalled, or rejected sources. Prefer standard AAC when available.
- Preserve Music import progress callbacks and keep the import lock until native completion. Validate copied/exported audio in staging files with the correct extension, retain successful copies on cancellation, and report per-song failures.
- Restore **Open downloaded IPA…** using the existing local file, recover verified packages after restart, and protect them from cache cleanup. Installer handoff no longer claims installation succeeded or silently starts a remote download.

### Documentation and verification
- Replace the six README screenshots with alternating light/dark emulator captures using the current coral accent; update the import, download, and update diagrams.
- 67 unit/widget tests pass, Dart analysis is clean, and the Android emulator debug build passes.
- **Remaining device checks:** every chosen download reportedly fails on the user's iPhone. A short AAC source completed locally, but a longer source returned HTTP 403. This release does not claim all source failures are repaired. Native Music import, playback, and TrollStore replacement still require testing on the target iPhone.

## [1.4.1] — 2026-09-06

### Added
- **Detailed download metrics** — active download cards now display real-time downloaded MBs / total MBs, live internet speed (MB/s or KB/s), percentage %, and remaining ETA.
- **Input swipe protection & keyboard dismissal** — swiping horizontally while typing in the link adder or any search field now dismisses the software keyboard instead of switching tabs. The download adder state and typed URLs are preserved across tab switches.
- **Universal Apple download indicator** — Apple App Store & Apple Music morphing indicator is now embedded in the Downloads page header and tracks active song downloads with live MB/percentage stats, user accent color theming, and stop-square cancellation.
- **iOS Notification Center integration** — native iOS notifications stream download progress and alert upon completion.
- **Instant TrollStore installation** — update installer passes the local `.ipa` directly to TrollStore Lite via iOS share sheet, prompting the native install confirmation in under 3 seconds without remote re-download delays.
- **Live streaming Music import** — "Import All from Music" streams real-time progress song-by-song to the Apple indicator (`67 of 330 · 20%`) with full cancel support.

### Fixed
- **Library header layout squeeze** — fixed title word-wrapping (`"You r lib rar y"`) by enforcing single-line ellipsis and non-intrusive indicator sizing.
- **Corrupt audio export protection** — native Music exports write to `.tmp` files and atomically move to `.m4a` only when verified complete and playable, preventing `"This audio could not be opened"` playback errors. Corrupt files under 4KB are automatically filtered out.

## [1.4.0] — 2026-09-06

### Added
- **One-tap "Import All from Music Library"** — native `MPMediaQuery.songs()` query in Swift allows batch-importing the entire accessible local music collection into Monolith with a single tap, eliminating the need to tick songs individually.
- **Apple App Store & Apple Music download indicator** — top-bar morphing indicator displays centered download info for 2s, shrinks into a 38px circle with a perimeter progress ring and centered rounded stop square in the user's selected accent color, and completes with a green checkmark (✓).

### Fixed / Refined
- **Theme color accuracy** — restored the vibrant signature coral red (`Color(0xFFFF4D5E)`) accent preset.
- **Library import menu** — redesigned the `+` action button into a modern frosted glass popover menu with options for "Import All from Music", "Select from Music…", and "From Files".
- **Corrupt track guard** — skips orphaned/0-byte audio files (< 4KB) during disk sync to prevent playback errors from incomplete legacy exports.

## [1.3.0] — 2026-09-06

### Fixed / Reliability
- **Audible playback start** — eliminated volume zero race before `AudioPlayer.play()` completion; stale source loads are safely ignored.
- **Duration inspection** — Swift AVFoundation and Android MediaMetadataRetriever inspect track duration without initiating playback; persisted known durations avoid 0:00 display.
- **Download resilience** — immediate queued job lifecycle, cancellation guards, per-job clients, and upgrade to `youtube_explode_dart 3.1.0`.
- **Atomic file writes** — in-progress downloads write to unique `.part` files and rename only on complete transfer; failed downloads never pollute the library.
- **Source isolation** — Downloads view filters strictly for downloaded audio (`source=downloaded`); imported audio remains in Library/Songs.

### Changed / UI
- **Refined aesthetics** — light canvas, compact headers, artwork shelf, underlined category tabs, readable song durations, and square covers.
- **Visual stability** — reserved bottom navigation area and compact player above it.

## [1.2.0] — 2026-09-05

### Added
- **Dedicated Songs tab** — added fourth core navigation destination with real-time search, sorting, shuffle, and track action menus.
- **Mini-player gestures** — swipe down to dock into discreet floating pill; tap/swipe up to restore or expand to full deck.
- **Horizontal Library navigation** — smooth swipe gesture cycles between Tracks, Artists, Albums, and Playlists.
- **Dismissible downloads & banners** — swipe/tap dismiss on failed tasks and close button on error banners.

### Fixed
- **iOS Music Library import** — URL-safe filename sanitization, `FileProtectionType.none` attributes, and dynamic container migration recovery.
- **CI/CD Automation** — upgraded Gradle wrapper to 8.14.5 and automated dual Android/iOS release publishing.

## [1.0.4] — 2026-06-04

### Fixed / Performance
- **Heat & battery (the real culprit)** — the two always-on backdrop blurs (bottom nav + mini-player) are now each isolated in a `RepaintBoundary` and use lower blur sigma, so they stop re-rasterising on unrelated repaints. The player glow is capped and step-quantised so its blurred shadow no longer re-blurs every frame.
- **Reduce visual effects** — a new Settings → Appearance switch drops every blur for flat panels: the biggest heat/battery win on older phones (e.g. iPhone X / A11).

### Added
- **Library re-discovery** — on launch the app rebuilds the library from any audio files found on disk that aren't in the manifest, so a reinstall can repopulate from surviving files.
- **Haptics on Android** — `VIBRATE` permission added and every tap is crash-safe on OEMs without a vibrator; the Settings toggle gates both platforms.

### Docs
- `docs/ci.md` (Dependabot/CI explainer + PR triage), `docs/storage.md` (honest update-vs-uninstall behaviour per platform), `docs/deferred.md` (FFT visualizer + per-accent icon recipes), and README features refreshed.

### Notes / deferred
- **iOS** deleting the app still removes downloads (Apple sandbox rule); iCloud sync is the only survival path and is not yet implemented. **Android** true uninstall-survival needs MediaStore public storage (native, device-verified) — in progress; the re-discovery half is ready for it.
- Real FFT visualizer and per-accent launcher icons remain deferred on both platforms (native + device/Mac verification; visualizer also needs a `RECORD_AUDIO` decision). See `docs/deferred.md`.
- Heat fix is code-side; on-device raster-thread/temperature before/after still needs a device to measure.

[1.0.4]: https://github.com/naveed-gung/Monolith/releases/tag/v1.0.4

## [1.0.3] — 2026-06-03

### Fixed
- **iOS: freshly downloaded songs play on the first tap** — the new track's audio source is now loaded as soon as the download completes, instead of needing a force-quit + relaunch.
- **Heat & battery drain** — the shell no longer schedules a per-frame callback on every state change during playback, and the playback position UI (seek bar + time labels) now repaints in isolation behind `ValueNotifier`s, so the SoC gets idle gaps back.

### Added
- **Haptic feedback** on transport, navigation, and settings controls (toggle in Settings → Playback).
- **Apple Music import toggle** and a **Monolith folder** shortcut in Settings; the import prompt is relabelled Import / Cancel with a re-run action.
- **Smart playlists** — Recently added, Most played, Never played.
- **Lyrics view** — `.lrc` sidecar support with synced line highlighting.
- **Equalizer (Android)** — per-band graphic EQ in Settings → Sound, persisted.
- **Accent-following in-app logo** — the “m” brand mark matches the selected accent.

### Notes
- Per-accent home-screen launcher icons and a real FFT/waveform visualizer are planned for a follow-up (they need iOS-side native work + on-device verification).

[1.0.3]: https://github.com/naveed-gung/Monolith/releases/tag/v1.0.3

## [1.0.2] — 2026-06-03

### Added
- **Swipe navigation** — horizontal swipes move between Library, Downloads, and Search; a swipe-right also leaves Settings.
- **Tap-to-dismiss keyboard** — tapping anywhere off a text field closes the keyboard (no drag required).
- New coral **m** launcher icon for Android and iOS, matching the in-app now-playing logo.
- TrollStore / TrollStore Lite install notes and a "TrollStore Ready" badge.

### Fixed
- **iOS first-play bug** — a freshly downloaded track no longer reports `00:00 / 00:00` and stays silent until relaunch; the audio session is now configured for music playback at startup.
- **Add-to-playlist sheet** now rises above the keyboard instead of hiding behind it.
- The **Immersive canvas** toggle now actually controls the reactive artwork glow.
- **Open player** from Settings now slides Settings away to the right and raises the player with its own animation.

### Changed / Performance
- The reactive visualizer only runs while the player is open, playing, and immersive canvas is on — fixing excessive battery drain and heat.
- Capped the animated artwork-glow blur so it stays smooth on high-refresh displays.

[1.0.2]: https://github.com/naveed-gung/Monolith/releases/tag/v1.0.2
