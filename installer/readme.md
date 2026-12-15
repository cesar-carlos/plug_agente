# Instalador - Plug Agente

Este diretorio contem os artefatos e scripts locais para gerar o instalador
Windows.

Para gerar um **instalador de teste sem publicar**, execute
`python installer/build_local.py` na raiz do projeto. O comando compila
`HEAD` em uma cópia temporária. Veja [versão, pré-requisitos e arquivos gerados](../docs/install/release_guide.md#instalador-local-para-testes).

## Atualização sem certificado comercial

O modo gratuito usa `signing_provider=manifest` no workflow **Publish Windows Release**
(padrão) ou `python installer/build_installer.py` no build local. `--manifest-only` permanece como alias.
Esse modo exige chaves Ed25519 para feed e manifesto e mantém SHA-256, tamanho,
canal, versão crescente e permissões administrativas registradas. A primeira
instalação global requer administrador para registrar o serviço e proteger os
binários. Os executáveis não recebem Authenticode; o Windows poderá mostrar
publicador desconhecido na instalação manual.

O novo adaptador Windows usa exclusivamente o serviço: indisponibilidade não
aciona o helper com UAC. A aplicação automática **continua bloqueada** pelos gates
`kApplicationContractImplemented=false` e `applicationContractValidated=false`.
Transition acceptance is still in progress. Do not publish this candidate as
a completed automatic updater; production distribution remains subject to the
coordinated release gate. Consulte o [estado detalhado](../docs/implemente/plano_auto_update_evolution.md).

<a id="signpath-opcional"></a>

## Historical SignPath integration

The SignPath Foundation declined the application on 2026-10-06 because
the project did not meet its public visibility criteria. The archived
integration staged components and the uninstaller before the final installer.
Its intermediate files in `installer/signpath-work` are unsuitable for distribution.

The [current builder](build_installer.py) rejects `--prepare-signpath`,
local signing certificates and providers other than `manifest`.
The [official workflow](../.github/workflows/release.yml) exposes only
`manifest`. Use the [release guide](../docs/install/release_guide.md#release-eligibility)
for required keys, verification and approval.

The installer displays the privacy notice before installation and copies the
MIT and Montserrat licenses. The interface uses bundled fonts without Google
font requests. The original dependency scan found MIT, BSD, Apache and MPL
texts; this remains a heuristic, not a complete binary redistribution audit.

Automatic-application status and acceptance are maintained only in the
[updater plan](../docs/implemente/plano_auto_update_evolution.md).

References: [SignPath conditions](https://signpath.org/terms.html),
[GitHub integration](https://docs.signpath.io/trusted-build-systems/github),
[Inno Setup signed uninstaller](https://jrsoftware.org/ishelp/topic_setup_signeduninstaller.htm).

## Fluxo recomendado

Para publicacao final, prefira o workflow manual **Publish Windows Release** em
GitHub Actions. O fluxo local abaixo continua sendo a forma recomendada para
depurar build e instalador na maquina de desenvolvimento.

```bash
python installer/build_installer.py
```

A dependencia `odbc_fast` vem do pub.dev. O build prepara a biblioteca nativa
da release oficial correspondente ao `pubspec.lock`, verifica o SHA-256 e
inclui `data/odbc_native_manifest.json` no bundle, sem compilar o engine Rust.

Esse comando executa:

1. `flutter build windows --release` (gera `plug_agente.exe` e
   `plug_update_helper.exe` no bundle Release). Passe `--sync-version` se
   quiser sincronizar `pubspec.yaml`, `installer/setup.iss` e
   `lib/core/constants/app_version.g.dart` via `update_version.py` antes do
   build. Sem essa flag a versao atual e preservada (util para testes locais).
2. `python tool/elevated/build_elevated_runner.py --release-only` (compila o helper Dart
   `plug_agente_elevated_runner.exe` em `tool/plug_agente_elevated_runner/` e
   copia para o bundle Release). O script falha cedo se esse helper nao
   estiver no bundle.
3. Compila e valida também `updater/plug_update_service.exe`, `plug_update_client.exe` e `plug_update_worker.exe`. O instalador coloca controle em `%ProgramFiles%\PlugAgenteUpdater` e workers em `workers/<versão+build>`, fora do bundle substituído. `build_installer.py` compila o parâmetro `MyAppWorkerVersion` a partir do `pubspec.yaml`.
4. Validacao de que `plug_agente.exe`, `plug_update_helper.exe` e
   `plug_agente_elevated_runner.exe` estao no bundle Release.
5. Check embedded feed public keys in the application and native updater client.
6. Compile [setup.iss](setup.iss) with ISCC and verify the resulting package
   against its [local build evidence](../docs/install/release_guide.md#processo-local-manual).
   The release workflow signs the distribution manifest and feed with Ed25519.

Quando o ambiente ou `.env` define `AUTO_UPDATE_FEED_URL`,
`AUTO_UPDATE_CHANNEL`, `AUTO_UPDATE_REQUIRE_VALID_SIGNATURE`,
`AUTO_UPDATE_FEED_PUBLIC_KEY` ou `AUTO_UPDATE_REQUIRE_FEED_SIGNATURE`, o build
injeta esses valores via `--dart-define`. Sem override de feed, o app usa o
feed oficial padrao.

The builder requires `AUTO_UPDATE_REQUIRE_VALID_SIGNATURE=false`,
`WINDOWS_CODE_SIGNING_REQUIRED=false` and `AUTO_UPDATE_REQUIRE_FEED_SIGNATURE=true`.
It supplies these defaults when unset and rejects conflicting values.

O build embute as mesmas chaves públicas no Dart e no supervisor nativo. O
canal também é compilado no setup, para enrollment e `install-mode.ini`.
Instalação interativa global oferece autorização do serviço; instalação
silenciosa nova exige `/AUTOUPDATE=1`. Upgrades silenciosos preservam a
autorização administrativa existente. Desmarcar a opção revoga aplicações
futuras. Enrollment valida publicador, ACL e contrato do serviço já registrado.

Enrollment does not override the automatic-application gates described above.

Para validar a sintaxe do Inno Setup sem o bundle Flutter (o mesmo gate do
job `iss-syntax` no Flutter CI), rode:

```bash
python tool/release/release_preflight.py --compile-iss
```

Esse comando chama `ISCC /DCOMPILE_SCRIPT_ONLY` e grava o exe em um diretorio
temporario (nunca em `installer/dist`). A diretiva omite a secao `[Files]`
porque o payload Release nao existe em PRs.

Version preflight, embedded feed-key checks, release workflow inputs and
provider-specific signing requirements are maintained in the
[release guide](../docs/install/release_guide.md). Follow that guide before
publication. Do not use local build success to bypass its release gates.

## Saida

```text
installer/dist/PlugAgente-Setup-{MAJOR.MINOR.PATCH}.exe
```

Esse nome precisa bater com a tag da release para o workflow de appcast.

## Fonte operacional

Para processo completo de versionamento, release, appcast e auto-update, use:

- [docs/install/readme.md](../docs/install/readme.md)
- [docs/install/release_guide.md](../docs/install/release_guide.md)
- [docs/install/auto_update_setup.md](../docs/install/auto_update_setup.md)
