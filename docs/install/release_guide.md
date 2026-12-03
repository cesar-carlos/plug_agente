# Guia de Release e Versionamento

> Revisão de 2026-10-06: `signing_provider=manifest` (padrão no publish) e
> `build_installer.py` (ou o alias `--manifest-only`) exigem Ed25519 do feed/manifesto e SHA-256,
> sem certificado Authenticode. Exigências de certificado neste guia se aplicam
> aos provedores opcionais `pfx`/`signpath`. As chaves do feed continuam obrigatórias.
> O novo adaptador Windows usa o serviço sem fallback com UAC, mas a aplicação
> automática permanece bloqueada até concluir e homologar a transição. Consulte
> o [estado atual](../implemente/plano_auto_update_evolution.md) antes de publicar.


Fonte operacional para versionamento, build do instalador, tag e publicacao do
Plug Agente.

### Publicação estável da v1.9.0+1

Em 31 de outubro de 2026, o fluxo oficial publicou a tag `v1.9.0` como **Latest**.
O instalador estável tem SHA-256 `02b63e143a52039e6fe179c9eea123da7601187e2f7b2662525eee872beb1683` e acompanha o manifesto assinado. O GitHub Pages passou a servir o build `1.9.0+1` no canal `stable` com rollout inicial de **5%**. A verificação final do feed passou. [Release e ativos oficiais](https://github.com/cesar-carlos/plug_agente/releases/tag/v1.9.0) · [Execução de publicação](https://github.com/cesar-carlos/plug_agente/actions/runs/41222555905) · [Appcast público](https://cesar-carlos.github.io/plug_agente/appcast.xml)

A exceção autorizada cobre somente esse build estável e seu appcast. Foram aceitos os riscos da avaliação pendente com dataset revisado e consumidor real, da falta de ensaio instalado de upgrade e rollback, e da evidência incompleta da imagem coordenada por gate. O manifesto continua com `ready: false` e **0 de 13 gates aprovados**. [Manifesto coordenado](../../contracts/persona-v2-release.json) · [Matriz de homologação](../communication/sql_operations.md#mandatory-real-engine-matrix)

### Autorização da v1.9.1+1

Em 4 de novembro de 2026, o responsável aceitou os mesmos riscos em aberto para a tag estável `v1.9.1`, build `1.9.1+1` e o appcast estável desse build. A avaliação com consumidor real, o upgrade e o rollback instalados e a evidência da imagem coordenada continuam pendentes. Os 13 gates permanecem abertos. Esta autorização não cobre outra versão. A publicação usa o workflow oficial, com rollout inicial de 5%.

### Autorização da v1.9.2+1

Em 17 de novembro de 2026, o responsável respondeu explicitamente "Aceitar para 1.9.2+1 e instalar", autorizando esse build estável e a atualização do agente Campo. Foram enumerados e aceitos os riscos ainda pendentes de avaliação completa com consumidor/dataset real, ensaio instalado de upgrade/rollback e evidência da imagem coordenada. A exceção cobre somente `v1.9.2` / `1.9.2+1` no canal estável, sem aprovar nenhum dos 13 gates. Preservar assinatura, testes técnicos, workflow oficial e rollout inicial de 5%. As correções de paginação foram validadas em fixtures isoladas, sem repetir a consulta no ERP.

O instalador anterior de homologação tem SHA-256 `26fdd6cca09e3b8e326ae054bf79e216e7d6c725215db45a0982145468d5fb0f`. Use o hash correspondente à distribuição que foi baixada. [Pré-release de homologação](https://github.com/cesar-carlos/plug_agente/releases/tag/homologation/1.9.0)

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

## Bloqueio coordenado persona-v2

`python tool/release/check_persona_release.py` requires all coordinated gates in
[contracts/persona-v2-release.json](../../contracts/persona-v2-release.json),
including `shared-knowledge-and-compatibility`. The manifest remains
`ready: false` with no completed gates. Partial homologation does not authorize
installer, appcast or production publication.

## Pre-validacao local (antes do CI)

Rode o gate local com paridade ao publish workflow **antes** de disparar o CI:

```powershell
python tool/release/pre_publish_release.py --version 1.8.4
```

Equivalente manual:

```bash
python tool/release/release_preflight.py --version 1.8.4 --gate --check-secrets --print-publish-hints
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

O caminho preferencial e o workflow manual **Publish Windows Release** em
GitHub Actions. Ele atualiza a versao, valida sincronizacao, gera o instalador
Windows, cria commit/tag/release e anexa o asset correto.

Ordem sugerida:

1. `python tool/release/pre_publish_release.py --version X.Y.Z` (local).
2. (Opcional) `Actions` > **Release Preflight** com a mesma versao (build no CI
   sem publicar).
3. (Opcional) **Publish Windows Release** com `dry_run=true`.
4. **Publish Windows Release** em producao (`dry_run=false`):
   - Acesse `Actions` > `Publish Windows Release`.
   - Execute `Run workflow` em `main`.
   - Informe:
   - `version`: versao curta, exemplo `1.6.6`;
   - `build_number`: sufixo do `pubspec.yaml`, exemplo `1`;
   - `run_tests`: mantenha ativo para release estavel;
   - `signing_provider`: somente `manifest`;
   - `prerelease`: use apenas para versoes de validacao;
   - `dry_run`: gera e valida o instalador sem criar commit, tag ou release.
5. Apos a publicacao, confirme que o workflow **Update Appcast on Release**
   terminou com sucesso como chamada reutilizável do publish, sem PAT nem evento secundário.

Use `dry_run=true` para validar uma versao antes de publica-la. O workflow
continua atualizando a versao no workspace temporario do runner, rodando
preflight e gerando o instalador, mas encerra antes dos passos destrutivos.

O único modo oficial é `manifest`, com `APPCAST_SIGNING_PRIVATE_KEY` e
`AUTO_UPDATE_FEED_PUBLIC_KEY`. Não há certificado Authenticode. PFX/SignPath ficam
preservados como ferramentas históricas, desativadas nos workflows oficiais.
Configurações conflitantes são recusadas antes do build. Os testes obrigatórios
e os gates coordenados de produção continuam exigidos; este documento não
autoriza publicar o candidato sem homologação instalada e aceite explícitos.

O token padrão `github.token` publica a release; `update-appcast.yml` é chamado
como workflow reutilizável e não depende de `RELEASE_PUBLISH_TOKEN`.

O canal passa ao aplicativo, instalador e feed. Prerelease é `beta` e não pode
ser publicada em `stable`. Setup e manifesto são assets obrigatórios. Antes de
publicar, o workflow verifica assinatura Ed25519, bytes do setup e commit da
tag. Deploy/smoke usam o commit exato do feed. O rollout inicial é 5%; avanços
para 25% e 100% exigem pelo menos 48 horas de observação por etapa.

A base do serviço ainda está bloqueada: não publique esta mudança como
atualização automática concluída antes dos itens pendentes registrados em
[plano_auto_update_evolution.md](../implemente/plano_auto_update_evolution.md).

Secrets e variables do feed assinado (`AUTO_UPDATE_FEED_PUBLIC_KEY`,
`APPCAST_SIGNING_PRIVATE_KEY`, `vars.AUTO_UPDATE_REQUIRE_FEED_SIGNATURE`)
ficam em [auto_update_setup.md](auto_update_setup.md).

## Processo Local Manual

### 1. Atualizar versao

Edite `pubspec.yaml`:

```yaml
version: 1.2.7+2
```

### 2. Gerar build Windows e instalador

```bash
python installer/update_version.py
python tool/release/release_preflight.py --version 1.2.7 --allow-dirty --require-iscc --check-pages
python installer/build_installer.py
python tool/release/release_preflight.py --version 1.2.7 --allow-dirty --check-installer \
  --feed-public-key "$AUTO_UPDATE_FEED_PUBLIC_KEY"
```

O `installer/build_installer.py` usa o pacote `odbc_fast: ^5.0.1` do pub.dev,
com a versao exata e o hash do pacote registrados no `pubspec.lock`.
`tool/odbc/prepare_package_native.py` baixa a biblioteca nativa da release
oficial correspondente e exige o SHA-256 publicado antes de disponibiliza-la
ao hook por `ODBC_FAST_NATIVE_LIBRARY`. Nao compila o engine Rust nem altera
o cache do Pub. Antes de empacotar, exige que a DLL no bundle tenha esse mesmo
hash. A origem, versao e hashes ficam em `data/odbc_native_manifest.json`.

Local build stages and component packaging are maintained in the
[installer guide](../../installer/readme.md#fluxo-recomendado).
O build local usa manifest por padrão; `--manifest-only` é um alias compatível.
Os fluxos oficiais recusam provedores de certificado. Do not treat an unsigned
development build as a release artifact.

The second preflight (`--check-installer --feed-public-key`) validates local
packaging evidence in `installer/dist/PlugAgente-Setup-<version>.keys.json`.
The builder checks every expected key in `data/app.so` and the native updater
client before and after Inno compilation, then binds those payload hashes to the
installer SHA-256. Preflight rechecks the installer and original bundle hashes;
missing/stale evidence or a missing key fails closed. Keep the bundle and sidecar
with the build evidence. Searching plaintext in the compressed setup is invalid.
This local build record is not signed distribution evidence, installer extraction,
or release approval; feed/manifest signatures and acceptance gates remain required.

Quando `.env` define `AUTO_UPDATE_FEED_URL`, `AUTO_UPDATE_CHANNEL`,
`AUTO_UPDATE_REQUIRE_VALID_SIGNATURE`, `AUTO_UPDATE_FEED_PUBLIC_KEY` ou
`AUTO_UPDATE_REQUIRE_FEED_SIGNATURE`, o build injeta esses valores via
`--dart-define`. Sem override de feed, o app usa o feed oficial padrao
embutido.

Saida esperada:

```text
installer/dist/PlugAgente-Setup-{MAJOR.MINOR.PATCH}.exe
```

### 3. Revisar e commitar artefatos versionados

```bash
git add pubspec.yaml installer/setup.iss lib/core/constants/app_version.g.dart
git commit -m "chore: bump version to 1.2.7"
git push origin main
```

Mantenha alteracoes de runtime/runner Windows em commit separado do bump de
versao. O commit de release deve conter apenas os artefatos versionados acima.

### 4. Criar tag

```bash
git tag v1.2.7
git push origin v1.2.7
```

### 5. Publicar release no GitHub

1. Acesse `https://github.com/cesar-carlos/plug_agente/releases`.
2. Crie uma release para a tag `v1.2.7`.
3. Use titulo como `Version 1.2.7`.
4. Anexe `installer/dist/PlugAgente-Setup-1.2.7.exe`.
5. Publique como latest release quando for a versao estavel mais recente.

### 6. Validar automacao

Após publicar, confira a chamada reutilizável **Update Appcast on Release**,
incluindo deploy e smoke do commit publicado. Para publicação manual, anexe o
manifesto assinado correspondente; execute o workflow com a tag e canal corretos:

```bash
gh workflow run update-appcast.yml --ref main \
  -f release_tag=v1.2.7 \
  -f rollout_percentage=5 \
  -f channel=stable
```

Validacao manual da release publicada:

```bash
python tool/appcast/validate_release.py \
  --tag v1.2.7 \
  --appcast appcast.xml
```

Para validar o feed remoto publicado:

```bash
python tool/appcast/validate_release.py \
  --tag v1.2.7 \
  --feed-url https://cesar-carlos.github.io/plug_agente/appcast.xml
```

## Tooling do Appcast

Modulos Python, workflows e testes do appcast estao em **Fonte de Verdade do
Appcast** em [auto_update_setup.md](auto_update_setup.md). Antes de mexer no
workflow de update, atualize primeiro o tooling e rode os testes listados la.

## Fluxo Manual para Depuracao

Use the [local installer workflow](../../installer/readme.md#fluxo-recomendado)
to debug packaging. A raw Flutter build followed by ISCC omits required native
components and signing checks.

For Inno syntax only (without a Flutter payload):

```powershell
python tool/release/release_preflight.py --compile-iss
```

## Seguranca Operacional

- Apply the signing-provider requirements above. Certificate providers require
  Authenticode on project executables and the installer; `manifest` requires
  Ed25519 feed/manifest signatures without claiming an Authenticode publisher.
- Production releases and appcast updates require coordinated acceptance, with
  owner-authorized exceptions for stable `v1.9.0` / `1.9.0+1` on 2026-10-31,
  stable `v1.9.1` / `1.9.1+1` on 2026-11-04, stable `v1.9.2` / `1.9.2+1` and
  `v1.9.3` / `1.9.3+1` on 2026-11-17, stable `v1.9.4` / `1.9.4+2` on 2026-11-20,
  and stable `v1.9.5` / `1.9.5+1` on 2026-12-03. Each exception covers only that
  build and its stable appcast. The owner accepted the outstanding risks of an
  unevaluated real consumer/dataset, untested installed upgrade and rollback,
  and incomplete coordinated image and per-gate evidence. All 13 persona-v2
  gates remain open. Run the official signing, test, installer, manifest and
  feed checks and retain the initial 5% rollout.
- The 1.9.0 manual-test exception permits a GitHub prerelease only on the existing
  `homologation/1.9.0` tag at `bb592cdddd56efbf682778596811db886a1e381c`.
  Verify the homologation installer against its prerelease SHA-256 above, the checksum file
  and the packaging evidence. Stage only the installer and checksum in a draft,
  verify both uploaded assets, then publish with the prerelease flag and Latest
  disabled. This path does not invoke the Windows release or appcast workflows.
- The [installer guide](../../installer/readme.md) owns component signing details;
  the [auto-update guide](auto_update_setup.md) owns runtime feed validation.

- A retencao do `appcast.xml` e limitada pelo workflow (`MAX_APPCAST_ITEMS=10`)
  para evitar crescimento indefinido do feed.
- O feed oficial e publicado via GitHub Pages; a configuracao unica esta em
  [auto_update_setup.md](auto_update_setup.md).
- O CI executa `actionlint` nos workflows para detectar problemas de sintaxe,
  expressoes e scripts inline antes de usar o fluxo de release.
