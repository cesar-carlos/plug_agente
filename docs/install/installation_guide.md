# Guia de Instalação - Plug Agente

[Windows guides](readme.md) · [Requirements](requirements.md) · [ODBC configuration](../database/readme.md)

## Pré-requisitos

Confirm [Windows compatibility](requirements.md), access to administrative
credentials and the 64-bit driver for the target database. Setup needs HTTPS
access to download the Visual C++ x64 runtime if it is missing.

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

1. **Localize o arquivo** do instalador (ex.: `PlugAgente-Setup-1.8.6.exe`)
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

Se o Microsoft Visual C++ Redistributable x64 não estiver presente, o setup baixa e instala o runtime da Microsoft antes de copiar os arquivos. Sem internet essa etapa falha e a instalação é abortada.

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

O instalador requer administrador. Se o Visual C++ Redistributable x64 não
estiver instalado, o setup tenta baixá-lo e instalá-lo; sem internet a
instalação silenciosa falha.

Sem `/TASKS` ou `/MERGETASKS`, as tarefas **Criar um atalho na área de
trabalho** e **Iniciar com o Windows** ficam selecionadas. Para desmarcar,
use por exemplo `/MERGETASKS="!desktopicon,!startup"`.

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

Follow the [post-installation checks](requirements.md#verificação-pós-instalação).
Confirm the displayed version, test the configured [ODBC connection](../database/readme.md)
and check whether the agent connects to the intended hub.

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

O reparo `/REPAIR=optional` repete apenas a configuração e os diagnósticos,
sem copiar novamente o aplicativo. Em modo silencioso, a configuração do
atualizador exige `/AUTOUPDATE=1` nessa execução. O padrão e `/AUTOUPDATE=0`
não reinstalam nem registram novamente o atualizador, mesmo que ele já esteja
autorizado. Nesse reparo silencioso, a autorização existente é preservada.
Na interface, selecione somente os recursos que deseja reparar.

---

## Problemas Comuns

### "Você precisa de permissões de administrador"

1. Feche o instalador
2. Abra novamente o setup normalmente.
3. Forneça as credenciais administrativas quando o próprio instalador solicitar UAC.

### "Não foi possível baixar o Microsoft Visual C++ Redistributable x64"

1. Confirme a conexão com a internet e o acesso a `https://aka.ms/vs/17/release/vc_redist.x64.exe`
2. Ou instale o runtime manualmente e rode o setup de novo
3. Abra o setup normalmente e autorize o UAC solicitado pelo instalador.

### "Aplicativo não inicia após instalação"

1. Verifique se o Microsoft Visual C++ Redistributable x64 está instalado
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
