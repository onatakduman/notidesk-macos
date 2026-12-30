# AGENTS.md

Guide for coding agents working on **Notidesk for macOS**, a native SwiftUI client for
[ntfy](https://ntfy.sh). It is the Mac sibling of the Windows app
(`../ntfy-desktop-windows`, Microsoft Store) and ships under the same Notidesk brand.

Never write secrets, tokens, private hostnames or personal data into files, commits,
issues or logs.

## Identity (fixed by App Store Connect)

| What | Value |
|---|---|
| Bundle ID | `com.onatakduman.notidesk` (cannot change on the App Store record) |
| App Store name | **Notidesk for Mac** ("Notidesk" alone is taken on the App Store) |
| On-device name | Notidesk (`PRODUCT_NAME`, `CFBundleDisplayName`) |
| Apple ID (record) | 6844025660 |
| Team | `P4WW9KPTZJ` |

Distribution: Mac App Store **and** a notarized Developer ID DMG. Both builds are
sandboxed (`Notidesk/Notidesk.entitlements`). Nothing may unlock features or take
payments outside In-App Purchase in the App Store build.

## Layout

| Path | What lives there |
|---|---|
| `Notidesk/NotideskApp.swift` | `@main`, main window, menu-bar extra |
| `Notidesk/State/AppState.swift` | `@Observable` coordinator: selection, unread counts, settings |
| `Notidesk/Services/SubscriptionManager.swift` | ntfy streaming, `since=<lastMessageId>` catch-up, reconnect on wake/network change, own-message filter, publishing |
| `Notidesk/Services/NotificationService.swift` | `UserNotifications`: permission state, sounds, image attachments, action buttons, click routing |
| `Notidesk/Services/ActionRunner.swift` | ntfy action buttons (`view`, `http`, `copy`) |
| `Notidesk/Services/Log.swift` | Local log (`Diagnostics/notidesk.log` next to the JSON files), unclean-exit marker, and what `CrashRecord.swift` (from inside the crash) and macOS (MetricKit) recorded about earlier crashes. Use `Log.error`/`Log.info`, not `NSLog`. Never log topics, message text, link paths or credentials |
| `Notidesk/Services/CrashRecord.swift` | Signal handler that notes the crashed thread's stack. Runs in a broken process: no allocation, no locks. After changing it, crash a small test program with a Swift trap, a null pointer and `abort()`; each must end the process at once |
| `Notidesk/Services/MessageLinks.swift` | Rules for URLs in message content: only http/https/mailto are opened, and credentials only go to the message's own server |
| `Notidesk/Services/MessageSearch.swift` | Search matching (case, accents and Turkish ı/i folded) |
| `Notidesk/Views/SettingsView.swift` | Settings window (⌘,): General, Notifications (permission status, test), Accounts, About (Supporter, Diagnostics) |
| `Notidesk/Views/MessageText.swift` | Markdown rendering for message bodies |
| `Notidesk/Models/EmojiShortcodes.swift` | Tag → emoji table (generated from github/gemoji) |
| `Notidesk/Services/PersistenceService.swift` | JSON state in the sandbox container's Application Support. One background queue writes in call order; topics and settings keep a `.bak` that is restored when the file is damaged |
| `Notidesk/Services/ServerError.swift` | Texts for refused requests (401/403/413/429) and `HeaderText.encode` for header values |
| `Notidesk/Views/FileDrop.swift` | `.fileDrop`: one dropped file, no folders |
| `Notidesk/Views/` | SwiftUI views and sheets |
| `Notidesk/Services/SupporterStore.swift` | Optional "Notidesk Supporter" non-consumable IAP (`com.onatakduman.notidesk.supporter`, $4.99, StoreKit 2). Unlocks nothing: every feature stays free; owners only see a thank-you badge in Settings. Hidden when no App Store product loads (the DMG build) |
| `Notidesk/Services/RevenueCatReporter.swift` | Reports a Supporter purchase to RevenueCat (SwiftPM `purchases-ios-spm`). StoreKit still sells and decides who is a supporter; the SDK starts only when there is a purchase to report, so it never runs for other users. The `appl_` key in it is public; the App Store In-App Purchase `.p8` key belongs only in the RevenueCat dashboard. The first release with a key set needs `PRIVACY.md` (Windows repo) and the App Privacy answers in App Store Connect (Purchase History) updated |
| `Notidesk.storekit` | Local StoreKit test configuration, used by the shared scheme when you run from Xcode |
| `.github/workflows/release.yml` | Tag `v*` → App Store upload + notarized DMG on a GitHub Release; manual run with `testflight=true` → TestFlight only |

## Following crashes

- **Xcode › Organizer › Crashes** (and App Store Connect › TestFlight › Feedback) lists
  crashes of App Store and TestFlight installs, already with function names.
- **The app's own log**, for every build: ask the reporter for Settings › About › Copy
  Diagnostics. The start after a crash adds the signal and the stack of the crashed thread.
  Turn its Notidesk addresses into names with `atos` and the dSYM of that build.

The Windows app (`onatakduman/notidesk-windows`) has the same features, names and defaults.
When you change behaviour here, make the same change there or say what is left.

## Pitfalls we already hit

- **Header values:** URLSession cuts a header at the first character outside Latin-1. Pass
  every value through `HeaderText.encode` (RFC 2047, which ntfy decodes).
- **Connections per host:** the default of 6 leaves the seventh topic waiting forever.
- **Don't read the stream with `bytes.lines`:** it also breaks at U+0085 and U+2028.
- **An open sheet stops the app from quitting**, and with it a restart of the Mac. The app
  delegate clears `preventsApplicationTerminationWhenModal` for every sheet.
- **Open sheets with `AppState.present`**: setting `activeSheet` replaces an open sheet and
  throws away what was typed.
- **Show errors below a `Form`, not in it:** a form scrolls, and the message ends up out of sight.
- **Uploads read from disk** (`upload(fromFile:)`); hold the security scope until they end.

## Fixing something

1. Reproduce first; the Windows app is the behavioral reference.
2. Build: `xcodebuild -project Notidesk.xcodeproj -scheme Notidesk -configuration Debug build`.
   Keep 0 errors and 0 warnings.
3. Verify in the running app with real ntfy traffic
   (`curl -d hi ntfy.sh/<test-topic>`): a message arrives, messages sent while the app was
   closed show up after launch, and messages sent from the app itself don't notify.
   - The sandbox container (`~/Library/Containers/com.onatakduman.notidesk`) is not writable
     from a shell. To seed test data, build once with `CODE_SIGN_ENTITLEMENTS=` (no
     sandbox); the app then uses `~/Library/Application Support/com.onatakduman.notidesk`.
     Delete that folder afterwards. Add `PRODUCT_BUNDLE_IDENTIFIER=<other id>` to keep the
     installed app's data out of the test. Such a build may not show notifications.
   - To test the Supporter purchase, run from Xcode (the scheme uses `Notidesk.storekit`; no
     real payment). The scheme also has two disabled launch arguments,
     `-NotideskShowSettings YES` and `-NotideskSettingsTab about` (Debug builds only), that
     open Settings on a given tab (`general`, `notifications`, `accounts`, `about`).
     `-NotideskShowAgentSheet YES` opens Connect an Agent.
   - Custom sounds are converted to CAF in the container's `Library/Sounds` (the only
     folder macOS plays notification sounds from; at most 30 seconds).
   - If notifications don't show, check Settings › Notifications first: it shows whether
     macOS allows them. `/usr/bin/log show --predicate 'process == "Notidesk"'` lists
     `Adding notification request` lines (in zsh, plain `log` is a shell builtin).
