# Nextcloud Holder

A small native macOS app that holds one Nextcloud server in one window. Each Nextcloud app (Files,
Mail, Calendar, Deck, Talk, Notes, or whatever you list) runs in its own web view, created on first use
and kept alive. Switching apps keeps scroll position, half-written drafts, uploads and Talk calls
exactly where they were. Tabs without a browser.

The holder has no sidebar of its own. Use Nextcloud's own app menu as the rail: install the
[Side Menu](https://apps.nextcloud.com/apps/side_menu) app and set it to stay open
(`occ config:app:set side_menu always-displayed --value=1`). When you click an app in that menu, the
holder brings that app's panel to the front instead of loading it in the current one.

## How it works

| Piece | Behaviour |
|---|---|
| Panels | One `WKWebView` per app (the configured ones plus every app in Nextcloud's app menu), all in one window. The front panel is the top view; the others stay in the window under it, so WebKit never pauses them. |
| Routing | A link click to `/apps/<id>/` of another configured app switches panels. A link to the app's root only shows the panel; a deep link (path, query or fragment) loads in that panel. Script that moves a settled page to another configured app (setting `location`) switches panels the same way, but never sends a URL to the browser. Redirects inside a load, form posts, reloads and back or forward are never re-routed, so login flows work. |
| Session | All panels share the persistent WebKit data store: one login, kept across restarts. |
| Login | The normal Nextcloud login page, including any SSO redirect (OIDC, SAML). Hosts listed in `stayInAppHosts` stay in the app when a link points at them. |
| Outside links | Links to any other host open in the default browser; `mailto:` and other schemes go to the system. |
| Downloads | Saved to `~/Downloads`, with ` 2`, ` 3` added when a name is taken. |
| Talk | Camera and microphone prompts are shown only for the configured server; every other origin is denied. |
| Toolbar | Back, Forward and Reload for the panel in front. |
| Keys | Cmd+1 to Cmd+9 switch apps in config order; Cmd+R reload; Cmd+[ and Cmd+] back and forward; Cmd+= / Cmd+- / Cmd+0 zoom. Closing the window hides it; panels stay alive until Quit. |

The routing and config rules live in `Sources/HolderCore` with no AppKit dependency, so a Windows or
Linux shell can reuse them and read the same config file.

## Config

`~/Library/Application Support/Nextcloud Holder/config.json`, created on first launch after asking for
the server address. `HOLDER_CONFIG=/path/to/config.json` overrides the location. See
[`config.example.json`](config.example.json).

| Key | Meaning |
|---|---|
| `server` | Base URL of the Nextcloud server, with its path if it has one (`https://example.com/nextcloud`). |
| `apps` | The panels, in menu order. `id` is the Nextcloud app id (the `<id>` in `/apps/<id>/`; Talk is `spreed`); `title` is optional. |
| `startApp` | The panel shown at launch; defaults to the first app. |
| `stayInAppHosts` | Extra hosts that stay inside the holder on a link click, for example your identity provider. |
| `menuApps` | Default `true`: every app in Nextcloud's own app menu also gets a kept-alive panel. The list is read from the navigation API (`/ocs/v2.php/core/navigation/apps`) once per launch after login, and those apps appear in the Go menu after the configured ones. Set `false` to keep panels to the `apps` list. |

## Build

Needs macOS 13 or later and the Swift toolchain (Xcode or the Command Line Tools). No other dependencies.

```bash
scripts/test.sh                 # unit tests for config and routing
scripts/build-app.sh --install  # builds, signs ad hoc, copies to ~/Applications
```

The app is signed ad hoc and not notarised. A copy you build yourself opens normally; a copy downloaded
from elsewhere needs right-click, Open the first time.

## Keep-alive self-test

```bash
HOLDER_SELFTEST_OUT=/tmp/holder-selftest "$HOME/Applications/Nextcloud Holder.app/Contents/MacOS/NextcloudHolder"
```

The app opens every configured panel, plants a random marker in each page's JavaScript memory, clicks a
link from the first app to the second (routing check), switches through all panels again and reads the
markers back. A marker survives only if the panel was neither reloaded nor recreated. When the last
panel shows a login page with a `user_oidc` single-sign-on button, it clicks that too and checks the
panel follows the redirect to the identity provider with nothing sent to the browser. Results go to
`selftest.json` plus one PNG per panel; exit code 0 means every check passed. The snapshots show your
pages, so keep the output directory local.

## Logs

Every main-frame navigation decision is logged at notice level, which macOS keeps on disk. Each entry has
the panel, the WebKit navigation type, the kind, the target app id and the result, never a URL:

```bash
/usr/bin/log show --last 30m --predicate 'subsystem == "io.github.uncovertechtalent-git.nextcloud-holder"'
```

## Known limits

- **Passkeys do not work inside the holder.** WebKit in a third-party app needs Apple's managed
  browser entitlement for WebAuthn, which is granted to browsers only. Use a TOTP code (or another
  non-WebAuthn factor) at your identity provider.
- No unread badges or desktop notifications yet; no menu-bar mode yet.
- macOS only for now.

## Repository rules

The ruleset for `main` is kept as code in [`.github/rulesets/main.json`](.github/rulesets/main.json):
pull requests only, one approval after the last push, squash merges, linear history, and the CI job
`lint, test, build app` green on the current head. Apply or update it with
`gh api --method POST repos/<owner>/<repo>/rulesets --input .github/rulesets/main.json`.

## License

MIT
