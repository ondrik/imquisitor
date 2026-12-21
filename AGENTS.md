# AGENTS.md

Notes for anyone (people or coding agents) continuing development of IMquisitor. The
[README](README.md) describes the app for users; this file describes how to work on it.

## What it is

A native macOS app (Swift 5.9, SwiftPM, macOS 14+, AppKit + SwiftUI + `WKWebView`) that shows
web chat services in one window with a sidebar, like Rambox/Ferdium but without Electron.
No account, no telemetry, no server of our own. MIT license.

Related repositories:

- [ondrik/homebrew-tap](https://github.com/ondrik/homebrew-tap): the `imquisitor` cask
  (`Casks/imquisitor.rb`), updated by the release workflow.
- [ondrik/imquisitor-line](https://github.com/ondrik/imquisitor-line): unofficial LINE helper
  (Go), a local web client that IMquisitor shows as a Custom service and can start via
  "Run with IMquisitor". It has its own tap, [ondrik/homebrew-line](https://github.com/ondrik/homebrew-line).

## Build, test, run

```sh
swift test                              # unit tests (XCTest)
./scripts/make-app.sh                   # -> build/IMquisitor.app (this Mac's architecture)
UNIVERSAL=1 ./scripts/make-app.sh       # arm64 + x86_64, as CI does
swift run                               # quick experiments; notifications need the .app bundle
```

- CI (`.github/workflows/build.yml`, on every push to `master` and on PRs) runs `swift test` and
  builds a universal app; the artifact is `IMquisitor` (`IMquisitor.zip`):
  `gh run download <run-id> -R ondrik/imquisitor -n IMquisitor`.
- Development can happen without a Mac (the maintainer works on Linux): push and let CI compile
  and test. Every compile error then costs a CI round trip, so read your changes carefully, e.g.
  check `import`s (Foundation types such as `JSONSerialization` need `import Foundation`) and
  Carbon/C types (`OSStatus(noErr)`).
- `Tests/IMquisitorTests/RegressionTests.swift` and `RegressionWebKitTests.swift` guard bugs
  found in review (the WebKit ones load pages from a local HTTP server, ~20 s). While a bug is
  open, its failing assertion is wrapped in `XCTExpectFailure(knownBug(N))` (N = issue number),
  so CI stays green and lists it under "Known bugs". The expectation is strict: when the bug is
  fixed the test fails ("expected failure but none recorded"), so remove the marker when the bug
  is fixed and keep the assertion.
- The JavaScript in `UserScripts.swift` can be tested outside Xcode: the tests run it in
  JavaScriptCore against fake documents (`Tests/IMquisitorTests/UnreadScriptTests.swift`), and you
  can paste it into Node with a fake `document` for quick checks.
- UI, notifications, the global shortcut, memory readings and real sites can only be tested on a
  Mac. Say so when a change hasn't been tried there.

## Releasing

1. Make sure CI is green on `master`.
2. Tag and push: `git tag vX.Y.Z && git push origin vX.Y.Z`. The version comes from the tag
   (`make-app.sh` writes it into `Info.plist`); nothing else needs bumping.
3. `.github/workflows/release.yml` (only for `vX.Y.Z` tags) runs `swift test`, builds
   `IMquisitor-X.Y.Z.zip`, creates the GitHub release and, with the `TAP_TOKEN` secret, updates
   `version`/`sha256` of the cask in ondrik/homebrew-tap. Other tags such as `v0.4.0-rc1` are not
   released: `make-app.sh` could not put their version into `Info.plist`.
4. Replace the generated notes with written ones:
   `gh release edit vX.Y.Z --notes-file notes.md`. Use `## New` / `## Changed` / `## Fixed`
   sections and end with the `brew upgrade --cask ondrik/tap/imquisitor` command. The notes are
   shown in the app (Settings → What's New), so write them for users.
5. Update the website (`docs/index.html`, GitHub Pages from `docs/` on `master`) when features or
   the service list change.

The app is ad-hoc signed and **not notarized**, on purpose (no Apple Developer account). The
cask removes the quarantine flag; manual downloads need `xattr -dr com.apple.quarantine`. Don't
add signing/notarization steps.

## Code map

All sources are in `Sources/IMquisitor/`.

| File | What it does |
|---|---|
| `App.swift`, `AppDelegate.swift` | Entry point; main window, menus, keyboard shortcuts, `⌘W` handling |
| `AppModel.swift` | Central `@MainActor` state: services, selection, unread counts, badges, Do Not Disturb, health checks, memory, settings in `UserDefaults` |
| `Models.swift` | `ServiceConfig` (persisted in `services.json`), link classification (inside the service / sign-in / external), storage paths, icons |
| `ServiceKind.swift` | Built-in catalog: names, default URLs, icons, hosts that count as "inside" the service |
| `ServiceCatalog.swift`, `ServiceEditor.swift` | Add/edit page with the searchable catalog |
| `ServiceSession.swift` | One service: its `WKWebView`, its own `WKWebsiteDataStore`, the JS bridge, navigation and link policy, downloads, permissions, crash handling |
| `ServiceWebView.swift` | Web view subclass with the drag-and-drop fixes (hidden views refuse drops; image data and file promises become temporary files) |
| `WebContainerView.swift` | Keeps all web views alive and shows the selected one; hosts the find bar and the trouble banner |
| `ContentOverlay.swift` | What the content area shows instead of a web view: add/edit page, Settings, disabled-service placeholder |
| `PopupController.swift` | Windows opened by pages (sign-in popups) |
| `UserScripts.swift` | Injected JavaScript: notification shim, unread counters, autofill, icon finder |
| `Notifier.swift` | `UNUserNotificationCenter` wrapper |
| `Health.swift`, `TroubleBanner.swift` | Hung/crashing page detection and policy, process memory |
| `MenuBarItem.swift`, `GlobalHotKey.swift` | Menu bar icon; system-wide shortcut (Carbon `RegisterEventHotKey`, no Accessibility permission) |
| `SidebarView.swift`, `SettingsView.swift`, `FindBar.swift` | SwiftUI sidebar; Settings tabs (General, Services, What's New); find bar |
| `ReleaseNotes.swift` | Settings → What's New: release notes from the GitHub API and a small Markdown renderer |
| `UpdateWatcher.swift` | Update check against GitHub releases; Homebrew-aware restart after upgrade |
| `Keychain.swift` | Saved logins in the login keychain |
| `LocalHelpers.swift` | "Run with IMquisitor": starts and supervises a local helper program for a Custom service |
| `Diagnostics.swift` | Help → Copy Diagnostics report |
| `AppVersion.swift` | Version from `Info.plist` |

Tests are in `Tests/IMquisitorTests/` (`@testable import IMquisitor`; the target is an executable,
which SwiftPM allows).

## How things work

- **Pages talk to the app** through one script message handler, `imq` (`window.webkit.messageHandlers.imq`),
  with messages like `{type: "unread", …}` and `{type: "notification", …}` handled in
  `ServiceSession`. Autofill runs in a separate content world (`IMquisitorAutofill`, handler
  `imqAutofill`) so the page's own scripts can't reach it.
- **Notifications**: the shim replaces `window.Notification` and forwards to the app, which posts
  native notifications (respecting Do Not Disturb and the per-service switch) and routes clicks
  back to the right service and conversation.
- **Unread counts**: `imqParseTitle` reads the title (`(3)`, `[3]`, `•`/`*` prefixes);
  `imqCounters` holds per-service DOM counters (based on Ferdium recipes, MIT) plus a
  user-supplied CSS selector; `imqMerge` prefers the DOM count when it is above 0. The script is
  built by `UserScripts.unreadCounter(kind:selector:)`. Sites change their markup: when a counter
  breaks, fix it there and add a test with a fake document.
- **Separate sessions**: every service has its own persistent `WKWebsiteDataStore`
  (identified by the service's UUID); removing a service deletes it.
- **Health**: every 30 s each page is pinged with `evaluateJavaScript("1")`. `HangPolicy` marks
  it after 25 s of silence and restarts it after 120 s if it isn't visible; `CrashLog` stops
  automatic reloads after more than 3 crashes in 5 minutes. Checks reset after sleep/wake and
  while a modal window is open.
- **Private WebKit API**, always guarded with `responds(to:)` so a missing selector degrades
  gracefully: `_webProcessIdentifier` (memory per service) and `_killWebContentProcess`
  (restarting a hung page).
- **Persistence**: `~/Library/Application Support/IMquisitor/services.json` and `icons/`;
  settings in `UserDefaults`. `ServiceConfig` decodes with `decodeIfPresent` and defaults, so
  new fields must stay optional for old files to load.

## Adding a built-in service

1. Add a case to `ServiceKind` with display name, search keywords, icon URL, default URL, hint,
   and the hosts that belong to it (plus sign-in hosts if it uses its own).
2. If its title doesn't carry the unread count, add a DOM counter in `UserScripts.domCounters`
   and a test in `UnreadScriptTests.swift`.
3. Check the default URL and the icon URL actually load (e.g. with `curl -I`).
4. Add it to the service lists in `README.md` and `docs/index.html`.

## Conventions

- Keep it native and small: no Electron, no third-party Swift packages so far, no telemetry.
  The only network connections of the app itself are icon hosts and GitHub (update check,
  release notes); mention any new one in the README's "Is it safe?" section.
- UI text is short, plain English; menus and shortcuts follow macOS conventions.
- User-facing behavior changes go into the README's feature list (and the website when it's a
  headline feature).
- Run `swift test` (or wait for CI) before tagging a release.
- Commit to `master` directly or via PRs; CI must be green.