4. The UI is in English and Turkish (`Notidesk/Localizable.xcstrings`). Every new
   user-facing string needs a Turkish entry: literals in `Text`, `Button`, `Label` etc. are
   picked up automatically; text kept in a `String` must use `String(localized:)`. Building
   with `xcodebuild` doesn't update the catalog, so add the entries by hand (or open the
   project in Xcode once). Test with `open Notidesk.app --args -AppleLanguages "(tr)"`.
   Settings › General › Language overrides the macOS language for the app.
5. Commit with an imperative subject and a body that explains why. No `Co-Authored-By` or
   `Claude-Session` trailers.

## Publishing a release

**Only publish when the user asks.**

1. `main` contains the changes and is pushed.
2. Optional dry run (no upload, no release): run the Release workflow by hand
   (`gh workflow run release.yml -f version=1.0.0`).
   - TestFlight only (no tag, no GitHub Release):
     `gh workflow run release.yml -f version=1.1.0 -f testflight=true`.
3. Tag and push: `git tag -a v1.0.1 -m "Notidesk 1.0.1" && git push origin v1.0.1`.
4. Watch: `gh run list --workflow release.yml --limit 1`, then `gh run watch <id> --exit-status`.
5. The build appears in App Store Connect → TestFlight after processing. Submitting it for
   review (release notes, "Add for Review") is done by the user in App Store Connect.

The build number is the workflow run number, so reruns of a failed run reuse it; if the
App Store upload already succeeded, start a new run (new tag or dispatch) instead.

### Credentials

Agents never read, print or type any of these values; the user sets them with `gh secret set`.

- `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8`: App Store Connect team API key
  "Notidesk - Mac Release". It **must have the Admin role**: with Developer, cloud signing
  fails with `Cloud signing permission error`. A key's role can't be changed; create a new
  key instead. Used for App Store signing/upload and for notarization.
- `DEVELOPER_ID_P12` (base64 of a password-protected `.p12`) and `DEVELOPER_ID_P12_PASSWORD`:
  the Developer ID Application certificate and private key for the DMG. API keys can't use
  the cloud-managed Developer ID certificate (same `Cloud signing permission error`, even with
  Admin), so this one is a regular certificate. The workflow imports it into a throwaway
  keychain and deletes it at the end. To replace it: Xcode → Settings → Accounts → Manage
  Certificates → + → Developer ID Application, export it from Keychain Access as `.p12`, then
  `base64 -i cert.p12 | gh secret set DEVELOPER_ID_P12 --repo onatakduman/notidesk-macos`
  and `gh secret set DEVELOPER_ID_P12_PASSWORD --repo onatakduman/notidesk-macos`.
