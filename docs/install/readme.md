# Windows installation and releases

[Documentation](../readme.md) · [Release eligibility](release_guide.md#release-eligibility) · [Stable build exceptions](release_guide.md#stable-release-exceptions)

For an existing installation, review [vault migration and compatibility](installation_guide.md#before-upgrading)
before running Setup. The Windows service still cannot apply automatic updates.
See the [remaining acceptance work](../implemente/plano_auto_update_evolution.md#trabalho-restante--homologação-e-liberação).

## Guides

| Task | Document |
| --- | --- |
| Check Windows compatibility, prerequisites and startup behavior | [Requirements](requirements.md) |
| Install, uninstall and verify the application | [Installation guide](installation_guide.md) |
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
