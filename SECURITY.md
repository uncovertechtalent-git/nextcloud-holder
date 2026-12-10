# Security policy

Nextcloud Holder is a thin macOS shell around WebKit. It stores no credentials of its own: the login is
the normal Nextcloud web login, and cookies live in the system WebKit data store for this app. It talks
only to the server named in the local config file, plus the hosts that server redirects to for login.

## Reporting a vulnerability

Use GitHub's private vulnerability reporting: the **Security** tab of this repository, then **Report a
vulnerability**. Please do not open a public issue for a vulnerability.

This is a small project. Expect an acknowledgement within a week and a fix or a decision within a month.
There is no bug bounty.

## In scope

- Link routing that keeps a page from another host inside the app when it should go to the browser.
- Camera or microphone access granted to any origin other than the configured server.
- Downloads written outside `~/Downloads`.
- Weaknesses in `.github/workflows` (token scope, injection, unpinned actions).

## Out of scope

- Flaws in Nextcloud itself or its apps: report those to Nextcloud.
- The app is signed ad hoc and not notarised; that is a known, documented choice.
