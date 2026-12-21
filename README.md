# IMquisitor

A small native macOS app that puts web-based chat services (Discord, Slack, Microsoft Teams,
WhatsApp, Telegram, Messenger, Google Chat, Google Messages, Google Voice, Google Meet, Zulip,
Mattermost, Rocket.Chat, Element/Matrix, Nextcloud Talk, Zoom, Webex, Instagram, X, Bluesky, Mastodon,
Reddit, LinkedIn, Gmail, Outlook, Proton Mail, Fastmail, or any web app) into one window with a sidebar, in the spirit of Rambox/Ferdium, but built on
Swift + AppKit/SwiftUI + `WKWebView` instead of Electron.

Website: <https://ondrik.github.io/imquisitor/>

## Features

- **Sidebar switching**: click an icon, `⌘1`–`⌘9`, `⌃⇥` / `⌃⇧⇥`, `⌥⌘↓` / `⌥⌘↑`, or `⌘J` to jump to the next service with unread messages.
- **Separate sessions**: every service has its own persistent `WKWebsiteDataStore`, so you can be signed in to several accounts of the same service.
- **Unread badges** in the sidebar, on the Dock icon and in the menu bar. Counts come from the page
  title (`(3) Discord`, `Element [5]`; a `•` or `*` prefix means unread without a count) and, for
  services whose title has no count (Slack, Google Chat, Google Messages, Google Voice, Telegram,
  Outlook, Zoom, Webex, Nextcloud Talk, Proton Mail, Fastmail, Bluesky), from the badges in the
  service's own sidebar. For any other site you can enter a CSS selector of its unread badge
  (editor → "Unread count element").
- **Menu bar icon** with the total unread count; its menu lists your services, Next Unread and
  Do Not Disturb (Settings → General).
- **Global shortcut** to show or hide IMquisitor from any app, e.g. `⌃⌥⌘I` (Settings → General →
  "Show or hide IMquisitor from any app"). No Accessibility permission needed.
- **Hung and crashing pages**: IMquisitor asks every page every 30 seconds whether it still
  answers. One that does not gets a warning sign on its icon and a "not responding" banner with a
  Restart button; in the background it is restarted by itself after two minutes. A page whose process
  crashes is reloaded, but not more than three times in five minutes. View → Reload All Services (`⇧⌘R`).
- **Memory per service**: hover over an icon, right-click it, or see Settings → Services, which
  also shows the total. It is the memory of each page's own WebKit process.
- **Native notifications**: the web Notifications API is replaced with a shim that posts macOS notifications. Clicking one opens the right service and conversation.
- **Enable / disable** a service (right-click its icon, the editor, or Settings → Services). A
  disabled service is not loaded and sends no notifications, but stays signed in.
- **Find in page**: `⌘F` opens a search bar for the selected service (`⌘G` / `⇧⌘G` for the next and
  previous match, Esc closes it).
- **Help → Copy Diagnostics** copies a report for bug reports (version, macOS, settings, the type and
  host of each service, recent log messages) to the clipboard.
- **Drag and drop files** into a chat to send them.
  Hold a dragged file over a service's icon in the sidebar to switch to it first.
  Pictures dragged in without a ready file (e.g. from some apps) are saved to a temporary file by
  IMquisitor and handed to the page as a paste into the message field, a drop, or via the site's
  upload button.
