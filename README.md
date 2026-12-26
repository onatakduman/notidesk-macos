# Notidesk — ntfy desktop client for macOS

A native macOS desktop client for [ntfy](https://ntfy.sh) — subscribe to topics,
receive native macOS notifications, and publish messages. Built with SwiftUI, the
Observation framework (`@Observable`), and `UserNotifications`. It's a menu-bar
app (no Dock icon) with a full window for browsing topics and history.

This is a native Swift port of the WinUI 3 Windows client (`../ntfy-desktop-windows`),
with feature parity plus working `http` action buttons. It ships under the same
Notidesk brand as the Windows app.

Notidesk is an independent, third-party client and is not affiliated with the
ntfy project.

## Features

- **Subscribe** to topics on `ntfy.sh` or any self-hosted server, with per-account
  authentication (access token or username/password).
- **Native macOS notifications** for incoming messages, with a selectable sound and
  a minimum-priority filter. Notification taps and action buttons are routed back
  to the app (open click URL, run `view`/`http` actions).
- **Message history** per topic, with Markdown, tags/emoji, attachments, priority,
  click actions, image previews, and action buttons.
- **Publish** notifications with the full ntfy feature set: title, priority, tags,
  Markdown, click URL, attachments (URL or local file), email, delayed delivery,
  and icon.
- **Menu bar**: closing the window keeps the app streaming in the background; reopen
  from the menu bar item.
- **Accounts**: save credentials per server and pick them when subscribing/publishing.
- A local log of errors and crashes for problem reports (Settings › About); it is never sent
- Light / Dark / System appearance, **launch at login** (`SMAppService`), and a
  per-topic mute.

## Requirements

- macOS 14 (Sonoma) or later
- Xcode 16 or later (the project uses file-system-synchronized groups, `objectVersion 77`)

## Build & run

1. Install Xcode (the command-line tools alone are not enough to build a `.app`):
   ```sh
   xcode-select --install   # not sufficient on its own; install Xcode from the App Store
   ```
2. Open the project and run:
   ```sh
   open Notidesk.xcodeproj
   ```
   Then press **⌘R**. On first build, pick a signing team (or "Sign to Run Locally"
   / ad-hoc) under *Signing & Capabilities* — macOS notifications require the app to
   be signed, and ad-hoc signing is enough for local use.

To build from the command line once Xcode is installed:
```sh
xcodebuild -project Notidesk.xcodeproj -scheme Notidesk -configuration Debug build
```

## Project layout

- `Notidesk/Models/` — data models (subscriptions, messages, settings, credentials)
- `Notidesk/Services/` — streaming manager, notifications, persistence, login item,
  action runner
- `Notidesk/State/` — `AppState` coordinator (`@Observable`)
- `Notidesk/Views/` — SwiftUI views, sheets, and the settings page
- `Notidesk/Assets.xcassets/` — app icon (teal `#338574` ntfy bell) and accent color
- `Notidesk/Info.plist` — `LSUIElement` (menu-bar app) and ATS (allows `http://`
  self-hosted servers)

## Architecture notes

- **State**: `@Observable` classes (`AppState`, `SubscriptionManager`) injected via
  `.environment(...)` and read with `@Environment(AppState.self)` — granular,
  modern SwiftUI observation rather than `ObservableObject`/`@Published`.
- **Streaming**: each active subscription runs a `Task` that reads the
  `<server>/<topic>/json` newline-delimited stream via `URLSession.bytes`, with
  exponential-backoff reconnect and `since=` resume after a drop, deduping by id.
- **Persistence**: subscriptions, history, and settings are JSON files under
  `~/Library/Application Support/<bundle id>/`, written atomically.

## License

MIT. See [LICENSE](LICENSE).
