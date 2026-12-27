# Guia de Instalação - Plug Agente

[Windows guides](readme.md) · [Requirements](requirements.md) · [ODBC configuration](../database/readme.md)

## Pré-requisitos

Confirm [Windows compatibility](requirements.md), the 64-bit driver for the target
database and access to administrative credentials for a machine-wide install.
Setup includes the Visual C++ runtime.

If you lost the previous installation and the hub already knows the CPF/CNPJ,
follow [Recover the original agent ID](#recover-the-original-agent-id) after Setup.

## Before upgrading

Check the target build's [release notes](../../CHANGELOG.md). The following
precautions apply to builds with the [versioned Windows vault](../../third_party/flutter_secure_storage_windows/README.md).

1. Verify that the original Windows account can still read the existing vault.
   Stop all processes using the vault before replacing the application.
2. Preserve the vault, initialization marker and private permissions together.
   The machine-bound ciphertext alone is insufficient for recovery. A default
   [local export](../project_overview.md#local-persistence) omits secrets.
3. Update probation reads without migrating. Normal access after confirmation
   can migrate the vault. After migration, avoid downgrading or mixing writers
   from different vault generations. The retained legacy backup requires the
   original user context and lacks subsequent changes.

If Setup reports a running instance, follow the [cooperative shutdown procedure](#instalação-com-encerramento-cooperativo--2026-10-25)
before continuing.

## Passo 1: Download do Instalador

1. Baixe o arquivo `PlugAgente-Setup-{versão}.exe` da [página de releases](https://github.com/cesar-carlos/plug_agente/releases)
2. Salve o arquivo em um local de fácil acesso (ex.: `Downloads`)

---

## Passo 2: Executar o Instalador

1. **Localize o arquivo** do instalador (`PlugAgente-Setup-{versão}.exe`)
2. Abra o arquivo normalmente com duplo clique.
3. Permita a elevação solicitada pelo próprio instalador no UAC; use credenciais administrativas quando necessário.
4. Iniciar normalmente preserva o usuário original para autostart e relançamento, inclusive quando as credenciais administrativas pertencem a outra conta.

---

## Passo 3: Assistente de Instalação

A tela de boas-vindas fica desligada. O assistente começa pela pasta de instalação.

### 3.1 Localização de Instalação

- O instalador sugere: `C:\Program Files\Plug Agente`
- Para instalar em outro local, clique em **"Procurar"** e escolha a pasta
- Clique em **"Avançar"**

### 3.2 Tarefas adicionais

O instalador mostra opções para:

- **Atualizar automaticamente** (instalação global): autoriza o serviço Windows e reinícios breves do agente; pode ser desmarcada. Permissões adicionais exigem nova aprovação administrativa. A integração está em transição e a aplicação pelo serviço continua bloqueada até validação e homologação; consulte [auto_update_setup.md](auto_update_setup.md).
- **Criar um atalho na área de trabalho**
- **Iniciar com o Windows**: o aplicativo inicia no login do usuário que instalou, na bandeja quando ela estiver operacional. Detalhes em **Inicialização com o Windows** em [requirements.md](requirements.md).

Selecione as opções desejadas e clique em **"Avançar"**

### 3.3 Pronto para Instalar

- Revise as opções selecionadas
- Clique em **"Instalar"** para começar a instalação

### 3.4 Instalação Concluída

- Marque **"Executar Plug Agente"** se desejar iniciar o aplicativo agora
- Clique em **"Concluir"**

O instalador registra o protocolo `plugdb://` para abrir o agente a partir de links no Windows.

---

## Instalação com encerramento cooperativo — 2026-10-25

O instalador oficial não usa certificado Authenticode. Instalação global mantém
`PrivilegesRequired=admin`; o Windows solicita elevação, inclusive com outra conta
administradora. Cancelar o UAC impede a instalação. Instalação por usuário continua
sem permissão para registrar o serviço global. O relançamento conserva o usuário
original; não deve herdar a elevação do Setup.

Antes de substituir arquivos, Setup consulta as instâncias pelo caminho canônico
e identidade do processo. O canal local v1 solicita manutenção uma única vez,
aguarda operações e exige a saída real de todas as instâncias da instalação.
O aplicativo deixa de fechar para a bandeja nesse fluxo. Restart Manager não
fecha aplicações (`CloseApplications=no`); o helper mantém `/NOCLOSEAPPLICATIONS`.
Outra instalação não recebe solicitação de encerramento.

Se a versão antiga não possui o canal, feche-a manualmente. Após espera ou falha,
Repetir significa **verificar novamente**, sem reenviar a preparação. Cancelar
solicita cancelamento cooperativo; isso não confirma reversão de efeitos iniciados.
Falhas de fechamento de SQLite/ODBC e resultados incertos bloqueiam a cópia.
No modo silencioso, o Setup retorna falha pelo caminho de preparação do Inno
(código 7), com motivo no log e sem diálogo. A guarda `.installation-lock` impede
novos inícios enquanto o instalador controla a pasta e é removida pelo fechamento
do handle; um arquivo residual exige diagnóstico, não remoção automática.

A migração de política antiga é oferecida apenas no instalador manual elevado.
`/MIGRATEMANIFEST=1` expressa o mesmo consentimento explícito; não funciona em
modo silencioso. Hashes, instalação, chave Ed25519 e ausência de operação pendente
são conferidos antes da transição. Falha deixa `manifest-migration.json` para
recuperação; não apague esse registro nem repita a migração desconhecida.
Consulte [suporte do updater](auto_update_setup.md) e o
[estado da homologação](../implemente/plano_auto_update_evolution.md).

---

## Instalação Silenciosa

Para distribuição por TI, use os parâmetros padrão do Inno Setup:

```powershell
$setup = Read-Host 'Full path to the downloaded installer'
$process = Start-Process -FilePath $setup -ArgumentList '/VERYSILENT','/NORESTART','/LOG' -Wait -PassThru
$process.ExitCode
```

The default machine-wide install requires elevation. For a fresh install,
the desktop shortcut and startup tasks are selected by default. To omit
both, use `/MERGETASKS="!desktopicon,!startup"`. Silent Setup starts the
application only with `/LAUNCHAFTERUPDATE=1`, using the original user.

### Updater authorization

The [Setup script](../../installer/setup.iss) handles service enrollment
separately from the app's update preferences.

| Installation mode | How Setup decides |
| --- | --- |
| Interactive, machine-wide | Review **Atualizar automaticamente**. It starts unchecked on a fresh install. Clearing it with an existing updater requests revocation. |
| Silent, no protected authorization value | Pass `/AUTOUPDATE=1` to request enrollment. The default leaves the service unregistered. |
| Silent upgrade with a protected authorization value | Setup requires `Authorized=1`, the service executable and its policy. A command-line preference cannot override an existing refusal. |
| Silent optional repair | Only `/REPAIR=optional /AUTOUPDATE=1` requests updater repair. Omitting the second switch preserves existing authorization. |
| Per-user | Updates are manual. This mode cannot register the machine-wide service. |

Enrollment leaves [service application disabled](auto_update_setup.md#visao-geral).
For an upgrade, use the full installer after the [backup checks](#before-upgrading).

---

## Passo 4: Monitor de Portas (Opcional)

Se você utilizar o **Monitor de Portas** (PlugPortMon) para impressão:

1. Execute `install_monitor.bat` como administrador a partir da raiz do
   repositório, depois de compilar `native\PlugPortMon` (o script espera
   `native\PlugPortMon\build\Release\PlugPortMon.dll`). O instalador do
   Plug Agente não distribui esse script nem a DLL.
2. Crie a impressora no Windows apontando para a porta `PlugPortMon`
   (o script imprime o passo a passo ao final)

---

## Verify the installation

On Windows, `plug_install_check.exe --core` loads the bundled SQLite DLL
and opens and closes an in-memory database with `sqlite3_open_v2` and
`sqlite3_close_v2` before starting the app in check mode. These are the
entry points used by Dart. If the check reports `local_database_unavailable`,
verify the checker and DLL came from the same build. The probe does not
open the user's database.

Follow the [post-installation checks](requirements.md#verificação-pós-instalação).
Confirm the displayed version, test the configured [ODBC connection](../database/readme.md)
and follow the [hub connection checklist](../communication/readme.md#connect-the-desktop-agent).

## Compare and merge the agent profile

Use **Perfil do agente → Comparar com o servidor** to check an existing
installation before saving. The same option appears after a version
conflict. A normal save already stored the local edit before the conflict.
Comparing alone changes nothing.

1. Sign in to the configured hub. Check the two versions. For example,
   local version 8 is the last known revision and the server may be at 9.
   The local column includes unsaved edits. There is no per-field history.
2. Choose one side for **each difference**. Selecting **(vazio)** clears
   an optional value such as a phone number or note. Matching fields stay
   in the final profile. Select **Revisar escolhas** and check all values.
3. Use **Voltar** to adjust the choices, **Cancelar** to leave the form
   unchanged or **Confirmar** to apply. With only server values the agent
   checks the catalog again and saves locally without a PATCH. Keeping
   local differences requires a connection and updates the hub first.

If another edit wins, compare again. If confirmation or local storage fails
after sending a change, the hub may already have saved it. Keep the form
open to preserve the draft and check the current server values before
trying again. The [wire and persistence checks](../communication/socket_communication_standard.md#perfil-canal-socket-opcional)
keep reconciliation on the same server and agent ID. A duplicate CPF/CNPJ
is a separate [installation recovery](#recover-the-original-agent-id) decision.

## Recover the original agent ID

Use this procedure when replacing a lost installation for the **same company
and database**. It requires a [compatible agent and hub](../testing/e2e_hub.md#agent-installation-recovery).
The hub keeps the original `agentId` and its client links. Recovery replaces
the installation allowed to use that ID. **The previous installation loses
access** and requests for that company can now reach the selected database.

1. Configure, save and test the local database connection. Verify the HTTPS
   address of the hub and have the original agent owner's credentials ready.
   Stop the old installation and disable its automatic reconnection. If the
   new installation has not yet connected, you can start recovery directly
   in the WebSocket settings without registering a temporary ID.
2. If saving the profile shows **CPF/CNPJ já cadastrado**, the changes were
   saved locally. If you mistyped the number, cancel and correct it. For a
   replacement, choose **Recuperar agente existente**. You can also open this
   action directly in the WebSocket settings.
3. Enter the owner's account email and password, then select **Buscar agentes**.
   A CPF/CNPJ already entered locally filters the results. Compare the company,
   document and original ID with your records. Check the displayed local host
   and database before selecting **Confirmar recuperação**, even for one match.
4. Wait for reconnection. Verify the original ID, the profile and the
   [hub session](../communication/readme.md#connect-the-desktop-agent). Confirm
   that the same clients still have access on the hub. Review local client
   authorizations before allowing requests. Recovery cannot restore lost
   database settings, local history or client credentials from the hub.
   Reconcile operations with unknown results before resuming work.
   Never replay them as part of recovery.

### If recovery stops

| What you see | What to do |
| --- | --- |
| No matching agent or access denied | Check the owner account, hub and CPF/CNPJ. The original record must be active and have a document. |
| Recovery unavailable | Check the hub URL and ask the administrator to verify the [recovery routes and installation version](../communication/socket_communication_standard.md#agent-installation-recovery). |
| The agent is connected elsewhere | Cancel if you do not recognize it. After an abrupt stop, a PostgreSQL session reservation can last up to 60 seconds from its last renewal. Wait for release and search again. |
| The original profile could not be validated | Ask the administrator to check the original catalog entry, including the trade name, document type, mobile, email and full address. The agent checks the profile before and after the transfer. Check the [recovery event](../testing/e2e_hub.md#agent-installation-recovery) before assuming that access is unchanged. |
| The installation changed or the configuration is already in use | Refresh the list and check whether another local configuration already uses that ID on the same hub. |
| The transfer could not be verified | Keep the Windows account and vault intact. Resume with the same owner, hub and original ID so the agent can verify the saved credential. |
| Identity recovered but connection failed | Check connectivity and reconnect with the recovered ID. |

### If a provisional ID remains

A new installation may register a temporary ID before you recover the original.
After the original reconnects, the hub can remove the empty provisional record
created by this installation. The warning in the dialog describes a possible
cleanup. It does not confirm deletion.

The hub keeps records created without proof, records with dependencies and
any record whose origin or inactivity it cannot verify. On an updated hub,
the automatic profile check and a verified session refresh preserve eligibility
while the record stays empty. Saving a profile or receiving a client request
protects the record. Older sessions can lack the required proof. Updating
the hub does not remove those records retroactively.

Ask the administrator to check the [two audit events](../testing/e2e_hub.md#agent-installation-recovery)
and the [cleanup conditions](../communication/socket_communication_standard.md#provisional-registration-cleanup).
Avoid deleting records manually or repeating recovery to force cleanup.

---

## Desinstalação

### Método 1: Via Painel de Controle

1. Abra o **Painel de Controle**
2. Vá em **Programas e Recursos**
3. Encontre **"Plug Agente"**
4. Clique em **"Desinstalar"**
5. Siga as instruções na tela

### Método 2: Via Menu Iniciar

1. Abra o **Menu Iniciar**
2. Encontre **"Plug Agente"**
3. Clique com o botão direito
4. Selecione **"Desinstalar"**

### Monitor de Portas

Se instalou o PlugPortMon, remova/desative o monitor de portas antes de
desinstalar o aplicativo principal.

### O que é removido

For a machine-wide installation, if the updater client exists, Setup calls
`--remove-service` before uninstalling. A failed call stops the uninstall.
After successful initialization, Setup removes the updater registry key.
Keep any pending recovery evidence for support.

- Arquivos do aplicativo
- Atalhos e ícones
- Cache de updates em `C:\ProgramData\PlugAgente\updates`
- Marker de auto-start `C:\ProgramData\PlugAgente\autostart-requested`
- Entrada **Iniciar com o Windows**: HKCU Run, entradas legadas em HKLM
  (64/32 bits), o overlay `StartupApproved` e o valor Run de cada perfil com
  sessão aberta (perfis deslogados podem manter uma entrada órfã inofensiva)
- Registro do protocolo `plugdb://`

**NÃO remove**: Logs e demais configurações (permanecem em `C:\ProgramData\PlugAgente\`)

---

## Reparo opcional e atualização automática

Use `/REPAIR=optional` to repeat configuration and diagnostics for selected
features. It skips application file copying. See [updater authorization](#updater-authorization)
for silent repair behavior.

## Problemas Comuns

### "Você precisa de permissões de administrador"

1. Feche o instalador
2. Abra novamente o setup normalmente.
3. Forneça as credenciais administrativas quando o próprio instalador solicitar UAC.

### Application fails to start after installation

1. Check the [bundled runtime files](requirements.md#requisitos-mínimos)
   beside `plug_agente.exe`. If files are missing, review the installer log
   and antivirus quarantine, then restore the bundle with the full installer.
2. Verifique os logs em: `C:\ProgramData\PlugAgente\logs\`
3. Confira o diagnóstico do runtime e as permissões dos diretórios de dados; não altere a conta que executa o agente como solução permanente.

### "Driver ODBC ou ferramenta do banco não foi encontrada"

1. Confirme se o driver ODBC está instalado em **Fontes de Dados ODBC (64 bits)**
2. Revise a seção **PATH e Ferramentas CLI** em [requirements.md](requirements.md)
3. Reabra o terminal ou a sessão do Windows após alterar o PATH

---

## Suporte

Se encontrar problemas:

1. Consulte [requirements.md](requirements.md)
2. Verifique os logs em: `C:\ProgramData\PlugAgente\logs\`
3. Report the Windows and agent versions with sanitized error details. Remove credentials, connection strings and customer data before sharing diagnostics.