- **Sleep when unused**: per service (editor → "Sleep when unused for"), unload it after it has
  not been shown for 5 minutes to 8 hours. A sleeping service shows a moon on its icon, sends no
  notifications and is loaded again as soon as you select it (or right-click → Wake Up). The
  selected service and services in a call (microphone or camera in use) never sleep; right-click → Sleep Now unloads another one immediately.
  Optionally a sleeping service is checked every 5 minutes up to once a day ("While asleep, check for
  new messages"): it is loaded in the background for about a minute to refresh its unread badge
  (its page may also notify), then sleeps again.
- **Run with IMquisitor** (Custom services): a command IMquisitor starts before loading the
  service, for pages served by a local program on `127.0.0.1`. It runs while IMquisitor runs and
  the service is enabled, is restarted when it exits (e.g. to switch to an upgraded version), and
  is stopped when you quit. If something already serves the service's port, no second copy is
  started. Its output goes to `~/Library/Application Support/IMquisitor/helpers/<id>.log`.
- **Add/edit opens in the main area**, like a Rambox tab, instead of a separate window. Adding starts
  with a searchable catalog of services (type to filter, Return picks the first match).
- **Do Not Disturb** toggle (`⇧⌘D` or the bell in the sidebar), and per-service notification switches.
- **Settings** (⌘, or the gear at the bottom of the sidebar), also shown in the main area: open at login, notification sound,
  Dock badge, Do Not Disturb, and a service list you can reorder by dragging.
- **Runs in the background**: closing the window only hides it, and services keep receiving
  messages. `⌘W` doesn't close the main window (it closes Settings and sign-in popups).
- **What's New**: Settings → What's New shows the release notes of recent versions (loaded from
  GitHub when you open Settings).
- Clicked links that leave the service open in your default browser. Sign-in popups stay in the app,
  and so does switching to another Google account from a Google service's account menu.
- Downloads go to `~/Downloads`. File uploads, microphone and camera access for calls, and per-service zoom (`⌘+` / `⌘-` / `⌘0`, or ⌘ + scroll wheel) are supported.
- Per-service custom user agent. The default makes WebKit identify as Safari.
- **Custom icons**: give a service your own sidebar icon, e.g. to tell several Zulip servers
  apart. In the Edit sheet, use "Choose Image…", paste an image address into "Icon from
  link", or drag an image file or a browser image onto the preview. You can also right-click
  the icon → "Choose Icon…" / "Icon from Link…". "Use Website Icon" switches back.
- **Saved logins**: an optional username and password per service, stored in your macOS login
  keychain and set in the service's Edit sheet. On sign-in pages the form is filled in
  automatically, and `⇧⌘L` fills it on demand. Filling happens only in HTTPS frames on the
  service's own hosts. The fill script runs in an isolated JavaScript world, so the page's own
  scripts cannot trigger it.

## LINE

LINE has no web client. The separate, unofficial
[imquisitor-line](https://github.com/ondrik/imquisitor-line) helper provides one that you add as a
Custom service. Read its warning first: it isn't affiliated with LINE, and using unofficial
clients may violate LINE's terms of service.

## Requirements

- macOS 14 (Sonoma) or newer.
- Xcode 15+ or the Command Line Tools (Swift 5.9+), only needed to build it yourself.

## Install

With [Homebrew](https://brew.sh):

```sh
brew install --cask ondrik/tap/imquisitor
```

or download `IMquisitor-<version>.zip` from the [releases](../../releases). The app is ad-hoc
signed but not notarized: the Homebrew cask removes the quarantine flag for you; after a manual
download run `xattr -dr com.apple.quarantine IMquisitor.app` once.

IMquisitor checks GitHub for new releases every 6 hours (Settings → General → About, or
IMquisitor → Check for Updates…). A blue arrow in the sidebar offers the update: Homebrew installs
get the `brew upgrade` command, other installs can download it and restart in place.

When a newer version is installed over a running IMquisitor (e.g. by `brew upgrade`), it
restarts into it by itself while it is in the background (but not during a call: it waits until
the microphone and camera are no longer in use); while you are using it, a green
restart button appears at the bottom of the sidebar instead (Settings → General → About).

To publish a release, push a tag such as `v0.2.0`: the Release workflow builds the app with that
version, attaches the zip to a GitHub release and (if the `TAP_TOKEN` secret is set) updates the
cask in [ondrik/homebrew-tap](https://github.com/ondrik/homebrew-tap).

## Is it safe?

IMquisitor sits between you and your chats, so here is what it does and doesn't do.

- **Not notarized.** The app is ad-hoc signed but not notarized by Apple. That is why the
  quarantine flag has to be removed (the Homebrew cask does it for you). Every release is built
  from the tagged source by the public [Release workflow](../../actions/workflows/release.yml), and
  the cask pins the zip's SHA-256, so you can check which run produced the app you installed. You
  can also [build it yourself](#build-it-yourself).
- **No account, telemetry or analytics.** Apart from the services you add, IMquisitor itself only
  connects to:
  - the sites of your services and a few image hosts (`github.com`, Google's and Microsoft's CDNs)
    to download sidebar icons;
  - `api.github.com`, to check for new releases (you can turn this off in Settings → General →
    About) and to load the release notes when you open Settings.
- **Your data stays on your Mac.** The service list and icons are in
  `~/Library/Application Support/IMquisitor/`, and each service's cookies and site data are in
  its own WebKit data store. **Copy Diagnostics** only puts a report on your clipboard; nothing is
  sent anywhere.
- **Passwords** you save are stored only in your macOS login keychain (items named
  `IMquisitor:<id>`). They are filled in only on HTTPS pages of the service's own hosts, by a
  script that runs in a separate JavaScript world the page's own scripts can't reach.
- **What it injects into pages**, all in [`UserScripts.swift`](Sources/IMquisitor/UserScripts.swift)
  and [`ServiceWebView.swift`](Sources/IMquisitor/ServiceWebView.swift):
  - a notification shim that turns web notifications into macOS ones;
  - an unread counter that reads the page title;
  - the login filler above, active only if you saved a login;
  - on demand: a script that finds the page's icon, and one that hands a file you dropped to the
    page.
  None of them send anything off your Mac. The notification shim passes a notification's text only
  to macOS, to show it.
- **Isolation.** Services don't share cookies with each other or with Safari. Links that leave a
  service open in your default browser. IMquisitor itself isn't sandboxed (like most apps from
  outside the App Store), but the web pages run in WebKit's own sandboxed processes.

## Build it yourself

```sh
./scripts/make-app.sh                  # -> build/IMquisitor.app
cp -R build/IMquisitor.app /Applications/
```

Development builds: `IMquisitor.zip` in the artifacts of the latest
[Build workflow run](../../actions/workflows/build.yml) (also not notarized):

```sh
xattr -dr com.apple.quarantine IMquisitor.app
```

`swift run` works for quick experiments. Notifications are disabled then, because they
require an app bundle.

## Where things are stored

- Service list: `~/Library/Application Support/IMquisitor/services.json`
- Icons: `~/Library/Application Support/IMquisitor/icons/` (`<id>.png` = website icon, `<id>.custom.png` = your own)
- Cookies and site data: one WebKit data store per service. It is deleted when the service is removed.

## Code map

For development notes (building without a Mac, releasing, how the parts fit together), see
[AGENTS.md](AGENTS.md).

| File | What it does |
|---|---|
| `ServiceKind.swift` | Built-in catalog: default URLs, hosts treated as "inside" the service |
| `ServiceSession.swift` | One service: `WKWebView`, isolated data store, JS bridge, links, downloads, permissions |
| `PopupController.swift` | Windows opened by pages (sign-in popups) |
| `UserScripts.swift` | Injected JS: notification shim, unread counters (title and per service), icon finder |
| `Health.swift`, `TroubleBanner.swift` | Hung/crashing page detection, process memory |
| `MenuBarItem.swift`, `GlobalHotKey.swift` | Menu bar icon and the system-wide shortcut |
| `AppModel.swift` | Service list, selection, persistence, badges, notification routing |
| `Notifier.swift` | `UNUserNotificationCenter` wrapper |
| `SidebarView.swift`, `ServiceEditor.swift` | SwiftUI sidebar and add/edit sheet |
| `WebContainerView.swift` | Keeps all web views alive, shows the selected one |
| `AppDelegate.swift` | Window, menus, keyboard shortcuts |

## Known limitations

- **Google sign-in** may refuse embedded browsers. The default Safari user agent usually
  helps; if not, set a full Safari UA string for that service.
- **Unread detection** for services without a count in their title reads their page, whose markup
  changes now and then. When it stops finding the badges, the title is used again; please report it.
  The per-service rules follow the [Ferdium recipes](https://github.com/ferdium/ferdium-recipes) (MIT).
- **Screen sharing** in calls is limited in `WKWebView`.
- **Passkeys and Safari/Passwords-app autofill** are not available: macOS reserves them for real
  browsers and for apps the website itself has registered. Use a password with 2FA, Discord's QR
  login, or the saved-login feature above.
- **Saved logins and rebuilds**: with ad-hoc signing (the default), every rebuild looks like a new
  app to the keychain, so macOS asks once again for access to the saved login. Click "Always Allow"
  to stop the prompts until the next rebuild.

## Ideas / roadmap

- Quick switcher (`⌘K`): type part of a service name to jump to it
- Do Not Disturb on a schedule, or following macOS Focus, with exceptions per service
- Groups of services ("Work", "Personal") and drag-and-drop reordering in the sidebar
- Per-service custom CSS/JS, and a dark mode for sites that have none
- Export and import of the service list and settings
- Opening a service in a window of its own
- Linux and Windows versions (as a separate app)

## License

MIT, see [LICENSE](LICENSE).
