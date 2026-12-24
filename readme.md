# plug_agente

Plug Agente connects a Windows machine to `plug_server` over outbound
Socket.IO. It runs SQL through ODBC and executes approved local actions.
The supported databases are SQL Server, PostgreSQL and SQL Anywhere.

## Getting started

| Goal | Where to start |
| --- | --- |
| Install or upgrade | [Windows requirements](docs/install/requirements.md) and [installation guide](docs/install/installation_guide.md) |
| Reinstall after a format or resolve a duplicate CPF/CNPJ | [Recover the original agent ID](docs/install/installation_guide.md#recover-the-original-agent-id) |
| Connect a database | [ODBC settings and driver examples](docs/database/readme.md) |
| Integrate a hub | [Socket.IO and JSON-RPC contracts](docs/communication/readme.md) |
| Develop and test | [Windows development setup](docs/testing/readme.md#run-on-windows) and [local checks](docs/testing/readme.md#local-checks) |
| Resume work on a feature | [Implementation index by task, source and test](docs/implemente/readme.md) |
| Build a test installer without publishing | [Local Windows build](docs/install/release_guide.md#instalador-local-para-testes) |
| Review a release | [Changelog](CHANGELOG.md) and [publication criteria](docs/install/release_guide.md#release-eligibility) |

The [documentation index](docs/readme.md) also covers troubleshooting,
security, backup and acceptance evidence. Contributors can start with
[AGENTS.md](AGENTS.md).

## License

The project source code is licensed under the [MIT License](LICENSE).
Third-party components retain their respective licenses. Bundled Montserrat
fonts use the [SIL Open Font License](assets/fonts/montserrat/OFL.txt) and come
from the Google Fonts repository at commit
`8b0a1d0f5983c89bc2b93f1b5fb55f9e252744b5`.

## Code signing policy

The [Windows release workflow](.github/workflows/release.yml) uses
`signing_provider=manifest`. Ed25519 signatures protect the feed and manifest.
The Windows executables have no verified Authenticode publisher. The official
build rejects PFX and SignPath settings. See the [installer notes](installer/readme.md)
for the historical signing options.

The repository maintainer is [cesar-carlos](https://github.com/cesar-carlos).
Private signing keys stay in release secrets. Clients receive public keys only.
[Version-specific exceptions](docs/install/release_guide.md#stable-release-exceptions)
leave persona-v2 acceptance pending. [Automatic installation by the Windows
service](docs/implemente/plano_auto_update_evolution.md) remains disabled.

## Privacy policy

This notice describes the current source code. The operator configures the
hub, database connections and scheduled actions, and is responsible for the
data processed through them.

| Connection | Purpose and information involved |
| --- | --- |
| Configured hub (HTTP and Socket.IO) | Authentication, agent registration/profile, SQL requests and results, action results and operational health data. [Update diagnostics](docs/install/auto_update_setup.md#local-diagnostics) stay local. The agent does not forward them to the hub. |
| Configured ODBC database | Queries and their results, using the configured database credentials. The database may be local or on another host. |
| Configured SMTP server and recipients | Messages and any attachments selected by an email action. |
| GitHub Pages and release download hosts | Update checks and downloads. The default feed is `https://cesar-carlos.github.io/plug_agente/appcast.xml`; download destinations come from the feed. |
| [OpenCNPJ](https://opencnpj.org) | A company lookup sends the entered CNPJ to `api.opencnpj.org`. |
| [ViaCEP](https://viacep.com.br) | An address lookup sends the entered postal code to `viacep.com.br`. |
| Montserrat fonts | Font files are bundled with the application under the SIL Open Font License; displaying the interface does not request fonts from Google. |

Network services receive connection metadata, including the source IP address.
Their own policies apply; see [GitHub's privacy statement](https://docs.github.com/en/site-policy/privacy-policies/github-general-privacy-statement).
The operator should also review the terms of the configured hub, database,
SMTP provider and lookup services before sending data.

Configuration, history and logs are stored locally; credentials and tokens use
the platform's secure storage. Local logs and exported diagnostics may contain
operational information and must be reviewed before sharing. Uninstalling the
application must not be treated as a guarantee that stored data, backups or
information already sent to other systems have been erased.

The installer displays this privacy notice before installation.
Questions about data held by a configured service
should be directed to its operator. General software issues can be reported in
the [repository](https://github.com/cesar-carlos/plug_agente/issues); do not post
credentials, private logs or customer data there.
