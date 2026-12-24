<!-- AGENT NOTE: Before ending your session, update the Status tables in the docs you
touched, bump last-verified, and append a line to SESSIONS.md.
Rules: docs/agent/PROTOCOL.md -->
---
doc: 00-INDEX
last-verified: 2026-12-24
verified-by: claude-code
---

# Monolith — agent docs index

Agent-maintained knowledge base. Read this file first, every session.

Monolith is an offline-first Flutter music player (Android only since 1.5.4) with built-in
downloads. Current source version: `1.6.0+21` (`pubspec.yaml`, verified 2026-12-24).

## Doc map

| Doc | Scope | ID prefix |
|-----|-------|-----------|
| [PROTOCOL.md](PROTOCOL.md) | The maintenance contract (read once per session) | — |
| [SESSIONS.md](SESSIONS.md) | Session journal, newest first | — |
| [01-roadmap.md](01-roadmap.md) | All open work: bugs, features, debt | TASK |

Human-facing docs (authoritative, not agent-maintained): `docs/architecture.md`,
`docs/BUILD.md`, `docs/ci.md`, `docs/storage.md`, `docs/media-playback.md`,
`docs/deferred.md`, `docs/ROADMAP.md`, `docs/TROUBLESHOOTING.md`, `docs/SIDELOADING.md`.

## Repo facts (verified 2026-09-19)

- Code lives under `lib/src/**` (feature-first: `app/state`, `core/models`,
  `core/services`, `features/<name>/presentation`, `shared/widgets`).
- Single state holder: `MonolithController extends ChangeNotifier`
  (`lib/src/app/state/app_controller.dart`, ~1700 lines), reached through
  `AppScope.read/watch`. No Riverpod.
- CI is off since 1.5.4 (TASK-25). Releases are Android-only and built locally with
  `flutter build apk --release --no-tree-shake-icons`, signed via the untracked
  `android/key.properties`; asset name `monolith.apk`.
- Releasing = bump `pubspec.yaml` + `AppUpdateService.currentVersion` + README banner +
  close the CHANGELOG section, push, then push the `v*` tag (a test checks that the two
  versions agree, TASK-09). `docs/ci.md` is the detail.
- `flutter analyze` is clean for `lib/` and `test/`; its 17 remaining warnings all come
  from throwaway probes under `artifacts/audit/`, `build/`, `scripts/` (TASK-01).
- The full `flutter test` suite takes ~15 min on Windows — slow, not hung. Per-file runs
  are seconds.
- Toolchain: local Flutter SDK (CI pins Flutter 3.47.9), Android SDK under
  `%LOCALAPPDATA%/Android/Sdk`, AVD `Pixel_10a`.

## Status legend

`TODO` not started · `IN-PROGRESS` someone worked on it, unfinished · `BLOCKED`
needs HUMAN-GATE or dependency · `DONE` verified complete · `DROPPED` won't do.

## Current top priorities (max 5 — keep current)

1. TASK-18 — Share hub + cover art + reliable discovery (mobile code written, untested;
   desktop side pending).
2. TASK-26 — some YouTube songs are blocked upstream (403); re-test after each
   `youtube_explode_dart` upgrade.
3. TASK-08 — decide what to do about the `v1.4.4` release whose assets were overwritten
   with 1.4.5 binaries (HUMAN-GATE).
4. TASK-15 — Bluetooth RFCOMM sharing (Android-only); LAN sharing TASK-13 shipped.
5. TASK-02 — cap the download-history list before it grows without bound.

## Cross-doc dependencies

| Task | Depends on |
|------|------------|
| — | single-doc layout, no cross-doc deps yet |
