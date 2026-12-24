# Windows installation and releases

[Documentation](../readme.md) · [Release eligibility](release_guide.md#release-eligibility) · [Stable build exceptions](release_guide.md#stable-release-exceptions)

For changes to the installer, feed or service, see the
[Windows implementation and tests](../implemente/index/windows.md).

For an existing installation, use the [full installer](auto_update_setup.md#update-an-installed-agent).
Optional repair skips application files. The Windows service still cannot apply
automatic updates. See the [remaining acceptance work](../implemente/plano_auto_update_evolution.md#trabalho-restante--homologação-e-liberação).

1. Check [vault compatibility and backups](installation_guide.md#before-upgrading).
   If a previous update was interrupted, preserve the journal and
   [check the service records](auto_update_setup.md#windows-service-records) before proceeding.
2. Follow the [installation steps](installation_guide.md#passo-1-download-do-instalador).
3. [Verify the installed build](installation_guide.md#verify-the-installation),
   then check [hub registration and heartbeat](../communication/readme.md#connect-the-desktop-agent).

## Guides

| Task | Document |
| --- | --- |
| Check Windows compatibility, prerequisites and startup behavior | [Requirements](requirements.md) |
| Install, uninstall and verify the application | [Installation guide](installation_guide.md) |
| Replace a lost installation and keep existing hub links | [Recover the original agent ID](installation_guide.md#recover-the-original-agent-id) |
| Build a local test installer without publishing | [One-command Windows build](release_guide.md#instalador-local-para-testes) |
| Prepare versions, signing, builds and release publication | [Release guide](release_guide.md) |
| Choose service enrollment or optional repair | [Installer modes and switches](installation_guide.md#updater-authorization) |
| Configure feeds and diagnose the updater | [Auto-update guide](auto_update_setup.md) |
| Inspect local installer build details and historical signing options | [Installer directory](../../installer/readme.md) |
| Review update threats and accepted limitations | [Threat model](../security/auto_update_threat_model.md) |

For a client installation, read requirements before following the installation
guide. [PlugPortMon](../../install_monitor.bat) is optional and should be installed
only when required.

For release preparation, follow the release guide and its gates before invoking
publication workflows. Build or dry-run evidence alone does not authorize release.
Expected installer output: `installer/dist/PlugAgente-Setup-{version}.exe`.
