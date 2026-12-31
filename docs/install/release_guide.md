# Guia de Release e Versionamento

[Windows guides](readme.md) · [Teste sem publicar](#instalador-local-para-testes) · [Preflight](#pre-validacao-local-antes-do-ci) · [Publication workflow](#processo-recomendado) · [Local build](#processo-local-manual) · [Exception history](#stable-release-exceptions)

## Instalador local para testes

A compilação usa Flutter 3.50.4 e Dart 3.14.4, como no CI. O agente mantém
a linguagem Dart 3.10. As dependências resolvidas exigem SDK Dart 3.14 ou
superior. A validação anterior ao Inno Setup exige as DLLs do Visual C++ e
os arquivos não vazios `cnativeapi.dll`, `flutter_local_notifications_windows.dll`,
`WinSparkle.dll` e `auto_updater_winsparkle_plugin.dll` no diretório Release.

Na raiz do projeto, execute no PowerShell do Windows

```powershell
python installer/build_local.py
```

Se o Git acusar `detected dubious ownership`, confirme a origem e o dono
da pasta. Para um repositório confiável de outro usuário do Windows, use
o comando abaixo. A exceção vale apenas para a leitura desta pasta durante
a execução e não altera a configuração global do Git.

```powershell
python installer/build_local.py --trust-checkout
```

O [comando local](../../installer/build_local.py) usa **somente o último commit
da branch atual** (`HEAD`). Alterações ainda sem commit, mesmo adicionadas ao
índice, ficam de fora. Confira a origem com `git log -1 --oneline` e
`git status --short`. Para compilar alterações em andamento diretamente na
pasta de trabalho, consulte o [fluxo manual](#processo-local-manual).

O comando incrementa o patch e usa build 1. Por exemplo, de `1.9.5+1` gera
`1.9.6+1`. Repetir o comando sobre o mesmo commit mantém a versão e cria
outra pasta. Para testar uma sequência de versões, escolha explicitamente
uma versão curta superior à de `HEAD` e um número de build positivo.

```powershell
python installer/build_local.py --version 1.9.6+2
```

### Preparar a máquina

- Use Git com acesso ao repositório, Python 3.12 ou superior, Flutter para
  Windows e Visual Studio com a carga de trabalho de C++ para desktop.
  Confira `flutter doctor -v`. Instale Inno Setup 6 ou 7. Se estiver fora
  dos diretórios padrão, inclua a pasta de `ISCC.exe` no `PATH`.
- Configure a [chave pública Ed25519 do feed](auto_update_setup.md#github-actions-configuration)
  em `AUTO_UPDATE_FEED_PUBLIC_KEY` no ambiente ou no `.env` da raiz. O ambiente
  tem prioridade. O script não copia o `.env` local. Dispensa chave privada,
  certificado Authenticode e credenciais de publicação.
- A compilação pode baixar dependências do Flutter e a biblioteca nativa
  ODBC. Reserve espaço para uma compilação completa na pasta temporária.

### Conferir o resultado

1. O comando exporta o commit para uma pasta temporária. Nela, ajusta
   `pubspec.yaml`, registra `Status: local` no changelog e sincroniza a versão
   do aplicativo e do Inno Setup.
2. A pré-validação verifica versões e ferramentas sem consultar tags remotas.
   O [compilador do instalador](../../installer/build_installer.py) gera o
   pacote Windows. Uma segunda verificação confere o instalador e a presença
   da chave no aplicativo e no cliente de atualização antes de salvar a saída.
3. Abra o caminho impresso no final. Cada pasta
   `installer/dist/teste-local-<versão+build>-<commit>-<id>/` contém o
   `PlugAgente-Setup-<versão>.exe`, o resumo `.exe.sha256` e o registro
   `.keys.json`. O nome do executável omite o número de build. Guarde os
   três arquivos juntos. A cópia de compilação é removida ao terminar.

For extra checkouts or manual packaging, follow the
[local cleanup checklist](../testing/readme.md#clean-up-after-local-tests).
The builder only cleans up the temporary directories it owns.

Para conferir o arquivo após copiá-lo, execute na pasta do instalador

```powershell
$exe = Get-Item -Path .\PlugAgente-Setup-*.exe
$esperado = (Get-Content -LiteralPath "$($exe.FullName).sha256" -Raw).Split(' ')[0]
if ((Get-FileHash -LiteralPath $exe.FullName -Algorithm SHA256).Hash -ne $esperado) {
    throw 'O SHA-256 diverge. Descarte esta cópia.'
}
```

**Use uma VM de teste.** O pacote usa o mesmo `AppId` da instalação regular
e pode atualizar uma instalação existente. O Windows pode indicar publicador
desconhecido. A geração termina sem executar o instalador, criar commit ou
tag, acionar o workflow, publicar uma release ou atualizar o appcast.
O pacote mantém o feed padrão se o ambiente não definir outro. O teste
local não autoriza distribuição nem habilita a aplicação automática.

For an agent replacement test, record the full build number and source commit.
Follow the [recovery checks](../testing/e2e_hub.md#agent-installation-recovery)
to verify both the original ID and provisional cleanup.

<a id="bloqueio-coordenado-persona-v2"></a>

## Release eligibility

The [coordinated manifest](../../contracts/persona-v2-release.json) has
`ready: false` and 0 of 13 gates completed. Run
`python tool/release/check_persona_release.py` to check general readiness.
The check requires `shared-knowledge-and-compatibility` and all three
engine gates. See the [real-engine matrix](../communication/sql_operations.md#mandatory-real-engine-matrix).

For an individual release, the [publication check](../../tool/release/check_persona_release.py)
also accepts an exact approved tag, build and channel when the build matches
[pubspec.yaml](../../pubspec.yaml). [Recorded exceptions](#stable-release-exceptions)
cover only the named stable builds and their appcasts. They leave every
coordinated gate open. A dry run or an existing feed entry grants no approval
for another build.

The [official workflow](../../.github/workflows/release.yml) requires tests,
`signing_provider=manifest` and Ed25519 feed and manifest signatures.
[Automatic application by the Windows service](../implemente/plano_auto_update_evolution.md)
remains disabled independently of release eligibility.

## Versao e Tags

- A versao nasce em `pubspec.yaml`, no formato `MAJOR.MINOR.PATCH+BUILD`.
- `installer/update_version.py` sincroniza `installer/setup.iss` com a versao
  curta (`MAJOR.MINOR.PATCH`) e `lib/core/constants/app_version.g.dart` com a
  versao completa.
- Tags usam `v{MAJOR.MINOR.PATCH}`. Exemplo: `version: 1.2.6+1` exige tag
  `v1.2.6`.
- O CI falha se `pubspec.yaml`, `installer/setup.iss` e
  `lib/core/constants/app_version.g.dart` estiverem fora de sincronia.

## Changelog gate

Run `python tool/release/check_changelog.py` to check the current application
version, exact build, dated entries, descending order and nonempty change notes.
The normal preflight includes this check. Historical `tagged` entries prove Git
tags only; `local` entries record untagged version preparation. Neither implies
publication. Older missing entries were reconstructed from Git commit ranges;
existing detailed notes were retained.

Before publishing, move all pending changes from `Unreleased` into the target
version, set its exact `Build`, date and `Status: prepared`, and review the notes.
Keep the empty Unreleased heading. `publish_release.py` checks this before any
Git/tag/GitHub mutation; a missing entry, wrong build or pending changes blocks it.
This editorial status never overrides signing, installer or persona acceptance.
Application versions are independent of RPC and schema versions.

## Pre-validacao local (antes do CI)

The optional `--check-secrets` lookup warns if GitHub CLI is unavailable
or cannot list repository secrets. A successful local check in that case
leaves signing credentials unverified. All required tests still run.

Run from the repository root with a clean working tree and the version
files synchronized. For packaging changes, follow the [local build steps](#processo-local-manual).
Enter the same version and build as in `pubspec.yaml`.

```powershell
$version = Read-Host 'Target version (X.Y.Z)'
$buildNumber = Read-Host 'Build number'
python tool/release/pre_publish_release.py --version $version --build-number $buildNumber
```

O gate executa `flutter analyze`, `flutter test --exclude-tags "live || slow || perf"`,
`test/architecture/layer_boundaries_test.dart` e os testes Python de appcast.
Também imprime avisos sobre as chaves obrigatórias de assinatura do feed
e os comandos `gh workflow run` sugeridos.

Hook git opcional (pre-push em `main` quando `pubspec.yaml`, `lib/` ou `test/` mudam):

```powershell
python tool/dev/install_git_hooks.py
# pular uma vez: $env:SKIP_RELEASE_GATE = '1'
```

## Processo Recomendado

1. Run [local preflight](#pre-validacao-local-antes-do-ci). The
   [Release Preflight workflow](../../.github/workflows/release-preflight.yml)
   can also build the installer without publishing.
2. Select **Publish Windows Release** on `main` with `dry_run=true` to
   validate the target version and build in a temporary workspace.
3. Check [release eligibility](#release-eligibility) before running with
   `dry_run=false`. The workflow checks that the tested and packaged source
   trees match, then publishes the version, tag, setup and signed manifest.
4. Check **Update Appcast on Release** and [verify the feed](#4-verify-the-feed).
   The publish job calls the reusable workflow with the standard GitHub token.

| Workflow input | Selection |
| --- | --- |
| `version` and `build_number` | Short version `X.Y.Z` and the build suffix from `pubspec.yaml` |
| `run_tests` | `true` for publication |
| `signing_provider` | `manifest` |
| `prerelease` | `false` for stable, `true` for beta |
| `dry_run` | `true` to validate without committing, tagging or publishing |

Configure `APPCAST_SIGNING_PRIVATE_KEY` and `AUTO_UPDATE_FEED_PUBLIC_KEY`
as described in [feed setup](auto_update_setup.md#github-actions-configuration). Keep the private key
in release secrets. The initial rollout is 5%. Observe each stage for at
least 48 hours before advancing to 25% and then 100%.

## Processo Local Manual

### 1. Atualizar versao

Set `version: X.Y.Z+BUILD` in [pubspec.yaml](../../pubspec.yaml) and review
the [changelog requirements](#changelog-gate). Read the values for the
following steps directly from the project file.

```powershell
$pubspec = Get-Content -LiteralPath pubspec.yaml -Raw
if ($pubspec -notmatch '(?m)^version:\s*(\d+\.\d+\.\d+)\+(\d+)\s*$') {
    throw 'Expected version X.Y.Z+BUILD in pubspec.yaml'
}
$version = $Matches[1]
$buildNumber = $Matches[2]
```

### 2. Gerar build Windows e instalador

Run each step only after the previous command succeeds. Configure the public
feed key in the build environment before packaging.

```powershell
python installer/update_version.py
python tool/release/release_preflight.py --version $version --build-number $buildNumber --allow-dirty --require-iscc --check-pages
python installer/build_installer.py
python tool/release/release_preflight.py --version $version --build-number $buildNumber --allow-dirty --check-installer --feed-public-key "$env:AUTO_UPDATE_FEED_PUBLIC_KEY"
```

The [builder](../../installer/build_installer.py) uses the [locked ODBC package](../../pubspec.lock).
[Native preparation](../../tool/odbc/prepare_package_native.py) checks the published
SHA-256 and sets the library path for the build hook. The builder verifies
the bundled DLL and records its origin and hashes in `data/odbc_native_manifest.json`.

Local build stages and component packaging are maintained in the
[installer guide](../../installer/readme.md#fluxo-recomendado).
The `--manifest-only` flag is a compatibility alias for the default build.

The second preflight (`--check-installer --feed-public-key`) validates local
packaging evidence in `installer/dist/PlugAgente-Setup-<version>.keys.json`.
The builder checks every expected key in `data/app.so` and the native updater
client before and after Inno compilation, then binds those payload hashes to the
installer SHA-256. Preflight rechecks the installer and original bundle hashes;
missing/stale evidence or a missing key fails closed. Keep the bundle and sidecar
with the build evidence. Searching plaintext in the compressed setup is invalid.
This local build record is not signed distribution evidence, installer extraction,
or release approval; feed/manifest signatures and acceptance gates remain required.

See [official settings](auto_update_setup.md#configuracao-padrao) for the
feed URL, channel and public keys. The expected output is
`installer/dist/PlugAgente-Setup-{MAJOR.MINOR.PATCH}.exe`.

<a id="3-revisar-e-commitar-artefatos-versionados"></a>
<a id="4-criar-tag"></a>
<a id="5-publicar-release-no-github"></a>

### 3. Review and publish

Review changes to `pubspec.yaml`, `installer/setup.iss` and
`lib/core/constants/app_version.g.dart` separately from runtime changes.
Use [Publish Windows Release](#processo-recomendado) for the version commit,
tag, executable, signed manifest and feed. Uploading the installer alone
leaves the release incomplete.

<a id="6-validar-automacao"></a>

### 4. Verify the feed

Check the [appcast workflow](../../.github/workflows/update-appcast.yml)
for the published commit. Confirm that the signed release manifest check,
local feed validation, Pages deployment and remote smoke check all passed.
The workflow verifies the downloaded installer against the signed manifest
and checks the manifest URL and SHA-256 in the signed feed entry.

For a read-only check of the newest published entry, use Python with
`cryptography>=42.0.0` and the trusted public keys from [feed setup](auto_update_setup.md#github-actions-configuration).
Run this from the repository root in PowerShell.

```powershell
if ([string]::IsNullOrWhiteSpace($env:AUTO_UPDATE_FEED_PUBLIC_KEY)) {
    throw 'Set the trusted Ed25519 public keys before inspecting the feed.'
}
$report = New-Item -ItemType Directory -Path (Join-Path $env:TEMP ([guid]::NewGuid().ToString()))
$metadata = Join-Path $report.FullName 'appcast.env'
python tool/appcast/appcast_manager.py inspect-url `
    --feed-url https://cesar-carlos.github.io/plug_agente/appcast.xml `
    --public-keys "$env:AUTO_UPDATE_FEED_PUBLIC_KEY" `
    --env-file $metadata --release-body-file (Join-Path $report.FullName 'release_body.txt')
if ($LASTEXITCODE -ne 0) { throw 'Feed inspection failed' }
Get-Content -LiteralPath $metadata
```

Compare `FULL_VERSION`, `CHANNEL`, `ROLLOUT_PERCENTAGE`, the installer URL,
size and hash, and both `MANIFEST_URL` and `MANIFEST_SHA256` with the intended
release. Treat missing manifest fields as a failed check for current builds.
`inspect-url` checks the entry signature and any attached manifest binding.
It reads expected values from the feed itself and does not download the
installer. Use the workflow results above for independent asset verification.

For a local feed, use `appcast_manager.py validate-file` with the publication
inputs from the workflow, including `--manifest-url`, `--manifest-sha256`,
`--release-body-file` and `--public-keys`.

To compare the latest entry with GitHub release metadata, install Python
`cryptography` and use [validate_release.py](../../tool/appcast/validate_release.py).
Set the tag, build, channel and rollout from the approved release. This example
uses the stable 1.9.5+1 rollout.

```powershell
python tool/appcast/validate_release.py --tag v1.9.5 --full-version 1.9.5+1 `
    --channel stable --rollout-percentage 5 --appcast ./appcast.xml `
    --public-keys "$env:AUTO_UPDATE_FEED_PUBLIC_KEY"
if ($LASTEXITCODE -ne 0) { throw 'Release comparison failed' }
```

Replace `--appcast ./appcast.xml` with `--feed-url <published-url>` for a live
feed. The tool reads both asset URLs and SHA-256 digests from GitHub and
checks the signed enclosure and manifest binding. It allows legacy releases
without a manifest when the feed also omits it. Keep the workflow checks for
downloaded assets and the mandatory manifest on current releases.

## Tooling do Appcast

Review the [appcast modules, workflows and tests](auto_update_setup.md#fonte-de-verdade-do-appcast)
before changing publication automation.

## Fluxo Manual para Depuracao

Use the [local installer workflow](../../installer/readme.md#fluxo-recomendado)
to debug packaging. A raw Flutter build followed by ISCC omits required native
components and signing checks.

For Inno syntax only (without a Flutter payload):

```powershell
python tool/release/release_preflight.py --compile-iss
```

## Seguranca Operacional

- Review [release eligibility](#release-eligibility) before publishing either the installer or the appcast.

- The [installer guide](../../installer/readme.md) owns component signing details;
  the [auto-update guide](auto_update_setup.md) owns runtime feed validation.

- A retencao do `appcast.xml` e limitada pelo workflow (`MAX_APPCAST_ITEMS=10`)
  para evitar crescimento indefinido do feed.
- O feed oficial e publicado via GitHub Pages; a configuracao unica esta em
  [auto_update_setup.md](auto_update_setup.md).
- O CI executa `actionlint` nos workflows para detectar problemas de sintaxe,
  expressoes e scripts inline antes de usar o fluxo de release.

## Stable release exceptions

The records below are ordered by build, newest first. Match each approved
build against the [release check](../../tool/release/check_persona_release.py).
Tests, signature verification and the initial 5% rollout remain required.
The risks include outstanding real consumer and dataset evaluation, installed
upgrade and rollback, and coordinated image evidence for each gate.

### Autorização da v1.9.5+1

Em 3 de dezembro de 2026, o responsável pediu gerar a versão com todas as
alterações e publicar. A exceção vale apenas para `v1.9.5` / `1.9.5+1` no
canal estável. Permanecem obrigatórios os testes, a assinatura Ed25519, o
appcast e o rollout inicial de 5%. Os 13 gates coordenados continuam abertos.
Esta autorização não cobre outra versão. Não certifica ciclo de vida SCM
instalado nem operações SQL de produção.

### Autorização da v1.9.4+2

Em 20 de novembro de 2026, o responsável confirmou a publicação em produção após
ser informado dos 13 critérios coordenados em aberto e da necessidade de publicar
a dependência ODBC corrigida. A exceção vale apenas para `v1.9.4` / `1.9.4+2`
no canal estável. Permanecem obrigatórios os testes, a assinatura Ed25519, o
appcast e o rollout inicial de 5%. A homologação de pagar e receber usou dados
sintéticos e a instalação operacional da Campo continua sem validação.

### Autorização da v1.9.3+1

Em 17 de novembro de 2026, após a preparação validada do instalador e aprovação do Flutter CI, o responsável respondeu explicitamente "Aceitar para 1.9.3+1 e publicar". A exceção cobre somente `v1.9.3` / `1.9.3+1` no canal estável, incluindo seu appcast, mantendo assinaturas, testes técnicos e rollout inicial de 5%. Foram aceitos os riscos pendentes de avaliação com consumidor/dataset real, upgrade/rollback instalados e evidências coordenadas dos 13 gates. Nenhum gate é considerado concluído por esta autorização. A causa específica do acesso negado no servidor ainda requer validação no cliente com os novos diagnósticos.

### Autorização da v1.9.2+1

Em 17 de novembro de 2026, o responsável respondeu explicitamente "Aceitar para 1.9.2+1 e instalar", autorizando esse build estável e a atualização do agente Campo. Foram enumerados e aceitos os riscos ainda pendentes de avaliação completa com consumidor/dataset real, ensaio instalado de upgrade/rollback e evidência da imagem coordenada. A exceção cobre somente `v1.9.2` / `1.9.2+1` no canal estável, sem aprovar nenhum dos 13 gates. Preservar assinatura, testes técnicos, workflow oficial e rollout inicial de 5%. As correções de paginação foram validadas em fixtures isoladas, sem repetir a consulta no ERP.

### Autorização da v1.9.1+1

Em 4 de novembro de 2026, o responsável aceitou os mesmos riscos em aberto para a tag estável `v1.9.1`, build `1.9.1+1` e o appcast estável desse build. A avaliação com consumidor real, o upgrade e o rollback instalados e a evidência da imagem coordenada continuam pendentes. Os 13 gates permanecem abertos. Esta autorização não cobre outra versão. A publicação usa o workflow oficial, com rollout inicial de 5%.

### Publicação estável da v1.9.0+1

Em 31 de outubro de 2026, o fluxo oficial publicou a tag `v1.9.0` como **Latest**.
O instalador estável tem SHA-256 `02b63e143a52039e6fe179c9eea123da7601187e2f7b2662525eee872beb1683` e acompanha o manifesto assinado. O GitHub Pages passou a servir o build `1.9.0+1` no canal `stable` com rollout inicial de **5%**. A verificação final do feed passou. [Release e ativos oficiais](https://github.com/cesar-carlos/plug_agente/releases/tag/v1.9.0) · [Execução de publicação](https://github.com/cesar-carlos/plug_agente/actions/runs/41222555905) · [Appcast público](https://cesar-carlos.github.io/plug_agente/appcast.xml)

A exceção autorizada cobre somente esse build estável e seu appcast. Foram aceitos os riscos da avaliação pendente com dataset revisado e consumidor real, da falta de ensaio instalado de upgrade e rollback, e da evidência incompleta da imagem coordenada por gate. O manifesto continua com `ready: false` e **0 de 13 gates aprovados**. [Manifesto coordenado](../../contracts/persona-v2-release.json) · [Matriz de homologação](../communication/sql_operations.md#mandatory-real-engine-matrix)

## Historical manual test distribution

O instalador anterior de homologação tem SHA-256 `26fdd6cca09e3b8e326ae054bf79e216e7d6c725215db45a0982145468d5fb0f`. Use o hash correspondente à distribuição que foi baixada. [Pré-release de homologação](https://github.com/cesar-carlos/plug_agente/releases/tag/homologation/1.9.0)

The 1.9.0 manual-test exception covered only the GitHub prerelease on
`homologation/1.9.0` at `bb592cdddd56efbf682778596811db886a1e381c`.
Verify the prerelease SHA-256, checksum file and packaging evidence.
Only the installer and checksum belong in that draft. Verify both uploads,
keep the prerelease flag enabled and Latest disabled. This distribution
does not use the Windows release or appcast workflows.
