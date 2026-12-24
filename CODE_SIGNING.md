# Code signing policy

**Status: published releases are not signed yet.** We are applying to SignPath Foundation. This page describes the policy
that will apply once the project is accepted:

> Free code signing provided by [SignPath.io](https://about.signpath.io), certificate by [SignPath Foundation](https://signpath.org).

## Team roles

- Committers and reviewers: [flashbackpa](https://github.com/flashbackpa)
- Approvers: [flashbackpa](https://github.com/flashbackpa)

Every signing request needs the manual approval of an approver. Changes from outside contributors are reviewed before they
are merged into `main`.

## What gets signed

Only files built from this repository: `OpenSessionForge.exe`, `osf-aggiorna.exe` (the updater), `osf-mcp.exe` (the bridge
for AI agents), the DLLs built from our source, the installer and its uninstaller. Third-party libraries, such as the
Flutter engine and the Microsoft Visual C++ runtime, are included as their authors publish them.

GitHub Actions builds every release on GitHub-hosted runners, from the public `main` branch. The scripts are
[`app/tool/rilascio.ps1`](app/tool/rilascio.ps1) and [`app/tool/installer.ps1`](app/tool/installer.ps1).

## Privacy policy

OpenSessionForge has no telemetry and sends no data to its authors. It uses the network only for:

- **Your connections:** the SSH, SFTP and RDP servers you open.
- **Updates:** the app checks GitHub for a new version at startup and every hour, and downloads it when you accept. You can
  turn the check off in Strumenti › Opzioni › Aggiornamenti. GitHub sees your IP address, as for any website visit.
- **Dashlane (optional):** on request, the app downloads the official Dashlane CLI from GitHub. That separate program
  contacts Dashlane under [Dashlane's privacy policy](https://www.dashlane.com/privacy).
- **AI agents (optional, off by default):** a program that you pair on the same PC can read the terminal windows you share
  with it, and write to them where you allow it. That program may send what it reads to its own provider, under that
  provider's privacy policy.

Sessions and the encrypted vault stay on your PC. The installer works for the current user, without administrator rights.
You can uninstall from Windows Settings, which asks whether to keep your sessions and vault.
