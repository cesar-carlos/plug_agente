// Flutter 3.47 gen-l10n still emits the deprecated SDK localization delegates.
// Keep this suppression in generated files only until the SDK template migrates.
// ignore_for_file: deprecated_member_use

// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Portuguese (`pt`).
class AppLocalizationsPt extends AppLocalizations {
  AppLocalizationsPt([String locale = 'pt']) : super(locale);

  @override
  String get navDashboard => 'Dashboard';

  @override
  String get navPlayground => 'Playground';

  @override
  String get navSettings => 'Configurações';

  @override
  String get navAgentProfile => 'Perfil do agente';

  @override
  String get navDatabaseSettings => 'Banco de dados';

  @override
  String get navWebSocketSettings => 'Conexão WebSocket';

  @override
  String get navAgentActions => 'Ações do Sistema';

  @override
  String get agentActionsRefresh => 'Atualizar';

  @override
  String get agentActionsRunSelected => 'Executar selecionada';

  @override
  String get agentActionsMoreActions => 'Mais ações';

  @override
  String get agentActionsCopyActionId => 'Copiar identificador da ação';

  @override
  String get agentActionsActionIdCopied => 'Identificador copiado';

  @override
  String get agentActionsCopyTriggerId => 'Copiar identificador do gatilho';

  @override
  String get agentActionsTriggerIdCopied => 'Identificador do gatilho copiado';

  @override
  String get agentActionsActionIdLabel => 'Identificador da ação';

  @override
  String get agentActionsTriggerIdLabel => 'Identificador do gatilho';

  @override
  String get agentActionsCopy => 'Copiar';

  @override
  String get agentActionsTestSelected => 'Testar ação';

  @override
  String get agentActionsTestSelectedTooltip =>
      'Confere caminho e interpretador, sem executar a tarefa. A execução fica disponível depois de ativar.';

  @override
  String get agentActionsActivateSelected => 'Ativar';

  @override
  String get agentActionsCancelExecution => 'Cancelar execução';

  @override
  String get agentActionsDeleteSelected => 'Excluir ação';

  @override
  String get agentActionsDeleteConfirmTitle => 'Excluir ação';

  @override
  String agentActionsDeleteConfirmMessage(Object actionName) {
    return 'Excluir \"$actionName\"? O histórico de execução será preservado, mas esta ação não poderá mais executar.';
  }

  @override
  String get agentActionsDeleteConfirm => 'Excluir';

  @override
  String get agentActionsDeleteCancel => 'Cancelar';

  @override
  String get agentActionsEditorDiscardConfirmTitle => 'Descartar alterações não salvas?';

  @override
  String get agentActionsEditorDiscardConfirmMessage =>
      'Existem alterações não salvas nesta ação. Fechar agora vai descartá-las.';

  @override
  String get agentActionsEditorDiscardConfirm => 'Descartar';

  @override
  String get agentActionsEditorKeepEditing => 'Continuar editando';

  @override
  String get agentActionsExportBundle => 'Exportar ações…';

  @override
  String get agentActionsImportBundle => 'Importar ações…';

  @override
  String get agentActionsExportBundleDefaultFileName => 'plug_agente_acoes.json';

  @override
  String get agentActionsExportBundleSuccessTitle => 'Ações exportadas';

  @override
  String get agentActionsExportBundleSuccessMessage =>
      'O pacote sanitizado foi salvo. Valores de segredo não foram incluídos; configure os placeholders na máquina de destino.';

  @override
  String get agentActionsImportBundleSuccessTitle => 'Ações importadas';

  @override
  String agentActionsImportBundleSuccessMessage(int definitionCount, int triggerCount) {
    String _temp0 = intl.Intl.pluralLogic(
      definitionCount,
      locale: localeName,
      other: '$definitionCount ações',
      one: '1 ação',
    );
    String _temp1 = intl.Intl.pluralLogic(
      triggerCount,
      locale: localeName,
      other: '$triggerCount gatilhos',
      one: '1 gatilho',
    );
    return 'Importadas $_temp0 e $_temp1. Valide as definições antes de executar.';
  }

  @override
  String agentActionsImportBundleSecretsMessage(Object secretNames) {
    return 'Configure estes placeholders de segredo nesta máquina: $secretNames.';
  }

  @override
  String get agentActionsConfirmImportBundleTitle => 'Importar ações';

  @override
  String get agentActionsConfirmImportBundleMessage =>
      'Importar ações de um pacote JSON? Ações existentes com o mesmo id serão atualizadas. Gatilhos entram pausados e execução remota exige nova aprovação.';

  @override
  String get agentActionsConfirmImportBundleConfirm => 'Importar';

  @override
  String get agentActionsConfirmImportBundleCancel => 'Cancelar';

  @override
  String get agentActionsBundleTransferFailedTitle => 'Falha na transferência do pacote de ações';

  @override
  String get agentActionsBundlePickerError => 'Não foi possível abrir o seletor de arquivos.';

  @override
  String get agentActionsGridColumnRisksTriggers => 'Riscos/Gatilhos';

  @override
  String get agentActionsBundleExportWriteFailed =>
      'Não foi possível gravar o arquivo de exportação. Verifique o caminho e as permissões.';

  @override
  String get agentActionsBundleImportReadFailed =>
      'Não foi possível ler o arquivo de importação. Verifique o caminho e as permissões.';

  @override
  String get agentActionsTestSuccessTitle => 'Teste da ação concluído';

  @override
  String get agentActionsTestCanRunMessage => 'A configuração da ação é válida e a ação pode executar.';

  @override
  String get agentActionsTestValidButInactiveMessage => 'A configuração da ação é válida, mas a ação não está ativa.';

  @override
  String get agentActionsTestPreviewTitle => 'Preview redigido do teste';

  @override
  String get agentActionsTestPreviewCommandLabel => 'Comando preparado';

  @override
  String get agentActionsTestPreviewUnavailableTitle => 'Preview indisponível';

  @override
  String get agentActionsTestPreviewDiagnosticEngine => 'Engine';

  @override
  String get agentActionsTestPreviewDiagnosticConnectionLabel => 'Conexão';

  @override
  String get agentActionsTestPreviewDiagnosticCatalogCount => 'Conexões no catálogo';

  @override
  String get agentActionsTestPreviewDiagnosticDefaultConfig => 'Usou config padrão';

  @override
  String get agentActionsTestPreviewDiagnosticYes => 'Sim';

  @override
  String get agentActionsTestPreviewDiagnosticNo => 'Não';

  @override
  String get agentActionsFormCreateTitle => 'Nova ação de linha de comando';

  @override
  String get agentActionsFormEditTitle => 'Ação de linha de comando';

  @override
  String get agentActionsFormCreateDeveloperTitle => 'Nova ação developer';

  @override
  String get agentActionsFormEditDeveloperTitle => 'Ação developer';

  @override
  String get agentActionsFormCreateExecutableTitle => 'Nova ação executável';

  @override
  String get agentActionsFormEditExecutableTitle => 'Ação executável';

  @override
  String get agentActionsFormExecutablePath => 'Caminho do executável';

  @override
  String get agentActionsFormArguments => 'Argumentos';

  @override
  String get agentActionsFormArgumentsHint => 'Informe um argumento por linha.';

  @override
  String get agentActionsFormBrowseExecutablePath => 'Procurar executável';

  @override
  String get agentActionsFormCreateScriptTitle => 'Nova ação de script';

  @override
  String get agentActionsFormEditScriptTitle => 'Ação de script';

  @override
  String get agentActionsFormScriptPath => 'Caminho do script';

  @override
  String get agentActionsFormInterpreterPath => 'Caminho do interpretador (opcional)';

  @override
  String get agentActionsFormInterpreterPathHint =>
      'Deixe vazio para usar o interpretador padrão da extensão do script.';

  @override
  String get agentActionsFormBrowseScriptPath => 'Procurar script';

  @override
  String get agentActionsFormBrowseInterpreterPath => 'Procurar interpretador';

  @override
  String get agentActionsFormCreatePowerShellTitle => 'Nova ação PowerShell';

  @override
  String get agentActionsFormEditPowerShellTitle => 'Ação PowerShell';

  @override
  String get agentActionsFormPowerShellMode => 'Modo PowerShell';

  @override
  String get agentActionsFormPowerShellModeCommand => 'Comando';

  @override
  String get agentActionsFormPowerShellModeScript => 'Script .ps1';

  @override
  String get agentActionsFormPowerShellExecutable => 'Executável PowerShell';

  @override
  String get agentActionsFormPowerShellExecutableWindows => 'Windows PowerShell';

  @override
  String get agentActionsFormPowerShellExecutablePwsh => 'PowerShell 7';

  @override
  String get agentActionsFormPowerShellCommand => 'Comando PowerShell';

  @override
  String get agentActionsFormPowerShellScriptPath => 'Caminho do script PowerShell';

  @override
  String get agentActionsFormBrowsePowerShellScriptPath => 'Procurar script PowerShell';

  @override
  String get agentActionsFormPowerShellScriptPathInvalid => 'Use um arquivo .ps1 no modo de script PowerShell.';

  @override
  String get agentActionsFormPowerShellModeUnavailable =>
      'O modo PowerShell selecionado está indisponível no runtime atual.';

  @override
  String get agentActionsFormCreateJarTitle => 'Nova ação JAR';

  @override
  String get agentActionsFormEditJarTitle => 'Ação JAR';

  @override
  String get agentActionsFormJarPath => 'Caminho do arquivo .jar';

  @override
  String get agentActionsFormJavaExecutablePath => 'Caminho do java.exe (opcional)';

  @override
  String get agentActionsFormJavaExecutablePathHint => 'Deixe vazio para usar o java.exe do PATH.';

  @override
  String get agentActionsFormBrowseJarPath => 'Procurar arquivo .jar';

  @override
  String get agentActionsFormBrowseJavaExecutablePath => 'Procurar java.exe';

  @override
  String get agentActionsFormCreateEmailTitle => 'Nova ação de e-mail';

  @override
  String get agentActionsFormEditEmailTitle => 'Ação de e-mail';

  @override
  String get agentActionsFormSmtpProfileId => 'Nome do segredo do perfil SMTP';

  @override
  String get agentActionsFormSmtpProfileIdHint => 'Nome do segredo que armazena o JSON do perfil SMTP.';

  @override
  String get agentActionsFormEmailFrom => 'Remetente';

  @override
  String get agentActionsFormEmailTo => 'Destinatários (Para)';

  @override
  String get agentActionsFormEmailToHint => 'Um endereço de e-mail por linha.';

  @override
  String get agentActionsFormEmailCc => 'Cópia (Cc) opcional';

  @override
  String get agentActionsFormEmailCcHint => 'Um endereço de e-mail por linha.';

  @override
  String get agentActionsFormEmailBcc => 'Cópia oculta (Cco) opcional';

  @override
  String get agentActionsFormEmailBccHint => 'Um endereço de e-mail por linha.';

  @override
  String get agentActionsFormEmailSubject => 'Modelo do assunto';

  @override
  String get agentActionsFormEmailSubjectHint =>
      'Use tokens de contexto resolvidos pelo arquivo JSON de contexto opcional.';

  @override
  String get agentActionsFormEmailBody => 'Modelo do corpo';

  @override
  String get agentActionsFormEmailBodyHint =>
      'Corpo em texto simples. Use tokens de contexto resolvidos pelo arquivo JSON de contexto opcional.';

  @override
  String get agentActionsFormEmailAttachments => 'Caminhos dos anexos (opcional)';

  @override
  String get agentActionsFormEmailAttachmentsHint =>
      'Um caminho de arquivo por linha. Os tipos permitidos são validados pela política da ação.';

  @override
  String get agentActionsFormCreateComObjectTitle => 'Nova ação de objeto COM';

  @override
  String get agentActionsFormEditComObjectTitle => 'Ação de objeto COM';

  @override
  String get agentActionsFormComProgId => 'ProgID COM';

  @override
  String get agentActionsFormComMemberName => 'Membro COM';

  @override
  String get agentActionsFormComArguments => 'Argumentos (objeto JSON)';

  @override
  String get agentActionsFormComArgumentsHint => 'Use um objeto JSON simples com valores texto, número ou booleano.';

  @override
  String get agentActionsFormInvalidComArguments => 'Os argumentos precisam ser um objeto JSON válido.';

  @override
  String get agentActionsFormNew => 'Nova';

  @override
  String get agentActionsFormSave => 'Salvar ação';

  @override
  String get agentActionsFormName => 'Nome';

  @override
  String get agentActionsFormDescription => 'Descrição';

  @override
  String get agentActionsFormType => 'Tipo';

  @override
  String get agentActionsFormCommand => 'Comando';

  @override
  String get agentActionsFormWorkingDirectory => 'Diretório de trabalho';

  @override
  String get agentActionsFormExecutorPath => 'Caminho do Executor.exe';

  @override
  String get agentActionsFormProjectPath => 'Caminho do arquivo .7Proj';

  @override
  String get agentActionsFormData7ConfigPath => 'Caminho do Data7.Config';

  @override
  String get agentActionsFormBrowseExecutorPath => 'Localizar Executor.exe';

  @override
  String get agentActionsFormBrowseProjectPath => 'Localizar arquivo .7Proj';

  @override
  String get agentActionsFormBrowseData7ConfigPath => 'Localizar Data7.Config';

  @override
  String get agentActionsFormBrowseFileError => 'Não foi possível abrir o seletor de arquivo desta ação.';

  @override
  String get agentActionsFormUseDefaultExecutorPath => 'Usar Executor padrão';

  @override
  String get agentActionsFormUseDefaultConfigBinPath => 'Usar config padrão (bin)';

  @override
  String get agentActionsFormUseDefaultConfigRootPath => 'Usar config padrão (raiz)';

  @override
  String get agentActionsFormExecutorPathHintExpectedFileName => 'O caminho deve terminar em Executor.exe.';

  @override
  String get agentActionsFormExecutorPathHintDefault => 'Executor no caminho padrão do Data7.';

  @override
  String get agentActionsFormExecutorPathHintMissing => 'Executor.exe não encontrado neste caminho.';

  @override
  String get agentActionsFormExecutorPathHintDirectory => 'Este caminho é uma pasta, não um Executor.exe.';

  @override
  String get agentActionsFormProjectPathHintExpectedExtension => 'O projeto deve apontar para um arquivo .7Proj.';

  @override
  String get agentActionsFormProjectPathHintMissing => 'Arquivo .7Proj não encontrado neste caminho.';

  @override
  String get agentActionsFormProjectPathHintDirectory => 'Este caminho é uma pasta, não um arquivo .7Proj.';

  @override
  String get agentActionsFormData7ConfigPathHintExpectedFileName => 'O caminho deve terminar em Data7.Config.';

  @override
  String get agentActionsFormData7ConfigPathHintDefaultBin => 'Data7.Config no padrão C:\\Data7\\bin.';

  @override
  String get agentActionsFormData7ConfigPathHintDefaultRoot => 'Data7.Config no padrão C:\\Data7.';

  @override
  String get agentActionsFormData7ConfigPathHintMissing => 'Data7.Config não encontrado neste caminho.';

  @override
  String get agentActionsFormData7ConfigPathHintDirectory => 'Este caminho é uma pasta, não um Data7.Config.';

  @override
  String get agentActionsFormPathHintInspectionFailed =>
      'Não foi possível inspecionar o caminho. Verifique permissão, link ou disco.';

  @override
  String get agentActionsFormReloadConnections => 'Recarregar conexões';

  @override
  String get agentActionsFormDefaultConfigResolved => 'Usando o Data7.Config do local padrão.';

  @override
  String agentActionsFormResolvedConfigPath(Object path) {
    return 'Config resolvido: $path';
  }

  @override
  String agentActionsFormLoadedConfigPath(Object path) {
    return 'Conexões carregadas de: $path';
  }

  @override
  String get agentActionsFormConnectionId => 'ID da conexão';

  @override
  String get agentActionsFormConnectionSelector => 'Conexão carregada';

  @override
  String get agentActionsFormConnectionSelectorPlaceholder => 'Selecione uma conexão carregada';

  @override
  String get agentActionsFormConnectionSearch => 'Filtrar conexões carregadas';

  @override
  String get agentActionsFormConnectionFilterEmpty => 'Nenhuma conexão carregada corresponde a este filtro.';

  @override
  String get agentActionsFormConnectionLabel => 'Rótulo seguro da conexão';

  @override
  String get agentActionsFormConnectionMissingTitle => 'Conexão salva não encontrada';

  @override
  String get agentActionsFormConnectionMissingMessage =>
      'A conexão salva não existe mais no Data7.Config carregado. Recarregue as conexões, selecione outra conexão válida e salve a ação novamente.';

  @override
  String get agentActionsFormConnectionUnknownTitle => 'ID de conexão fora do catálogo carregado';

  @override
  String get agentActionsFormConnectionUnknownMessage =>
      'O ID informado não pertence ao catálogo carregado agora. Selecione uma conexão válida na lista ou recarregue as conexões antes de salvar.';

  @override
  String get agentActionsFormConnectionChangedTitle => 'Conexão alterada desde a última validação';

  @override
  String get agentActionsFormConnectionChangedMessage =>
      'A conexão carregada mudou desde o snapshot salvo. Revise a configuração e salve a ação novamente antes de executar.';

  @override
  String get agentActionsFormUnsupportedType =>
      'O editor visual deste tipo de ação ainda não está disponível nesta tela.';

  @override
  String get agentActionsFormState => 'Estado';

  @override
  String get agentActionsHelpTypeTitle => 'Tipo da ação';

  @override
  String get agentActionsHelpTypeMessage =>
      'Escolhe como executar a tarefa: comando, programa, script, JAR, e-mail, objeto COM ou projeto Developer. O tipo não pode ser alterado depois de salvar; crie outra ação para mudar o tipo.';

  @override
  String get agentActionsHelpStateTitle => 'Estado da ação';

  @override
  String get agentActionsHelpStateMessage =>
      'Controla se a ação pode executar. Ações que precisam validar aparecem na lista, mas não devem ser executadas automaticamente até serem revisadas.';

  @override
  String get agentActionsHelpCommandTitle => 'Comando';

  @override
  String agentActionsHelpCommandMessage(Object context_path) {
    return 'Modo avançado e local. Prefira Executável com argumentos estruturados. Para anexar um arquivo de contexto, use exatamente $context_path; segredos não são permitidos no comando.';
  }

  @override
  String agentActionsCommandLineLegacyWarning(Object context_path) {
    return 'Linha de comando é um modo avançado e somente local. Prefira Executável com argumentos estruturados; use $context_path exatamente uma vez quando houver arquivo de contexto.';
  }

  @override
  String get agentActionsHelpPowerShellModeTitle => 'Modo PowerShell';

  @override
  String get agentActionsHelpPowerShellModeMessage =>
      'Comando salva um wrapper de PowerShell como linha de comando. Script .ps1 salva como ação de script, reaproveitando o runner de scripts.';

  @override
  String get agentActionsHelpPowerShellExecutableTitle => 'Executável PowerShell';

  @override
  String get agentActionsHelpPowerShellExecutableMessage =>
      'Escolha powershell.exe para Windows PowerShell ou pwsh.exe para PowerShell 7. O executável precisa estar disponível no PATH ou no ambiente do processo.';

  @override
  String get agentActionsHelpPowerShellCommandTitle => 'Comando PowerShell';

  @override
  String get agentActionsHelpPowerShellCommandMessage =>
      'Conteúdo passado ao PowerShell via -Command. O editor monta o wrapper persistido e preserva placeholders de segredo para o scanner atual.';

  @override
  String get agentActionsHelpPowerShellScriptTitle => 'Script PowerShell';

  @override
  String get agentActionsHelpPowerShellScriptMessage =>
      'Caminho para um arquivo .ps1 local. No modo PowerShell 7, o interpretador pwsh.exe é preenchido automaticamente na configuração de script.';

  @override
  String get agentActionsHelpPathTitle => 'Caminho principal';

  @override
  String get agentActionsHelpPathMessage =>
      'Caminho local principal usado pelo runner, como executável, script ou arquivo de entrada. Prefira caminho absoluto; alterações futuras podem bloquear a execução conforme a política de mudança de path.';

  @override
  String get agentActionsHelpArgumentsTitle => 'Argumentos';

  @override
  String get agentActionsHelpArgumentsMessage =>
      'Informe um argumento por linha. Cada linha vira um item da lista de argumentos, então não misture várias opções na mesma linha a menos que o programa espere esse formato.';

  @override
  String get agentActionsHelpWorkingDirectoryTitle => 'Diretório de trabalho';

  @override
  String get agentActionsHelpWorkingDirectoryMessage =>
      'Pasta inicial do processo. Deixe vazio para usar a pasta padrão do executor ou informe um caminho absoluto autorizado.';

  @override
  String get agentActionsHelpInterpreterTitle => 'Interpretador';

  @override
  String get agentActionsHelpInterpreterMessage =>
      'Executável usado para abrir scripts. Quando vazio, o runner escolhe o interpretador padrão da extensão; preencha para forçar uma versão específica, como pwsh.exe ou python.exe.';

  @override
  String get agentActionsHelpJarTitle => 'Arquivo JAR';

  @override
  String get agentActionsHelpJarMessage =>
      'Arquivo .jar que será executado pelo Java. O caminho é salvo na definição e participa da política de mudança de path.';

  @override
  String get agentActionsHelpEmailTitle => 'Campo de e-mail';

  @override
  String get agentActionsHelpEmailMessage =>
      'Configuração usada pelo runner de e-mail. Campos de destinatários e anexos aceitam um item por linha; o perfil SMTP precisa existir na configuração local.';

  @override
  String get agentActionsHelpComTitle => 'Objeto COM';

  @override
  String get agentActionsHelpComMessage =>
      'Identifica o ProgID do objeto COM, o método ou propriedade chamada e os argumentos enviados. Use apenas automações COM instaladas e testadas no Windows local.';

  @override
  String get agentActionsHelpDeveloperTitle => 'Developer Data7';

  @override
  String get agentActionsHelpDeveloperMessage =>
      'Configura o Executor.exe, projeto .7Proj, Data7.Config e conexão que serão usados para executar a ação Developer.';

  @override
  String get agentActionsHelpMaxAttemptsTitle => 'Máximo de tentativas';

  @override
  String get agentActionsHelpMaxAttemptsMessage =>
      'Quantidade máxima de tentativas para execuções locais e gatilhos. Execuções remotas continuam em uma tentativa, salvo se retry remoto estiver habilitado.';

  @override
  String get agentActionsHelpTimeoutTitle => 'Tempo máximo';

  @override
  String get agentActionsHelpTimeoutMessage =>
      'Tempo máximo na unidade selecionada. Novas ações Executável, Developer/Data7, Script e PowerShell começam sem limite de duração: com o encerramento desmarcado, o processo continua e seu resultado depende da saída ou do cancelamento. O valor de 30 minutos ainda limita a preparação e a inicialização. Nos demais tipos, a duração padrão é 30 minutos. Este agente aceita valores até 24 horas, salvo teto menor configurado. Para e-mail e COM, o limite encerra a espera, sem garantir a interrupção da operação.';

  @override
  String get agentActionsHelpKillOnTimeoutTitle => 'Encerrar no timeout';

  @override
  String get agentActionsHelpKillOnTimeoutMessage =>
      'Encerra o processo e sua árvore no Windows quando o tempo máximo ou horário de parada é atingido. Em Executável, Developer/Data7, Script e PowerShell, desmarcar permite executar sem limite de duração e sem falha apenas por exceder esse tempo. O cancelamento manual e a política ao fechar o agente continuam valendo.';

  @override
  String get agentActionsHelpRemoteRetryTitle => 'Novas tentativas pelo Hub';

  @override
  String get agentActionsHelpRemoteRetryMessage =>
      'Permite aplicar o máximo de tentativas também às execuções iniciadas pelo Hub. Habilite apenas quando repetir a operação for seguro.';

  @override
  String get agentActionsHelpRunElevatedTitle => 'Execução elevada';

  @override
  String get agentActionsHelpRunElevatedMessage =>
      'Executa por helper elevado quando disponível. Requer instalação e configuração local do helper e da tarefa agendada.';

  @override
  String get agentActionsHelpContextInjectionTitle => 'Injeção de contexto';

  @override
  String get agentActionsHelpContextInjectionMessage =>
      'Escolhe como a tarefa recebe os parâmetros da execução: argumento, arquivo, variáveis de ambiente ou entrada padrão (stdin).';

  @override
  String get agentActionsHelpPathChangePolicyTitle => 'Mudança de path';

  @override
  String get agentActionsHelpPathChangePolicyMessage =>
      'Controla o que acontece quando caminhos ou snapshots de conteúdo mudam depois da validação: falhar, avisar ou permitir.';

  @override
  String get agentActionsHelpRuntimeSchemaTitle => 'Formato dos parâmetros';

  @override
  String get agentActionsHelpRuntimeSchemaMessage =>
      'Objeto JSON Schema usado para validar runtimeParameters antes da execução. Use quando o Hub ou gatilhos enviarem parâmetros; deixe vazio para aceitar qualquer objeto.';

  @override
  String get agentActionsHelpAllowedProfilesTitle => 'Perfis permitidos';

  @override
  String get agentActionsHelpAllowedProfilesMessage =>
      'Limita a ação aos perfis operacionais informados. Campo vazio permite qualquer perfil do agente.';

  @override
  String get agentActionsHelpAllowedEnvironmentVariablesTitle => 'Nomes de variáveis permitidos';

  @override
  String get agentActionsHelpAllowedEnvironmentVariablesMessage =>
      'Lista os nomes de variáveis que podem ser injetadas no processo. Use para impedir nomes inesperados vindos de parâmetros runtime ou edições futuras.';

  @override
  String get agentActionsHelpEnvironmentVariablesTitle => 'Variáveis de ambiente';

  @override
  String get agentActionsHelpEnvironmentVariablesMessage =>
      'Variáveis adicionadas ao processo filho no formato NAME=valor, uma por linha. Placeholders de segredo continuam resolvidos no runtime.';

  @override
  String get agentActionsHelpQueueTitle => 'Concorrência e fila';

  @override
  String get agentActionsHelpQueueMessage =>
      'Define quantas execuções desta ação podem rodar ao mesmo tempo, quantas aguardam fila e se novas solicitações devem falhar, esperar ou substituir fila cheia.';

  @override
  String get agentActionsHelpPathAllowlistTitle => 'Allowlist de diretórios';

  @override
  String get agentActionsHelpPathAllowlistMessage =>
      'Restringe diretórios de trabalho e arquivos de contexto permitidos. Use caminhos absolutos, um por linha; campo vazio não adiciona allowlist local extra. No perfil de produção, ações de linha de comando, executável e script exigem allowlist de diretório de trabalho (motivo de falha: production_path_allowlist_required).';

  @override
  String get agentActionsHelpProcessWindowTitle => 'Janela do processo';

  @override
  String get agentActionsHelpProcessWindowMessage =>
      'Controla a janela do processo iniciado localmente: normal, oculta ou minimizada, conforme suporte do Windows.';

  @override
  String get agentActionsHelpCaptureTitle => 'Captura de saída';

  @override
  String get agentActionsHelpCaptureMessage =>
      'Define se stdout e stderr são armazenados no histórico. A redação tenta mascarar segredos antes de persistir, mas saída sensível ainda deve ser evitada.';

  @override
  String get agentActionsHelpEncodingTitle => 'Encoding de saída';

  @override
  String get agentActionsHelpEncodingMessage =>
      'Define como stdout e stderr capturados serão decodificados, usando UTF-8 ou o console do sistema Windows.';

  @override
  String get agentActionsHelpAcceptedExitCodesTitle => 'Códigos de saída';

  @override
  String get agentActionsHelpAcceptedExitCodesMessage =>
      'Lista de códigos que contam como sucesso. O padrão é 0; outros valores devem ser separados por vírgula.';

  @override
  String get agentActionsHelpOnAppExitTitle => 'Ao fechar o agente';

  @override
  String get agentActionsHelpOnAppExitMessage =>
      'Define se processos ativos serão encerrados, mantidos em execução ou aguardados pelo tempo configurado antes do encerramento. E-mail e COM não possuem processo cancelável.';

  @override
  String get agentActionsHelpRemoteExecutionTitle => 'Execução remota';

  @override
  String get agentActionsHelpRemoteExecutionMessage =>
      'Permite que o Hub execute esta ação salva via Socket.IO JSON-RPC. Exige aprovação local e deve ficar ativo somente em ações revisadas.';

  @override
  String get agentActionsHelpRemoteAdHocTitle => 'Ad-hoc remoto';

  @override
  String get agentActionsHelpRemoteAdHocMessage =>
      'Esta ação salva passa a exigir também a opção de ad-hoc remoto nas Preferências. Para testar entrada e saída de uma ação aprovada, deixe esta política desativada.';

  @override
  String get agentActionsHelpNotificationsTitle => 'Notificações';

  @override
  String get agentActionsHelpNotificationsMessage =>
      'Controla notificações desktop exibidas quando execuções locais terminam com sucesso, falha ou timeout.';

  @override
  String get agentActionsFormNotificationsTitle => 'Notificações desktop';

  @override
  String get agentActionsFormNotificationsDescription =>
      'Exibe uma notificação do Windows quando uma execução local atinge um estado terminal.';

  @override
  String get agentActionsFormNotifyOnSuccess => 'Notificar em sucesso';

  @override
  String get agentActionsFormNotifyOnFailure => 'Notificar em falha';

  @override
  String get agentActionsFormNotifyOnTimeout => 'Notificar em timeout';

  @override
  String get agentActionNotificationSuccessBody => 'Execucao concluida com sucesso.';

  @override
  String get agentActionNotificationTimeoutBody => 'Execucao excedeu o tempo maximo configurado.';

  @override
  String get agentActionNotificationFailureFallbackBody => 'Execucao terminou com falha.';

  @override
  String get agentActionsFormExecutionPoliciesTitle => 'Políticas de execução';

  @override
  String get agentActionsFormExecutionPoliciesDescription =>
      'Defina por quanto tempo a ação pode executar, quantas tentativas são permitidas e quando encerrar o processo.';

  @override
  String get agentActionsFormPathChangePolicy => 'Política de mudança de path';

  @override
  String get agentActionsFormPathChangePolicyFail => 'Falhar se path ou conteúdo mudou';

  @override
  String get agentActionsFormPathChangePolicyWarn => 'Avisar se path ou conteúdo mudou';

  @override
  String get agentActionsFormPathChangePolicyAllow => 'Permitir mudanças de path e conteúdo';

  @override
  String get agentActionsFormContextInjectionMode => 'Como enviar os parâmetros da execução';

  @override
  String get agentActionsFormContextInjectionArgument => 'Argumento (padrão)';

  @override
  String get agentActionsFormContextInjectionFile => 'Arquivo de contexto (obrigatório na execução)';

  @override
  String get agentActionsFormContextInjectionEnvironment => 'Variáveis de ambiente';

  @override
  String get agentActionsFormContextInjectionStdin => 'Entrada padrão (stdin)';

  @override
  String get agentActionsFormRuntimeParameterSchema => 'Formato dos parâmetros (JSON Schema)';

  @override
  String get agentActionsFormRuntimeParameterSchemaHint =>
      'Objeto JSON Schema validado contra runtimeParameters em cada execução. Deixe vazio para ignorar.';

  @override
  String get agentActionsTestPreviewPathSnapshotWarnings => 'Avisos de snapshot de path';

  @override
  String get agentActionsFormMaxRuntimeMinutes => 'Tempo máximo (minutos)';

  @override
  String get agentActionsFormKillOnTimeout => 'Encerrar processo ao atingir o limite';

  @override
  String get agentActionsFormMaxAttempts => 'Máximo de tentativas';

  @override
  String get agentActionsFormAllowRemoteRetry => 'Permitir novas tentativas em execuções do Hub';

  @override
  String get agentActionsFormRuntimePoliciesTitle => 'Restrições de runtime';

  @override
  String get agentActionsFormRuntimePoliciesDescription =>
      'Perfil operacional, ambiente do processo filho, códigos de saída aceitos e comportamento ao fechar o Plug Agente. Perfis permitidos vazios significa qualquer perfil.';

  @override
  String get agentActionsFormAllowedProfiles => 'Perfis operacionais permitidos';

  @override
  String get agentActionsFormAllowedProfilesHint =>
      'Separados por vírgula (ex.: prod, homolog). Deixe vazio para qualquer perfil.';

  @override
  String get agentActionsFormAllowedEnvironmentVariableNames => 'Nomes de variáveis de ambiente permitidos';

  @override
  String get agentActionsFormAllowedEnvironmentVariableNamesHint =>
      'Separados por vírgula (ex.: PLUG_API_URL, PLUG_TOKEN). Deixe vazio para permitir qualquer nome usado abaixo ou em runtime.';

  @override
  String get agentActionsFormEnvironmentVariables => 'Variáveis de ambiente do processo';

  @override
  String get agentActionsFormEnvironmentVariablesHint =>
      'Uma linha NAME=valor. Referencie segredos da ação com o placeholder documentado na seção de segredos. Aplicadas ao iniciar o processo; o modo de injeção por ambiente adiciona parâmetros runtime da execução.';

  @override
  String get agentActionsFormEnvironmentVariablesInvalid =>
      'Variáveis de ambiente devem usar uma linha NAME=valor por entrada, com nome válido.';

  @override
  String agentActionsFormCurrentOperationalProfile(String profile) {
    return 'Perfil atual do agente: $profile';
  }

  @override
  String get agentActionsFormCurrentOperationalProfileUnset =>
      'Perfil atual do agente não definido (AGENT_OPERATIONAL_PROFILE).';

  @override
  String get agentActionsFormAcceptedExitCodes => 'Códigos de saída aceitos';

  @override
  String get agentActionsFormAcceptedExitCodesHint => 'Inteiros separados por vírgula (padrão 0).';

  @override
  String get agentActionsFormInvalidExitCodes =>
      'Informe inteiros separados por vírgula para os códigos de saída (ex.: 0, 1).';

  @override
  String get agentActionsFormProcessWindowMode => 'Janela do processo';

  @override
  String get agentActionsFormProcessWindowModeNormal => 'Console normal';

  @override
  String get agentActionsFormProcessWindowModeHidden => 'Oculta (melhor esforco)';

  @override
  String get agentActionsFormProcessWindowModeMinimized => 'Minimizada (início normal)';

  @override
  String get agentActionsFormCapturePolicyDescription =>
      'Define se a saída do processo será armazenada e redigida antes da persistência.';

  @override
  String get agentActionsFormCaptureStdout => 'Capturar stdout';

  @override
  String get agentActionsFormCaptureStderr => 'Capturar stderr';

  @override
  String get agentActionsFormRedactBeforePersisting => 'Redigir saída antes de salvar';

  @override
  String get agentActionsFormQueuePolicyDescription =>
      'Limites de execução concorrente e comportamento da fila desta definição.';

  @override
  String get agentActionsFormMaxConcurrent => 'Máximo de execuções concorrentes';

  @override
  String get agentActionsFormMaxQueued => 'Máximo na fila';

  @override
  String get agentActionsFormInvalidQueueLimits =>
      'Informe um inteiro positivo para concorrência máxima e um inteiro não negativo para a fila.';

  @override
  String get agentActionsFormInvalidMaxRuntime => 'Informe um tempo máximo positivo em minutos ou segundos.';

  @override
  String agentActionsFormMaxRuntimeExceedsCeiling(int seconds) {
    return 'O tempo máximo excede o teto deste agente ($seconds segundos).';
  }

  @override
  String agentActionsFormMaxAttemptsExceedsLimit(int limit) {
    return 'Esta ação tem mais tentativas que o limite atual do agente ($limit). Escolha um valor permitido antes de salvar.';
  }

  @override
  String get agentActionsFormConcurrencyBehavior => 'Quando o limite for atingido';

  @override
  String get agentActionsFormConcurrencyAllowParallel => 'Permitir paralelo (sem limite)';

  @override
  String get agentActionsFormConcurrencyEnqueue => 'Enfileirar e aguardar';

  @override
  String get agentActionsFormConcurrencyReject => 'Rejeitar novas execuções';

  @override
  String get agentActionsFormConcurrencyIgnore => 'Executar mesmo assim (ignorar limite)';

  @override
  String get agentActionsFormPathAllowlistDescription =>
      'Allowlists opcionais de diretório. Deixe vazio para validar apenas em runtime.';

  @override
  String get agentActionsFormAllowedWorkingDirectories => 'Diretórios de trabalho permitidos';

  @override
  String get agentActionsFormAllowedContextDirectories => 'Diretórios de contexto permitidos';

  @override
  String get agentActionsFormPathAllowlistHint => 'Caminhos absolutos separados por vírgula (ex.: C:\\\\Data7\\\\bin).';

  @override
  String get agentActionsFormOutputEncodingDescription => 'Decodificação de stdout e stderr capturados na execução.';

  @override
  String get agentActionsFormStdoutEncoding => 'Encoding de stdout';

  @override
  String get agentActionsFormStderrEncoding => 'Encoding de stderr';

  @override
  String get agentActionsFormOutputEncodingUtf8 => 'UTF-8';

  @override
  String get agentActionsFormOutputEncodingSystemConsole => 'Console do sistema (Windows)';

  @override
  String get agentActionsFormOnAppExit => 'Ao fechar o agente';

  @override
  String get agentActionsFormOnAppExitKill => 'Encerrar processo principal';

  @override
  String get agentActionsFormOnAppExitWaitThenKill => 'Aguardar e encerrar processo principal';

  @override
  String get agentActionsFormOnAppExitLeaveRunning => 'Manter processo em execução';

  @override
  String get agentActionsFormRemotePoliciesTitle => 'Execução remota';

  @override
  String get agentActionsFormRemotePoliciesDescription =>
      'Permite que o Hub execute esta ação salva via Socket.IO JSON-RPC. Exige aprovação local explícita.';

  @override
  String get agentActionsFormRemoteExecutionEnabled => 'Permitir execução remota do Hub';

  @override
  String get agentActionsFormRemoteAdHocEnabled => 'Exigir política ad-hoc nesta ação';

  @override
  String get agentActionsFormRemoteApprovedHint => 'Execução remota aprovada para esta definição.';

  @override
  String get agentActionsFormRemoteApprovalRequired => 'Confirme a execução remota antes de salvar.';

  @override
  String get agentActionsFormRemoteReapprovalRequiredTitle => 'Reaprovação remota necessária';

  @override
  String get agentActionsFormRemoteReapprovalRequiredMessage =>
      'Campos de risco mudaram desde a última aprovação remota. Confirme a execução remota novamente antes de salvar.';

  @override
  String get agentActionsConfirmRemoteReapprovalTitle => 'Reaprovar execução remota?';

  @override
  String get agentActionsConfirmRemoteReapprovalMessage =>
      'Comando, caminhos ou políticas de runtime mudaram. O Hub não pode executar esta ação remotamente até você confirmar de novo.';

  @override
  String get agentActionsConfirmRemoteReapprovalConfirm => 'Reaprovar';

  @override
  String get agentActionsConfirmRemoteReapprovalCancel => 'Cancelar';

  @override
  String get agentActionsFormRemoteFeatureDisabledTitle => 'Ações remotas desativadas';

  @override
  String get agentActionsFormRemoteFeatureDisabledMessage =>
      'Ative em Ações do Sistema → Preferências → Ações remotas e entrada/saída.';

  @override
  String get agentActionsFormRemoteAdHocFeatureDisabledTitle => 'Ad-hoc remoto desativado';

  @override
  String get agentActionsFormRemoteAdHocFeatureDisabledMessage =>
      'Ative em Ações do Sistema → Preferências → Ações remotas e entrada/saída.';

  @override
  String get agentActionsRiskRemote => 'Remoto';

  @override
  String get agentActionsRiskRemoteAdHoc => 'Ad-hoc remoto';

  @override
  String get agentActionsRiskRemoteReapproval => 'Reaprovação necessária';

  @override
  String get agentActionsRiskAppCloseTrigger => 'Gatilho ao fechar app';

  @override
  String get agentActionsRiskSensitiveOutput => 'Saída sem redação';

  @override
  String get agentActionsRiskLeaveProcessRunning => 'Mantem processo ativo';

  @override
  String get agentActionsRiskUnsupportedType => 'Editor indisponível';

  @override
  String get agentActionsRiskNeedsValidation => 'Precisa validar';

  @override
  String get agentActionsRiskReadyForActivation => 'Pronta para ativar';

  @override
  String get agentActionsRiskOutsideFilter => 'Fora do filtro';

  @override
  String get agentActionsRiskSecretPlaceholders => 'Usa segredos';

  @override
  String get agentActionsNeedsValidationTitle => 'Validação necessária';

  @override
  String get agentActionsNeedsValidationMessage =>
      'Teste esta ação localmente antes de executar ou habilitar execução remota.';

  @override
  String get agentActionsPreflightRequiredTitle => 'Validação obrigatória para ativar';

  @override
  String get agentActionsPreflightRequiredForActive =>
      'Execute \"Testar ação\" com sucesso antes de definir esta ação como Ativa.';

  @override
  String get agentActionsPreflightExpiredTitle => 'Re-teste de preflight necessário';

  @override
  String get agentActionsPreflightExpiredForActive =>
      'O último preflight bem-sucedido expirou. Execute \"Testar ação\" novamente antes de definir esta ação como Ativa.';

  @override
  String get agentActionsPreflightValidTitle => 'Preflight válido';

  @override
  String agentActionsPreflightExpiresAt(String expiresAt) {
    return 'O preflight permanece válido até $expiresAt. Execute \"Testar ação\" novamente antes desse horário para manter a ativação habilitada.';
  }

  @override
  String get agentActionsPreflightReadyForActivation =>
      'Preflight concluído. Defina o estado como Ativa e salve para habilitar a execução.';

  @override
  String get agentActionsPreflightSettingsTitle => 'Validade do preflight';

  @override
  String get agentActionsPreflightSettingsDescription =>
      'Por quanto tempo um \"Testar ação\" bem-sucedido permanece válido para ativar uma ação. Valores salvos substituem a variável de ambiente AGENT_ACTION_PREFLIGHT_VALIDITY_DAYS nesta instalação.';

  @override
  String get agentActionsPreflightSettingsValidityDays => 'Janela de validade (dias)';

  @override
  String get agentActionsPreflightSettingsEnvHint =>
      'Intervalo permitido: 1 a 365 dias. Após alterar, os timestamps de preflight existentes passam a ser avaliados com a nova janela no próximo salvamento ou atualização da UI.';

  @override
  String get agentActionsPreflightSettingsSave => 'Salvar janela de preflight';

  @override
  String get agentActionsPreflightSettingsDiscard => 'Descartar alterações';

  @override
  String get agentActionsPreflightSettingsUseEnvDefaults => 'Usar padrão do ambiente';

  @override
  String get agentActionsPreflightSettingsInvalidTitle => 'Valor inválido';

  @override
  String get agentActionsPreflightSettingsInvalidValue => 'Informe um número inteiro de dias válido (1 a 365).';

  @override
  String get agentActionsPreflightSettingsSavedTitle => 'Janela de preflight salva';

  @override
  String get agentActionsPreflightSettingsSavedMessage => 'A janela de validade foi atualizada para esta instalação.';

  @override
  String get agentActionsPreflightSettingsClearedTitle => 'Janela de preflight restaurada';

  @override
  String get agentActionsPreflightSettingsClearedMessage =>
      'O valor customizado foi removido. O agente segue AGENT_ACTION_PREFLIGHT_VALIDITY_DAYS ou o padrão.';

  @override
  String get agentActionsDangerousCommandWarnModeTitle => 'Modo aviso para comandos perigosos (homologação)';

  @override
  String get agentActionsDangerousCommandWarnModeEnabled =>
      'Modo aviso LIGADO: padrões de risco na linha de comando exibem confirmação em vez de bloquear na validação. Não use em produção.';

  @override
  String get agentActionsDangerousCommandWarnModeDisabled =>
      'Modo aviso DESLIGADO: padrões de risco são bloqueados até o comando ser alterado. Ative apenas em homologação via feature flag ou ambiente.';

  @override
  String get agentActionsProductionPathAllowlistRequiredTitle => 'Allowlist de caminhos obrigatória em produção';

  @override
  String get agentActionsProductionPathAllowlistRequiredMessage =>
      'O perfil operacional é produção. Ações de linha de comando, executável e script devem definir diretórios de trabalho permitidos antes de salvar ou executar (production_path_allowlist_required).';

  @override
  String get agentActionsSecretPlaceholdersTitle => 'Placeholders de segredo referenciados';

  @override
  String agentActionsSecretPlaceholdersMessage(String secretNames) {
    return 'Esta ação referencia segredos: $secretNames. Configure-os no armazenamento seguro antes de executar.';
  }

  @override
  String get agentActionsMissingSecretsTitle => 'Segredos ausentes';

  @override
  String agentActionsMissingSecretsMessage(String secretNames) {
    return 'Estes segredos não estão disponíveis localmente: $secretNames.';
  }

  @override
  String get agentActionsSecretsSectionTitle => 'Segredos da ação';

  @override
  String get agentActionsSecretsSectionMessage =>
      'Configure os valores de cada placeholder de segredo referenciado por esta ação. Os valores ficam apenas no armazenamento seguro local.';

  @override
  String get agentActionsSecretStatusConfigured => 'Configurado';

  @override
  String get agentActionsSecretStatusMissing => 'Ausente';

  @override
  String get agentActionsSecretConfigure => 'Configurar';

  @override
  String get agentActionsSecretUpdate => 'Atualizar';

  @override
  String get agentActionsSecretRemove => 'Remover';

  @override
  String agentActionsSecretConfigureTitle(String secretName) {
    return 'Configurar segredo $secretName';
  }

  @override
  String get agentActionsSecretConfigureMessage =>
      'Informe o valor do segredo. Ele não aparecera na definição da ação, em logs ou no histórico de execução.';

  @override
  String get agentActionsSecretConfigureValueLabel => 'Valor do segredo';

  @override
  String get agentActionsSecretConfigureValueHint => 'Informe o valor';

  @override
  String get agentActionsSecretConfigureSave => 'Salvar';

  @override
  String get agentActionsSecretConfigureCancel => 'Cancelar';

  @override
  String get agentActionsSecretConfigureErrorTitle => 'Não foi possível salvar o segredo';

  @override
  String get agentActionsSecretDeleteTitle => 'Remover segredo?';

  @override
  String agentActionsSecretDeleteMessage(String secretName) {
    return 'Remover o valor local de \"$secretName\"? A ação falhará até o segredo ser configurado novamente.';
  }

  @override
  String get agentActionsSecretDeleteConfirm => 'Remover';

  @override
  String get agentActionsSecretDeleteCancel => 'Cancelar';

  @override
  String get agentActionsSecretOperationErrorTitle => 'Falha na operação de segredo';

  @override
  String get agentActionsHistoryFilterSearch => 'Buscar execução';

  @override
  String get agentActionsRiskRunnerUnavailable => 'Runner indisponível';

  @override
  String get agentActionsRiskElevated => 'Execução elevada';

  @override
  String get agentActionsActionTypeUnavailableTitle => 'Runner indisponível para este tipo';

  @override
  String agentActionsActionTypeUnavailableMessage(String actionType) {
    return 'O subsistema de ações está degradado e não pode executar ações do tipo $actionType até o runner ou a capability serem restaurados.';
  }

  @override
  String agentActionsQueueActiveIndicator(int pending, int running) {
    return '$pending na fila · $running em execução na fila';
  }

  @override
  String agentActionsQueueActiveIndicatorWithNames(int pending, int running, String names) {
    return '$pending na fila · $running em execução: $names';
  }

  @override
  String get agentActionsConfirmRemoteTitle => 'Habilitar execução remota?';

  @override
  String get agentActionsConfirmRemoteMessage =>
      'O Hub poderá executar esta ação salva quando scopes, policy do token e feature flags permitirem.';

  @override
  String get agentActionsConfirmRemoteConfirm => 'Habilitar remoto';

  @override
  String get agentActionsConfirmRemoteCancel => 'Cancelar';

  @override
  String get agentActionsConfirmRemoteAdHocTitle => 'Exigir política ad-hoc nesta ação?';

  @override
  String get agentActionsConfirmRemoteAdHocMessage =>
      'Esta ação salva exigirá a política ad-hoc nas preferências do agente. Para o teste normal de entrada e saída, deixe esta opção desligada.';

  @override
  String get agentActionsConfirmRemoteAdHocConfirm => 'Habilitar ad-hoc';

  @override
  String get agentActionsConfirmRemoteAdHocCancel => 'Cancelar';

  @override
  String get agentActionsConfirmAppCloseTriggerTitle => 'Adicionar gatilho ao fechar o app?';

  @override
  String get agentActionsConfirmAppCloseTriggerMessage =>
      'Este gatilho roda quando o Plug Agente fecha e pode iniciar ou encerrar processos durante o shutdown.';

  @override
  String get agentActionsConfirmAppCloseTriggerConfirm => 'Usar fechamento do app';

  @override
  String get agentActionsConfirmAppCloseTriggerCancel => 'Cancelar';

  @override
  String get agentActionsConfirmElevatedTitle => 'Habilitar execução elevada?';

  @override
  String get agentActionsConfirmElevatedMessage =>
      'As execuções usam o helper elevado e privilégios de administrador nesta máquina. Instale e prepare o helper antes de habilitar.';

  @override
  String get agentActionsConfirmElevatedConfirm => 'Habilitar elevada';

  @override
  String get agentActionsConfirmElevatedCancel => 'Cancelar';

  @override
  String get agentActionsConfirmDangerousCommandTitle => 'Executar comando de alto risco?';

  @override
  String agentActionsConfirmDangerousCommandMessage(String patternId, String patternDescription) {
    return 'O comando corresponde ao padrão \"$patternId\" ($patternDescription). Revise com cuidado antes de executar em produção.';
  }

  @override
  String get agentActionsConfirmDangerousCommandConfirm => 'Executar mesmo assim';

  @override
  String get agentActionsConfirmDangerousCommandCancel => 'Cancelar';

  @override
  String get agentActionsDangerousCommandBlockedTitle => 'Comando bloqueado';

  @override
  String get agentActionsDangerousCommandBlockedMessage =>
      'O comando contém um padrão de alto risco e foi bloqueado por segurança. Revise o comando ou solicite aprovação operacional.';

  @override
  String get agentActionsDangerousCommandWarnTitle => 'Comando de alto risco detectado';

  @override
  String agentActionsDangerousCommandWarnMessage(String patternId, String patternDescription) {
    return 'O comando corresponde ao padrão \"$patternId\" ($patternDescription). A execução manual exige confirmação.';
  }

  @override
  String get agentActionsValidationTitle => 'Confira os campos da ação';

  @override
  String get agentActionsMaintenanceMode => 'Modo de manutenção';

  @override
  String get agentActionsMaintenanceModeInfoTitle => 'Modo de manutenção ativo';

  @override
  String get agentActionsMaintenanceModeInfoMessage =>
      'Execuções agendadas, gatilhos de início/fechamento do app e execuções remotas ficam pausadas. Você ainda pode executar ações nesta tela e editar definições.';

  @override
  String get agentActionsMaintenanceStrictMode => 'Bloquear execução manual também';

  @override
  String get agentActionsElevatedRunnerNotReadyTitle => 'Executor elevado não preparado';

  @override
  String get agentActionsElevatedRunnerNotReadyMessage =>
      'Para usar execução elevada, registre a tarefa do helper com privilégio alto. O Windows pode solicitar UAC uma vez. Hub, SQL remoto e demais funções do agente continuam normais.';

  @override
  String get agentActionsElevatedRunnerDegradedTitle => 'Executor elevado indisponível';

  @override
  String get agentActionsElevatedRunnerDegradedMessage =>
      'O helper elevado falhou recentemente. Prepare novamente antes de executar ações com privilégio alto. Hub, SQL remoto e demais funções do agente continuam normais.';

  @override
  String get agentActionsElevatedRunnerPrepare => 'Preparar executor elevado';

  @override
  String get agentActionsElevatedRunnerPreparing => 'Preparando executor elevado…';

  @override
  String get agentOperationalReadinessHubConnected => 'Hub: conectado';

  @override
  String get agentOperationalReadinessHubConnecting => 'Hub: conectando';

  @override
  String get agentOperationalReadinessHubDisconnected => 'Hub: desconectado';

  @override
  String get agentOperationalReadinessHubError => 'Hub: erro';

  @override
  String agentOperationalReadinessActiveClientTokens(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count tokens de cliente ativos',
      one: '1 token de cliente ativo',
      zero: 'Nenhum token de cliente ativo',
    );
    return '$_temp0';
  }

  @override
  String get agentOperationalReadinessSchedulerIssue => 'Gatilhos agendados com problema';

  @override
  String get agentActionsFormRunElevated => 'Executar com privilégio elevado (helper Windows)';

  @override
  String get agentActionsFormRunElevatedHint => 'Requer o helper instalado e a tarefa agendada preparada neste agente.';

  @override
  String get agentActionsSubsystemStatusStartingTitle => 'Ações do agente em inicialização';

  @override
  String get agentActionsSubsystemStatusStartingMessage =>
      'O subsistema ainda está inicializando. Executar e testar ficam desabilitados até ficar pronto.';

  @override
  String get agentActionsSubsystemStatusDrainingTitle => 'Ações do agente em encerramento';

  @override
  String get agentActionsSubsystemStatusDrainingMessage =>
      'Novas execuções estão bloqueadas enquanto o Plug Agente fecha. Gatilhos de fechamento do app podem continuar.';

  @override
  String get agentActionsSubsystemStatusDegradedTitle => 'Alguns tipos de ação indisponíveis';

  @override
  String agentActionsSubsystemStatusDegradedMessage(String types) {
    return 'Tipos indisponíveis: $types. Outras ações ainda podem ser executadas nesta tela.';
  }

  @override
  String get agentActionsSubsystemStatusDisabledTitle => 'Subsistema de ações desativado';

  @override
  String get agentActionsSubsystemStatusDisabledMessage =>
      'O guard de runtime reporta o subsistema como desativado. Verifique as feature flags e reinicie o agente se necessário.';

  @override
  String get agentActionsSchedulerOperationalIssueTitle => 'Gatilhos agendados não estão em execução';

  @override
  String get agentActionsSchedulerInstanceLockedMessage =>
      'Outro processo do Plug Agente já está executando o agendador de ações nesta pasta de dados. Feche a outra instância ou use um diretório de dados separado. Execuções manuais e ações remotas podem continuar funcionando nesta janela.';

  @override
  String get agentActionsSchedulerStorageAccessDeniedMessage =>
      'O agendador de ações não conseguiu acessar o arquivo de lock nesta pasta de dados. Revise permissões de leitura/escrita ou execute o agente com privilégios adequados.';

  @override
  String get agentActionsSchedulerBootstrapFailedMessage =>
      'O agendador de ações foi desativado após falha na inicialização. Reinicie o agente ou revise os gatilhos salvos. Execuções manuais podem continuar até corrigir a configuração de agendamento.';

  @override
  String get agentActionsComObjectHandlersMissingTitle => 'Ações COM não estão prontas';

  @override
  String get agentActionsComObjectHandlersMissingMessage =>
      'Nenhum handler COM (ProgID/membro) está registrado neste agente. Ações COM falharão até registrar handlers em ComObjectInvocationRegistry ou configurar o stub de homologação (AGENT_ACTION_COM_STUB_ENABLED). Consulte agent.getHealth com_object_invocation_ready.';

  @override
  String get agentActionsDisabledTitle => 'Ações desativadas';

  @override
  String get agentActionsDisabledMessage => 'As ações do agente estão desativadas por feature flag.';

  @override
  String get agentActionsErrorTitle => 'Falha na operação de ação';

  @override
  String get agentActionsSummaryActions => 'Ações';

  @override
  String get agentActionsSummaryQueued => 'Na fila';

  @override
  String get agentActionsSummaryRunning => 'Executando';

  @override
  String get agentActionsSummaryFailed => 'Falhas';

  @override
  String get agentActionsSummaryMaintenance => 'Manutenção';

  @override
  String get agentActionsSummaryMaintenanceActive => 'Ativa';

  @override
  String get agentActionsSummaryComHandlers => 'Handlers COM';

  @override
  String get agentActionsSummaryComHandlersNone => 'Nenhum';

  @override
  String get agentActionsRetentionTitle => 'Retenção de dados';

  @override
  String get agentActionsRetentionDescription =>
      'A limpeza periódica remove linhas locais mais antigas que as janelas abaixo. Valores salvos aqui têm precedência sobre variáveis de ambiente nesta instalação.';

  @override
  String get agentActionsRetentionExecutionHistory => 'Histórico de execuções terminais';

  @override
  String agentActionsRetentionExecutionHistoryValue(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days dias',
      one: '1 dia',
    );
    return '$_temp0';
  }

  @override
  String get agentActionsRetentionRemoteAudit => 'Histórico de auditoria remota';

  @override
  String agentActionsRetentionRemoteAuditValue(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days dias',
      one: '1 dia',
    );
    return '$_temp0';
  }

  @override
  String get agentActionsRetentionCapturedOutput => 'Stdout/stderr capturados em linhas terminais';

  @override
  String agentActionsRetentionCapturedOutputValue(int hours) {
    String _temp0 = intl.Intl.pluralLogic(
      hours,
      locale: localeName,
      other: '$hours horas',
      one: '1 hora',
    );
    return '$_temp0';
  }

  @override
  String get agentActionsRetentionEnvVariables =>
      'Variáveis de ambiente (fallback): AGENT_ACTION_EXECUTION_RETENTION_DAYS, AGENT_ACTION_REMOTE_AUDIT_RETENTION_DAYS, AGENT_ACTION_CAPTURED_OUTPUT_RETENTION_HOURS';

  @override
  String get agentActionsRetentionSave => 'Salvar retenção';

  @override
  String get agentActionsRetentionReset => 'Descartar alterações';

  @override
  String get agentActionsRetentionUseEnvDefaults => 'Usar defaults de ambiente';

  @override
  String get agentActionsRetentionClearedTitle => 'Retenção restaurada';

  @override
  String get agentActionsRetentionClearedMessage =>
      'Os valores personalizados foram removidos. As janelas de limpeza passam a seguir variáveis de ambiente ou defaults do agente.';

  @override
  String get agentActionsRetentionSavedTitle => 'Retenção salva';

  @override
  String get agentActionsRetentionSavedMessage => 'As janelas de limpeza foram atualizadas nesta instalação.';

  @override
  String get agentActionsRetentionInvalidValue => 'Informe números inteiros válidos em todos os campos.';

  @override
  String get agentActionsRetentionPersistedHint =>
      'Valores personalizados estão salvos localmente e substituem o fallback de ambiente.';

  @override
  String get agentActionsEmptyActions => 'Nenhuma ação cadastrada.';

  @override
  String get agentActionsListFilterType => 'Tipo de ação';

  @override
  String get agentActionsListFilterSearch => 'Buscar ações';

  @override
  String get agentActionsListFilterEmpty => 'Nenhuma ação corresponde aos filtros atuais.';

  @override
  String get agentActionsEmptySelection => 'Selecione uma ação para inspecionar detalhes de execução.';

  @override
  String get agentActionsHistoryTab => 'Histórico';

  @override
  String get agentActionsHistoryTitle => 'Histórico de execução';

  @override
  String get agentActionsToolbarSelectAction => 'Selecione uma ação primeiro.';

  @override
  String get agentActionsGoToActions => 'Ir para Ações';

  @override
  String get agentActionsHistoryFilterStatus => 'Status';

  @override
  String get agentActionsHistoryFilterSource => 'Origem';

  @override
  String get agentActionsHistoryFilterPeriod => 'Período';

  @override
  String get agentActionsHistoryFilterFailurePhase => 'Fase da falha';

  @override
  String get agentActionsHistoryFilterAll => 'Todos';

  @override
  String get agentActionsHistoryPeriodAll => 'Todos';

  @override
  String get agentActionsHistoryPeriodLast24Hours => 'Últimas 24 horas';

  @override
  String get agentActionsHistoryPeriodLast3Days => 'Últimos 3 dias';

  @override
  String get agentActionsRemoteAuditTitle => 'Auditoria remota';

  @override
  String get agentActionsRemoteAuditDescription =>
      'Linhas recentes de JSON-RPC do Hub e de ciclo de vida de execução para agent.action.* (append-only; retenção e purge continuam valendo).';

  @override
  String get agentActionsRemoteAuditFilterAll => 'Todas';

  @override
  String get agentActionsRemoteAuditFilterRpc => 'RPC';

  @override
  String get agentActionsRemoteAuditFilterLifecycle => 'Ciclo de vida';

  @override
  String get agentActionsRemoteAuditFilterEmpty => 'Nenhuma linha corresponde a este filtro.';

  @override
  String get agentActionsRemoteAuditOutcomeReceived => 'Recebido';

  @override
  String get agentActionsRemoteAuditOutcomeSuccess => 'Sucesso';

  @override
  String get agentActionsRemoteAuditOutcomeRpcError => 'Erro RPC';

  @override
  String get agentActionsRemoteAuditOutcomeAuthorizationDenied => 'Autorização negada';

  @override
  String get agentActionsRemoteAuditOutcomeNotificationRejected => 'Notificação rejeitada';

  @override
  String get agentActionsRemoteAuditOutcomeRateLimited => 'Rate limit';

  @override
  String get agentActionsRemoteAuditOutcomeLifecycleEnqueued => 'Enfileirado';

  @override
  String get agentActionsRemoteAuditOutcomeLifecycleStarted => 'Iniciado';

  @override
  String get agentActionsRemoteAuditOutcomeLifecycleCancelRequested => 'Cancelamento solicitado';

  @override
  String get agentActionsRemoteAuditOutcomeLifecycleFinished => 'Finalizado';

  @override
  String get agentActionsRemoteAuditEmpty => 'Nenhuma linha de auditoria remota ainda.';

  @override
  String get agentActionsRemoteAuditRefresh => 'Recarregar';

  @override
  String get agentActionsRemoteAuditCopyJson => 'Copiar como JSON';

  @override
  String get agentActionsRemoteAuditCopiedToast => 'Auditoria copiada para a área de transferência.';

  @override
  String get agentActionsRemoteAuditShowInHistory => 'Ver no histórico';

  @override
  String agentActionsRemoteAuditExecutionNotInHistory(Object executionId) {
    return 'A execução $executionId não está no histórico carregado. Pode estar fora da retenção ou do limite da lista.';
  }

  @override
  String agentActionsRemoteAuditRuntimeInstanceMismatch(Object executionId, Object auditInstanceId) {
    return 'A execução $executionId pertence a outra instalação do agente (instância da auditoria $auditInstanceId). O histórico local só destaca quando a instância de runtime coincide.';
  }

  @override
  String get agentActionsRemoteAuditFieldAction => 'Ação';

  @override
  String get agentActionsRemoteAuditFieldExecution => 'Execução';

  @override
  String get agentActionsRemoteAuditFieldTrace => 'Trace';

  @override
  String get agentActionsRemoteAuditFieldRequestedBy => 'Solicitante';

  @override
  String get agentActionsRemoteAuditFieldIdempotencyKey => 'Idempotência';

  @override
  String get agentActionsRemoteAuditFieldReason => 'Motivo';

  @override
  String get agentActionsRemoteAuditFieldClient => 'Cliente';

  @override
  String get agentActionsRemoteAuditFieldRuntimeInstance => 'Instância';

  @override
  String get agentActionsRemoteAuditFieldRuntimeSession => 'Sessão';

  @override
  String get agentActionsRemoteAuditReasonMissingClientToken => 'Token de cliente ausente';

  @override
  String get agentActionsRemoteAuditReasonPermissionDenied => 'Permissão negada';

  @override
  String get agentActionsRemoteAuditReasonRemoteRateLimited => 'Rate limit remoto';

  @override
  String get agentActionsRemoteAuditReasonRemoteDisabled => 'Ações remotas desativadas';

  @override
  String get agentActionsRemoteAuditReasonFeatureDisabled => 'Ações do agente desativadas';

  @override
  String get agentActionsRemoteAuditReasonMaintenanceMode => 'Modo de manutenção';

  @override
  String get agentActionsRemoteAuditReasonNotificationNotAllowed => 'Notificação não permitida';

  @override
  String get agentActionsRemoteAuditReasonRemoteContextNotSupported => 'Contexto remoto não suportado';

  @override
  String get agentActionsRemoteAuditReasonIdempotencyRequired => 'Chave de idempotência obrigatória';

  @override
  String get agentActionsRemoteAuditReasonIdempotencyMismatch => 'Fingerprint de idempotência divergente';

  @override
  String get agentActionsRemoteAuditReasonBatchNotAllowed => 'Método não permitido em batch';

  @override
  String get agentActionsRemoteAuditReasonExecutionNotFound => 'Execução não encontrada';

  @override
  String get agentActionsRemoteAuditReasonAlreadyFinished => 'Já finalizada';

  @override
  String get agentActionsRemoteAuditReasonKillFailed => 'Falha ao encerrar processo';

  @override
  String get agentActionsEmptyHistory => 'Nenhuma execução registrada para esta ação.';

  @override
  String get agentActionsTriggersTitle => 'Agendas e gatilhos';

  @override
  String get agentActionsTriggersEmpty => 'Nenhum gatilho salvo para esta ação.';

  @override
  String get agentActionsTriggersLoading => 'Carregando gatilhos…';

  @override
  String get agentActionsTriggerEnabled => 'Ativo';

  @override
  String get agentActionsTriggerDisabled => 'Desativado';

  @override
  String get agentActionsTriggerUnnamed => 'Gatilho sem nome';

  @override
  String get agentActionsTriggerNotScheduled => 'Sem agendamento';

  @override
  String agentActionsTriggerNextRun(Object when) {
    return 'Próxima execução: $when';
  }

  @override
  String agentActionsTriggerSummaryTimeZone(Object ianaId) {
    return 'Fuso IANA: $ianaId';
  }

  @override
  String get agentActionsTriggerSummaryCatchUpEnabled => 'Execução de atrasadas ativa';

  @override
  String get agentActionsTriggerTypeManual => 'Manual';

  @override
  String get agentActionsTriggerTypeRemote => 'Remoto';

  @override
  String get agentActionsTriggerTypeOnce => 'Única vez';

  @override
  String get agentActionsTriggerTypeInterval => 'Intervalo';

  @override
  String get agentActionsTriggerTypeDaily => 'Diario';

  @override
  String get agentActionsTriggerTypeWeekly => 'Semanal';

  @override
  String get agentActionsTriggerTypeMonthly => 'Mensal';

  @override
  String get agentActionsTriggerTypeAppStart => 'Início do app';

  @override
  String get agentActionsTriggerTypeAppClose => 'Encerramento do app';

  @override
  String get agentActionsTriggerDelete => 'Excluir gatilho';

  @override
  String get agentActionsTriggerDeleteConfirmTitle => 'Excluir gatilho';

  @override
  String agentActionsTriggerDeleteConfirmMessage(Object triggerLabel) {
    return 'Excluir \"$triggerLabel\"? As execuções agendadas deste gatilho param.';
  }

  @override
  String get agentActionsTriggerDeleteConfirm => 'Excluir';

  @override
  String get agentActionsTriggerDeleteCancel => 'Cancelar';

  @override
  String get agentActionsTriggerAdd => 'Adicionar gatilho';

  @override
  String get agentActionsTriggerEdit => 'Editar gatilho';

  @override
  String get agentActionsTriggerSave => 'Salvar gatilho';

  @override
  String get agentActionsTriggerCancel => 'Cancelar';

  @override
  String get agentActionsTriggerEditorTitleNew => 'Novo gatilho';

  @override
  String get agentActionsTriggerEditorTitleEdit => 'Editar gatilho';

  @override
  String get agentActionsTriggerFieldName => 'Nome de exibição';

  @override
  String get agentActionsTriggerFieldType => 'Tipo de gatilho';

  @override
  String get agentActionsTriggerFieldTimezone => 'Fuso horário IANA (opcional)';

  @override
  String get agentActionsTriggerFieldTimezoneFilter => 'Filtrar fusos IANA';

  @override
  String get agentActionsTriggerHintTimezoneFilter => 'ex.: America, Europe, UTC';

  @override
  String get agentActionsTriggerHintTimezonePick =>
      'Toque em uma linha para preencher o campo acima. Deixe vazio para usar o fuso padrão do dispositivo.';

  @override
  String get agentActionsTriggerHintTimezoneSearchEmpty => 'Digite no filtro para buscar fusos IANA.';

  @override
  String get agentActionsTriggerTimezoneNoMatches => 'Nenhum fuso corresponde ao filtro.';

  @override
  String agentActionsTriggerTimezoneMatchesTruncated(int count) {
    return 'Mostrando os primeiros $count resultados. Afine o filtro.';
  }

  @override
  String get agentActionsTriggerFieldStartAt => 'Data e hora de início';

  @override
  String get agentActionsTriggerFieldStartAtOptional => 'Ativo a partir de (opcional)';

  @override
  String get agentActionsTriggerFieldEndAtOptional => 'Ativo até (opcional)';

  @override
  String get agentActionsTriggerFieldIntervalMinutes => 'Intervalo (minutos)';

  @override
  String get agentActionsTriggerFieldTimeOfDay => 'Horário do dia';

  @override
  String get agentActionsTriggerHintTimeOfDay => 'HH:mm (24 horas)';

  @override
  String get agentActionsTriggerFieldWeekdays => 'Dias da semana';

  @override
  String get agentActionsTriggerFieldDayOfMonth => 'Dia do mês (1-31)';

  @override
  String get agentActionsTriggerHintDateTime => 'Formato: yyyy-MM-dd HH:mm (local)';

  @override
  String get agentActionsTriggerFieldIgnoreMissedRuns => 'Ignorar execuções perdidas durante inatividade';

  @override
  String get agentActionsTriggerHintIgnoreMissedRuns =>
      'Desmarque para tentar executar agendamentos perdidos com o app fechado, quando o tipo de gatilho suportar recuperação.';

  @override
  String get agentActionsTriggerValidationTitle => 'Revise os campos do gatilho';

  @override
  String get agentActionsTriggerValidationInvalidStartAt => 'Informe uma data e hora de início válidas.';

  @override
  String get agentActionsTriggerValidationInvalidIntervalMinutes =>
      'Informe um intervalo positivo em minutos; frações são permitidas.';

  @override
  String get agentActionsTriggerValidationInvalidTimeOfDay => 'Informe o horário como HH:mm em relogio de 24 horas.';

  @override
  String get agentActionsTriggerValidationWeekdaysRequired => 'Selecione pelo menos um dia da semana.';

  @override
  String get agentActionsTriggerValidationInvalidDayOfMonth => 'Informe um dia do mês entre 1 e 31.';

  @override
  String get agentActionsTriggerWeekdayMon => 'Seg';

  @override
  String get agentActionsTriggerWeekdayTue => 'Ter';

  @override
  String get agentActionsTriggerWeekdayWed => 'Qua';

  @override
  String get agentActionsTriggerWeekdayThu => 'Qui';

  @override
  String get agentActionsTriggerWeekdayFri => 'Sex';

  @override
  String get agentActionsTriggerWeekdaySat => 'Sab';

  @override
  String get agentActionsTriggerWeekdaySun => 'Dom';

  @override
  String get agentActionsRequestedAt => 'Solicitada em';

  @override
  String get agentActionsExitCode => 'Código de saída';

  @override
  String get agentActionsSourceLocalUi => 'UI local';

  @override
  String get agentActionsSourceScheduler => 'Agendador';

  @override
  String get agentActionsSourceRemoteHub => 'Hub';

  @override
  String get agentActionsSourceAppLifecycle => 'Ciclo de vida do app';

  @override
  String get agentActionsDiagnosticsCopySupport => 'Copiar JSON de suporte';

  @override
  String get agentActionsDiagnosticsCopiedToast => 'Diagnóstico copiado para a área de transferência.';

  @override
  String get agentActionsDiagnosticsTitle => 'Diagnóstico';

  @override
  String get agentActionsDiagnosticsExecutionId => 'Execução';

  @override
  String get agentActionsDiagnosticsSource => 'Origem';

  @override
  String get agentActionsDiagnosticsPid => 'PID';

  @override
  String get agentActionsDiagnosticsStartedAt => 'Iniciada';

  @override
  String get agentActionsDiagnosticsFinishedAt => 'Finalizada';

  @override
  String get agentActionsDiagnosticsTimeoutAt => 'Timeout';

  @override
  String get agentActionsDiagnosticsDuration => 'Duração';

  @override
  String get agentActionsDiagnosticsExecutable => 'Executável';

  @override
  String get agentActionsDiagnosticsArgumentCount => 'Argumentos';

  @override
  String get agentActionsDiagnosticsCommandPreview => 'Preview do comando';

  @override
  String get agentActionsDiagnosticsFailureCode => 'Código de falha';

  @override
  String get agentActionsDiagnosticsFailurePhase => 'Fase da falha';

  @override
  String get agentActionsFailurePhaseExecutionPreflight => 'Preflight de execução';

  @override
  String get agentActionsFailurePhaseDefinitionValidation => 'Validação da definição';

  @override
  String get agentActionsFailurePhaseStartProcess => 'Início do processo';

  @override
  String get agentActionsFailurePhaseStdinSetup => 'Configuração de stdin';

  @override
  String get agentActionsFailurePhaseProcessRuntime => 'Execução do processo';

  @override
  String get agentActionsFailurePhaseProcessExit => 'Saída do processo';

  @override
  String get agentActionsFailurePhaseQueue => 'Fila';

  @override
  String get agentActionsFailurePhaseTimeout => 'Timeout';

  @override
  String get agentActionsFailurePhaseAuthorization => 'Autorização';

  @override
  String get agentActionsFailurePhaseValidation => 'Validação';

  @override
  String get agentActionsFailurePhaseLookup => 'Consulta';

  @override
  String get agentActionsFailurePhaseCancel => 'Cancelamento';

  @override
  String get agentActionsFailurePhasePlatformCheck => 'Verificação de plataforma';

  @override
  String get agentActionsFailurePhaseSmtpSend => 'Envio SMTP';

  @override
  String get agentActionsFailurePhaseExecutionSend => 'Preparação do envio';

  @override
  String get agentActionsFailurePhaseElevatedSubmit => 'Submissão elevada';

  @override
  String get agentActionsFailurePhaseBootstrapReconciliation => 'Reconciliação na inicialização';

  @override
  String agentActionsExecutionFailurePhaseLabel(String phase) {
    return 'Falhou na fase: $phase';
  }

  @override
  String get agentActionsDiagnosticsCorrectiveAction => 'Ação corretiva';

  @override
  String get agentActionsDiagnosticsCorrectivePath =>
      'Revise o caminho salvo, valide o arquivo ou diretório novamente e atualize a ação antes de executar.';

  @override
  String get agentActionsDiagnosticsCorrectiveRunner =>
      'Confira o caminho do executável, interpretador ou runner configurado e valide a ação novamente.';

  @override
  String get agentActionsDiagnosticsCorrectiveExitCode =>
      'Revise o exit code e a saída redigida. Ajuste os códigos aceitos ou corrija o comando executado.';

  @override
  String get agentActionsDiagnosticsCorrectiveQueue =>
      'Aguarde a fila reduzir ou ajuste os limites de concorrência e enfileiramento da ação.';

  @override
  String get agentActionsDiagnosticsCorrectiveTimeout =>
      'Revise o timeout configurado e investigue por que o processo não concluiu dentro da janela esperada.';

  @override
  String get agentActionsDiagnosticsCorrectiveKill =>
      'Verifique se o processo principal ainda está em execução e tente cancelar novamente após revisar PID e permissão.';

  @override
  String get agentActionsDiagnosticsCorrectiveDefinitionValidation =>
      'Revise os campos obrigatórios e valide o cadastro da ação novamente antes de executar.';

  @override
  String get agentActionsDiagnosticsCorrectivePreflight =>
      'Revalide paths, permissões, contexto e pré-requisitos locais antes de iniciar a execução.';

  @override
  String get agentActionsDiagnosticsCorrectiveStartProcess =>
      'Confira executável, argumentos e diretório de trabalho antes de tentar iniciar o processo novamente.';

  @override
  String get agentActionsDiagnosticsCorrectiveRuntime =>
      'Consulte a saída redigida e os detalhes operacionais para identificar a falha ocorrida durante a execução.';

  @override
  String get agentActionsDiagnosticsStdout => 'stdout';

  @override
  String get agentActionsDiagnosticsStderr => 'stderr';

  @override
  String get agentActionsDiagnosticsTruncated => 'truncado';

  @override
  String get agentActionsDiagnosticsStoredInChunks => 'armazenado em segmentos';

  @override
  String get agentActionsExecutionOutputInChunks => 'saída grande em segmentos';

  @override
  String get agentActionsDiagnosticsOutputLoadFailed => 'Não foi possível carregar a saída capturada';

  @override
  String get agentActionsDiagnosticsLoadMoreStdout => 'Carregar mais (stdout)';

  @override
  String get agentActionsDiagnosticsLoadMoreStderr => 'Carregar mais (stderr)';

  @override
  String get agentActionsDiagnosticsDefinitionSnapshotHash => 'Hash do snapshot da definição';

  @override
  String get agentActionsDiagnosticsContextHash => 'Hash do contexto';

  @override
  String get agentActionsDiagnosticsRedactionApplied => 'Redação aplicada';

  @override
  String get agentActionsDiagnosticsValueYes => 'Sim';

  @override
  String get agentActionsDiagnosticsValueNo => 'Não';

  @override
  String get agentActionsDiagnosticsQueueStartedAt => 'Fila iniciada';

  @override
  String get agentActionsDiagnosticsIdempotencyKey => 'Chave de idempotência';

  @override
  String get agentActionsDiagnosticsRequestedBy => 'Solicitado por';

  @override
  String get agentActionsDiagnosticsTraceId => 'Trace id';

  @override
  String get agentActionsDiagnosticsRuntimeInstanceId => 'ID da instância (runtime)';

  @override
  String get agentActionsDiagnosticsRuntimeSessionId => 'ID da sessão (runtime)';

  @override
  String get agentActionsDiagnosticsTriggerId => 'Gatilho';

  @override
  String get agentActionsDiagnosticsTriggerType => 'Tipo de gatilho';

  @override
  String get agentActionsDiagnosticsScheduledAt => 'Agendada para';

  @override
  String get agentActionsDiagnosticsTriggeredAt => 'Disparada em';

  @override
  String get agentActionsTypeCommandLine => 'Linha de comando';

  @override
  String get agentActionsTypePowerShell => 'PowerShell';

  @override
  String get agentActionsTypeExecutable => 'Executável';

  @override
  String get agentActionsTypeScript => 'Script';

  @override
  String get agentActionsTypeJar => 'JAR';

  @override
  String get agentActionsTypeEmail => 'E-mail';

  @override
  String get agentActionsTypeComObject => 'Objeto COM';

  @override
  String get agentActionsTypeDeveloper => 'Developer';

  @override
  String get agentActionsStateActive => 'Ativa';

  @override
  String get agentActionsStatePaused => 'Pausada';

  @override
  String get agentActionsStateDisabled => 'Desativada';

  @override
  String get agentActionsStateNeedsValidation => 'Precisa validar';

  @override
  String get agentActionsStatusQueued => 'Na fila';

  @override
  String get agentActionsStatusRunning => 'Executando';

  @override
  String get agentActionsStatusSucceeded => 'Sucesso';

  @override
  String get agentActionsStatusFailed => 'Falha';

  @override
  String get agentActionsStatusSkipped => 'Ignorada';

  @override
  String get agentActionsStatusCancelled => 'Cancelada';

  @override
  String get agentActionsStatusKilled => 'Finalizada';

  @override
  String get agentActionsStatusTimedOut => 'Timeout';

  @override
  String get agentActionsStatusInterrupted => 'Interrompida';

  @override
  String get agentActionsStatusUnknown => 'Desconhecida';

  @override
  String formFieldRequired(String fieldLabel) {
    return '$fieldLabel é obrigatório.';
  }

  @override
  String get agentProfileLoading => 'Carregando perfil do agente...';

  @override
  String get agentProfileFormSectionTitle => 'Dados cadastrais';

  @override
  String get agentProfileSectionIdentity => 'Identificação';

  @override
  String get agentProfileSectionContact => 'Contato';

  @override
  String get agentProfileSectionAddress => 'Endereço';

  @override
  String get agentProfileSectionNotes => 'Observações';

  @override
  String get agentProfileFieldName => 'Nome';

  @override
  String get agentProfileFieldTradeName => 'Nome fantasia';

  @override
  String get agentProfileFieldDocument => 'CPF/CNPJ';

  @override
  String get agentProfileFieldPhone => 'Telefone';

  @override
  String get agentProfileFieldMobile => 'Celular';

  @override
  String get agentProfileFieldEmail => 'E-mail';

  @override
  String get agentProfileFieldStreet => 'Endereço';

  @override
  String get agentProfileFieldNumber => 'Número';

  @override
  String get agentProfileFieldDistrict => 'Bairro';

  @override
  String get agentProfileFieldPostalCode => 'CEP';

  @override
  String get agentProfileFieldCity => 'Município';

  @override
  String get agentProfileFieldState => 'UF';

  @override
  String get agentProfileFieldNotes => 'Observação';

  @override
  String get agentProfileActionLookupCnpj => 'Consultar CNPJ';

  @override
  String get agentProfileActionLookupCep => 'Consultar CEP';

  @override
  String get agentProfileCompare => 'Comparar com o servidor';

  @override
  String get agentProfileComparisonTitle => 'Comparar perfis';

  @override
  String get agentProfileLocal => 'Neste computador';

  @override
  String get agentProfileRemote => 'No servidor';

  @override
  String get agentProfileVersion => 'Versão';

  @override
  String get agentProfileNoVersion => 'Sem versão registrada';

  @override
  String get agentProfileInstructions =>
      'Escolha o valor a manter em cada diferença. A coluna local inclui edições ainda não salvas. Os campos iguais serão mantidos.';

  @override
  String get agentProfileEmpty => '(vazio)';

  @override
  String get agentProfileClear => 'Limpar este campo';

  @override
  String get agentProfileReview => 'Revisar escolhas';

  @override
  String get agentProfileBack => 'Voltar';

  @override
  String get agentProfileConfirm => 'Confirmar';

  @override
  String get agentProfileSummary => 'Revisar perfil final';

  @override
  String get agentProfileSame => 'Os dados são iguais. Confirme para atualizar a referência local da versão.';

  @override
  String get agentProfileApplyLocal =>
      'O perfil do servidor substituirá os dados e o rascunho neste computador. Nenhuma mudança será enviada ao servidor.';

  @override
  String get agentProfileApplyBoth =>
      'O perfil abaixo será salvo no servidor e neste computador. Os valores descartados serão substituídos.';

  @override
  String get agentProfileChanged =>
      'O perfil, o rascunho ou a configuração mudou. Compare novamente antes de confirmar.';

  @override
  String get agentProfileUnavailable => 'Entre no servidor com este agente para comparar o perfil.';

  @override
  String get agentProfileOffline => 'Conecte o agente ao servidor antes de enviar as alterações.';

  @override
  String get agentProfileUnconfirmed =>
      'O servidor pode ter recebido as alterações. O rascunho foi mantido. Compare novamente para verificar a versão antes de salvar.';

  @override
  String get agentProfileConflict =>
      'O perfil salvo neste computador diverge da versão do servidor. Compare os dados para escolher o que manter.';

  @override
  String get agentProfileDone => 'Perfil e versão atualizados neste computador.';

  @override
  String get agentProfileOtherDocument =>
      'Este CPF/CNPJ já está vinculado a outro agente. Confira o documento. A comparação não transfere vínculos.';

  @override
  String get agentProfileActionSave => 'Salvar perfil';

  @override
  String get agentProfileLookupCnpjInvalid => 'Informe um CNPJ válido com 14 dígitos para consulta.';

  @override
  String get agentProfileLookupCepInvalid => 'Informe um CEP válido com 8 dígitos para consulta.';

  @override
  String agentProfileValidationMaxLength(String fieldLabel, int maxLength) {
    return '$fieldLabel deve ter no máximo $maxLength caracteres.';
  }

  @override
  String agentProfileValidationNotesMaxLength(int max) {
    return 'A observação deve ter no máximo $max caracteres.';
  }

  @override
  String get agentProfileValidationDocumentInvalid => 'CPF/CNPJ inválido.';

  @override
  String get agentProfileValidationPostalCodeInvalid => 'CEP inválido. Informe 8 dígitos.';

  @override
  String get agentProfileValidationPhoneInvalid => 'Telefone inválido.';

  @override
  String get agentProfileValidationMobileInvalid => 'Celular inválido.';

  @override
  String get agentProfileValidationEmailInvalid => 'E-mail inválido.';

  @override
  String get agentProfileValidationDocumentTypeMismatch => 'O tipo de documento não corresponde ao CPF/CNPJ informado.';

  @override
  String get agentProfileValidationDocumentTypeEnum => 'O tipo de documento deve ser cpf ou cnpj.';

  @override
  String get agentProfileValidationStateInvalid => 'A UF deve ter exatamente 2 letras.';

  @override
  String get titlePlayground => 'Playground Database';

  @override
  String get titleConfig => 'Configurações - Plug Database';

  @override
  String get modalTitleSuccess => 'Sucesso';

  @override
  String get modalTitleError => 'Erro';

  @override
  String get settingsPersistError => 'Não foi possível salvar a configuração. Tente novamente.';

  @override
  String get errorUnexpected => 'Ocorreu um erro inesperado. Tente novamente.';

  @override
  String get modalTitleAuthError => 'Erro de Autenticação';

  @override
  String get modalTitleConnectionError => 'Erro de Conexão';

  @override
  String get modalTitleConfigError => 'Erro de Configuração';

  @override
  String get modalTitleConnectionEstablished => 'Conexão Estabelecida';

  @override
  String get modalTitleDriverNotFound => 'Driver Não Encontrado';

  @override
  String get modalTitleConnectionSuccessful => 'Conexão Bem-Sucedida';

  @override
  String get modalTitleConnectionFailed => 'Falha na Conexão';

  @override
  String get modalTitleConfigSaved => 'Configuração Salva';

  @override
  String get modalTitleErrorTestingConnection => 'Erro ao Testar Conexão';

  @override
  String get modalTitleErrorVerifyingDriver => 'Erro ao Verificar Driver';

  @override
  String get modalTitleErrorSaving => 'Erro ao Salvar';

  @override
  String get modalTitleConnectionStatus => 'Status da Conexão';

  @override
  String get msgAuthenticatedSuccessfully => 'Autenticado com sucesso!';

  @override
  String get msgWebSocketConnectedSuccessfully => 'Conectado ao servidor WebSocket com sucesso!';

  @override
  String get msgDatabaseConnectionSuccessful => 'Conexão com o banco de dados estabelecida com sucesso!';

  @override
  String get msgConfigSavedSuccessfully => 'Configuração salva com sucesso!';

  @override
  String get msgConnectionSuccessful => 'sucesso';

  @override
  String get msgOdbcDriverNameRequired => 'Nome do Driver ODBC é obrigatório';

  @override
  String get msgConnectionCheckFailed =>
      'Não foi possível conectar ao banco de dados. Verifique as credenciais e configurações.';

  @override
  String get btnOk => 'OK';

  @override
  String get btnClose => 'Fechar';

  @override
  String get btnCancel => 'Cancelar';

  @override
  String get queryNoResults => 'Sem resultados';

  @override
  String get queryNoResultsMessage => 'Execute uma consulta SELECT para ver os resultados aqui.';

  @override
  String get queryTotalRecords => 'Total de registros';

  @override
  String get queryExecutionTime => 'Tempo de execução';

  @override
  String get queryAffectedRows => 'Linhas afetadas';

  @override
  String get dashboardDescription => 'Monitore o status do seu agente e conexões de banco de dados aqui.';

  @override
  String get odbcDriverNotFound =>
      'O driver ODBC configurado não foi encontrado neste computador. Revise o driver e a fonte de dados nas configurações.';

  @override
  String get odbcAuthFailed => 'Não foi possível autenticar no banco de dados. Verifique usuário, senha e permissões.';

  @override
  String get odbcServerUnreachable =>
      'Não foi possível conectar ao servidor do banco. Verifique host, porta, VPN e disponibilidade da rede.';

  @override
  String get odbcConnectionTimeout =>
      'A conexão com o banco demorou mais do que o esperado. Confirme se o servidor está acessível e tente novamente.';

  @override
  String get odbcConnectionFailed => 'Não foi possível estabelecer conexão com o banco de dados.';

  @override
  String get odbcDetailPrefix => 'Detalhe ODBC';

  @override
  String get agentProfileSaveSuccessLocal => 'Perfil guardado neste computador.';

  @override
  String get agentProfileSaveSuccessSynced => 'Perfil guardado e sincronizado com o servidor.';

  @override
  String get agentProfileHubSavePartialTitle => 'Guardado localmente';

  @override
  String agentProfileHubSavePartialMessage(String errorDetail) {
    return 'O perfil foi guardado neste computador, mas a atualização no servidor falhou. Os dados serão enviados na próxima ligação.\n\nDetalhe: $errorDetail';
  }

  @override
  String get agentProfileHubVersionConflictTitle => 'Perfil alterado no servidor';

  @override
  String agentProfileHubVersionConflictMessage(String errorDetail) {
    return 'O perfil foi guardado neste computador, mas o servidor tem uma versão mais recente.\n\nDetalhe: $errorDetail';
  }

  @override
  String agentProfileHubVersionConflictDetail(String errorDetail) {
    return '$errorDetail';
  }

  @override
  String get agentProfileActionReloadFromServer => 'Recarregar do servidor';

  @override
  String get agentProfileActionRetrySync => 'Tentar sincronizar de novo';

  @override
  String get agentProfileHubCatalogPersistFailedTitle => 'Sincronizado com aviso';

  @override
  String agentProfileHubCatalogPersistFailedMessage(String errorDetail) {
    return 'O perfil foi enviado ao servidor, mas não foi possível guardar a versão local para próximas atualizações.\n\nDetalhe: $errorDetail';
  }

  @override
  String get agentProfileReloadFromHubSuccess => 'Perfil recarregado a partir do servidor.';

  @override
  String get dashboardMetricsTitle => 'Métricas ODBC';

  @override
  String get dashboardMetricsQueries => 'Consultas executadas';

  @override
  String get dashboardMetricsSuccess => 'Sucesso';

  @override
  String get dashboardMetricsErrors => 'Erros';

  @override
  String get dashboardMetricsSuccessRate => 'Taxa de sucesso';

  @override
  String get dashboardMetricsAvgLatency => 'Latência média';

  @override
  String get dashboardMetricsMaxLatency => 'Latência máxima';

  @override
  String get dashboardMetricsTotalRows => 'Total de linhas';

  @override
  String get dashboardMetricsPeriod => 'Período';

  @override
  String get dashboardMetricsPeriod1h => 'Última 1h';

  @override
  String get dashboardMetricsPeriod24h => 'Últimas 24h';

  @override
  String get dashboardMetricsPeriodAll => 'Total';

  @override
  String get wsLogTitle => 'Mensagens WebSocket';

  @override
  String get wsLogEnabled => 'Ativado';

  @override
  String get wsLogClear => 'Limpar';

  @override
  String get wsLogNoMessages => 'Nenhuma mensagem ainda';

  @override
  String get wsLogAuthChecks => 'Verificações de auth';

  @override
  String get wsLogAllowed => 'Permitidas';

  @override
  String get wsLogDenied => 'Negadas';

  @override
  String get wsLogDenialRate => 'Taxa de negação';

  @override
  String get wsLogP95Latency => 'Latência P95 (auth)';

  @override
  String get wsLogP99Latency => 'Latência P99 (auth)';

  @override
  String get wsLogAuthMissingPermission => 'permissão ausente';

  @override
  String get wsLogAuthTokenNotFound => 'token não encontrado';

  @override
  String get wsLogAuthTokenRevoked => 'token revogado';

  @override
  String get wsLogPreserveSqlDeprecatedUses => 'Uso de preserve_sql (deprecated)';

  @override
  String get wsLogTabStream => 'Fluxo';

  @override
  String get wsLogTabSqlInvestigation => 'SQL';

  @override
  String get wsSqlInvestigationClear => 'Limpar SQL';

  @override
  String get wsSqlInvestigationEmpty => 'Nenhum evento de SQL para exibir ainda';

  @override
  String get wsSqlInvestigationKindAuth => 'Rejeição de autorização';

  @override
  String get wsSqlInvestigationKindExec => 'Erro de execução';

  @override
  String get wsSqlInvestigationRpcId => 'ID da requisição';

  @override
  String get wsSqlInvestigationInternalId => 'ID interno de execução';

  @override
  String get wsSqlInvestigationReason => 'Motivo';

  @override
  String get wsSqlInvestigationReasonCode => 'Código';

  @override
  String get wsSqlInvestigationOriginalSql => 'SQL recebida';

  @override
  String get wsSqlInvestigationEffectiveSql => 'SQL enviada ao banco';

  @override
  String get wsSqlInvestigationNotExecuted => 'Não executada no banco';

  @override
  String get wsSqlInvestigationError => 'Erro';

  @override
  String get wsSqlInvestigationExecutedInDb => 'Enviada ao servidor ODBC';

  @override
  String get wsSqlInvestigationExecution => 'Execução';

  @override
  String get wsSqlInvestigationMetaClientId => 'ID do cliente';

  @override
  String get wsSqlInvestigationMetaResource => 'Recurso';

  @override
  String get wsSqlInvestigationMetaOperation => 'Operação';

  @override
  String get wsSqlInvestigationShowMore => 'Ver mais';

  @override
  String get wsSqlInvestigationShowLess => 'Ver menos';

  @override
  String get wsSqlInvestigationCopy => 'Copiar';

  @override
  String get wsSqlInvestigationCopyTooltip => 'Copiar SQL para a área de transferência';

  @override
  String get wsSqlInvestigationClearTooltip => 'Limpar a lista de eventos de investigação SQL';

  @override
  String get wsLogClearTooltip => 'Limpar o registo de mensagens WebSocket';

  @override
  String get wsLogToggleEnabledTooltip => 'Ativar ou pausar a captura de mensagens WebSocket';

  @override
  String get mainDegradedModeTitle => 'Modo degradado ativo';

  @override
  String get mainDegradedModeDescription => 'O aplicativo está rodando com recursos limitados:';

  @override
  String get playgroundDescription => 'Escreva consultas SQL, teste a conexão e acompanhe os resultados em tempo real.';

  @override
  String get playgroundShortcutExecute => 'F5 ou Ctrl+Enter para executar';

  @override
  String get playgroundShortcutTestConnection => 'Ctrl+Shift+C para testar a conexão';

  @override
  String get playgroundShortcutClear => 'Ctrl+L para limpar o editor';

  @override
  String get queryErrorTitle => 'Erro na consulta';

  @override
  String get errorTitleValidation => 'Dados inválidos';

  @override
  String get errorTitleNetwork => 'Erro de rede';

  @override
  String get errorTitleDatabase => 'Erro no banco de dados';

  @override
  String get errorTitleServer => 'Erro no servidor';

  @override
  String get errorTitleNotFound => 'Não encontrado';

  @override
  String get formDropdownSelectPrefix => 'Selecione ';

  @override
  String get queryConnectionStatusTitle => 'Status da conexão';

  @override
  String get queryValidationEmpty => 'A query não pode estar vazia';

  @override
  String get queryValidationConnectionStringEmpty => 'A string de conexão não pode estar vazia';

  @override
  String get queryConnectionTesting => 'Testando conexão...';

  @override
  String get queryConnectionSuccess => 'Conexão estabelecida com sucesso';

  @override
  String get queryConnectionFailure => 'Falha na conexão';

  @override
  String get queryCancelledByUser => 'Query cancelada pelo usuário';

  @override
  String get queryStreamingErrorPrefix => 'Erro no streaming';

  @override
  String queryPlaygroundStreamingRowCapHint(int max) {
    return 'Exibição limitada a $max linhas no streaming (memória). A consulta no servidor foi interrompida ao atingir esse limite.';
  }

  @override
  String get queryPlaygroundHintLastRunPreserve =>
      'Última execução: SQL preservada (sem reescrita de paginação pelo agente).';

  @override
  String get queryPlaygroundHintLastRunManagedPagination =>
      'Última execução: paginação gerenciada — a SQL pode ter sido reescrita para o dialeto do banco.';

  @override
  String get queryPlaygroundHintLastRunManaged =>
      'Última execução: modo gerenciado — limites e ajustes do agente podem aplicar-se à SQL.';

  @override
  String get queryPlaygroundHintLastRunStreaming =>
      'Última execução: modo streaming — resultados recebidos em fluxo contínuo.';

  @override
  String get querySqlLabel => 'Consulta SQL';

  @override
  String get querySqlHint => 'SELECT * FROM tabela...';

  @override
  String get queryActionExecute => 'Executar';

  @override
  String get queryActionTestConnection => 'Testar conexão';

  @override
  String get queryActionClear => 'Limpar';

  @override
  String get queryActionCancel => 'Cancelar';

  @override
  String get querySqlHandlingModePreserve => 'Preservar SQL';

  @override
  String get querySqlHandlingModePreserveHint =>
      'Executa a SQL exatamente como enviada, sem reescrita de paginação gerenciada';

  @override
  String get queryStreamingMode => 'Modo streaming';

  @override
  String get queryStreamingModeHint => 'Para grandes conjuntos de dados (milhares de linhas)';

  @override
  String get queryErrorShowDetails => 'Ver detalhes';

  @override
  String get queryStreamingProgress => 'Processando';

  @override
  String get queryStreamingRows => 'linhas';

  @override
  String get queryPaginationPage => 'Página';

  @override
  String get queryPaginationPageSize => 'Linhas por página';

  @override
  String get queryPaginationPrevious => 'Anterior';

  @override
  String get queryPaginationNext => 'Próxima';

  @override
  String get queryPaginationShowing => 'Exibindo';

  @override
  String get queryResultSetLabel => 'Result set';

  @override
  String get btnRetry => 'Tentar novamente';

  @override
  String get queryExecuteUnexpectedError => 'Erro ao executar a consulta';

  @override
  String odbcDriverNotFoundTest(String driverName) {
    return 'Driver ODBC \"$driverName\" não foi encontrado. Verifique se o driver está instalado antes de testar a conexão.';
  }

  @override
  String odbcDriverNotFoundSave(String driverName) {
    return 'Driver ODBC \"$driverName\" não foi encontrado. Verifique se o driver está instalado antes de salvar a configuração.';
  }

  @override
  String get configTabGeneral => 'Geral';

  @override
  String get configTabPreferences => 'Preferências';

  @override
  String get configTabUpdatesAbout => 'Atualizações e sobre';

  @override
  String get configTabBackup => 'Cópia de segurança';

  @override
  String get configTabWebSocket => 'WebSocket';

  @override
  String get configBackupSectionTitle => 'Cópia de segurança local';

  @override
  String get configBackupIntro =>
      'Exporte ou restaure a base local do agente (configuração) e o ficheiro de definições globais. O arquivo pode conter credenciais do hub guardadas na base. Segredos que existem só no armazenamento seguro do Windows não são incluídos—pode ser necessário voltar a autenticar após restaurar.';

  @override
  String get configBackupDuplicateNote =>
      'Restaurar a mesma cópia de segurança em duas máquinas pode registar o mesmo agente duas vezes. A aplicação verifica o hub quando possível; se a verificação falhar, deve confirmar que aceita o risco.';

  @override
  String get configBackupSingleInstanceNote =>
      'Não execute duas cópias da aplicação sobre a mesma pasta de dados global.';

  @override
  String configBackupRestoreDiagnosticsHint(String fileName) {
    return 'Se a restauração falhar depois de a aplicação fechar, os detalhes ficam em $fileName na pasta de dados da aplicação.';
  }

  @override
  String get configBackupRestoreFailedNoticeTitle => 'A última restauração falhou';

  @override
  String get configBackupRestoreFailedNoticeBody =>
      'Os detalhes técnicos abaixo foram salvos quando o aplicativo fechou durante a última tentativa de restauração.';

  @override
  String get configBackupRestoreFailedDetailsHeader => 'Detalhes técnicos';

  @override
  String get configBackupRestoreFailedNoticeDismiss => 'Dispensar';

  @override
  String get configBackupButtonExport => 'Exportar cópia de segurança…';

  @override
  String get configBackupButtonRestore => 'Restaurar a partir da cópia…';

  @override
  String get configBackupExporting => 'A exportar cópia de segurança…';

  @override
  String get configBackupRestoring => 'A preparar restauração…';

  @override
  String get configBackupExportSuccessTitle => 'Cópia guardada';

  @override
  String get configBackupExportSuccessMessage => 'O ficheiro de cópia de segurança foi criado com sucesso.';

  @override
  String get configBackupRestoreDialogTitle => 'Restaurar cópia de segurança';

  @override
  String get configBackupRestoreDialogBody =>
      'Isto substitui a base local e as definições. A aplicação será fechada—volte a abri-la depois. Os ficheiros atuais são copiados para .bak antes da substituição.';

  @override
  String get configBackupRestoreDuplicateWarning =>
      'Este ID de agente parece ligado no hub. Restaurar pode duplicar uma sessão ativa a menos que a outra máquina esteja offline.';

  @override
  String get configBackupRestoreVerifyWarning =>
      'Não foi possível verificar se este agente já está ligado (rede ou sessão expirada). Confirme que nenhuma outra máquina está a usar esta mesma cópia.';

  @override
  String get configBackupRestoreInstallationMismatch =>
      'Esta cópia foi criada noutra instalação (ID de instalação diferente).';

  @override
  String get configBackupCheckboxAcknowledgeDuplicate =>
      'Confirmo que a outra sessão está offline ou aceito o risco de agente duplicado.';

  @override
  String get configBackupCheckboxAcknowledgeUncertain =>
      'Compreendo que o hub não pôde ser verificado e aceito o risco.';

  @override
  String get configBackupRestoreConfirm => 'Restaurar e sair';

  @override
  String get configBackupCancel => 'Cancelar';

  @override
  String get configBackupErrMissingManifestOrDb => 'O arquivo não contém o manifest ou a base de dados.';

  @override
  String get configBackupErrInvalidManifest => 'O manifest da cópia é inválido.';

  @override
  String get configBackupErrUnsupportedFormat => 'Este formato de cópia não é suportado.';

  @override
  String get configBackupErrDbVersion => 'Não foi possível ler a versão do esquema na base da cópia.';

  @override
  String get configBackupErrNewerBackup =>
      'Esta cópia foi criada com uma versão mais recente da aplicação. Atualize antes de restaurar.';

  @override
  String get configBackupErrInvalidEntry => 'O arquivo contém uma entrada de ficheiro inválida.';

  @override
  String get configBackupErrExportDbNotFound => 'Ficheiro da base local não encontrado.';

  @override
  String get configBackupErrExportZip => 'Falha ao criar o arquivo de cópia.';

  @override
  String get configBackupErrExportWrite => 'Não foi possível gravar o ficheiro de cópia.';

  @override
  String get configBackupErrExportGeneric => 'Erro inesperado ao exportar a cópia.';

  @override
  String get configBackupErrReadZip => 'Não foi possível ler o ficheiro de cópia.';

  @override
  String get configBackupErrStageGeneric => 'Falha ao ler o arquivo de cópia.';

  @override
  String get configBackupErrApplyMissingDb => 'Ficheiro da base preparada em falta.';

  @override
  String get configBackupErrApplyWrite => 'Não foi possível aplicar os ficheiros da cópia.';

  @override
  String get configBackupErrExportSecretsUnavailable =>
      'O armazenamento seguro não está disponível, por isso os segredos não puderam ser exportados.';

  @override
  String get configBackupErrExportSecretsEncrypt =>
      'Falha ao encriptar segredos do armazenamento seguro para exportação.';

  @override
  String get configBackupErrRestoreSecretsDecrypt =>
      'Não foi possível desencriptar segredos do armazenamento seguro da cópia.';

  @override
  String get configBackupErrRestoreSecretsApply =>
      'Não foi possível restaurar segredos do armazenamento seguro da cópia.';

  @override
  String get configBackupRestoreFailedTitle => 'Falha na restauração';

  @override
  String get configBackupExportFailedTitle => 'Falha na exportação';

  @override
  String get configBackupRestoreRestartNotice =>
      'A aplicação será fechada. Abra-a novamente para usar os dados restaurados.';

  @override
  String get configBackupRestoreOlderSchemaNote =>
      'Esta cópia usa um esquema de base de dados mais antigo. A aplicação irá migrá-lo no próximo arranque.';

  @override
  String get configBackupSecureStorageSecretsNote =>
      'Palavras-passe ODBC, segredos do hub e segredos de client token guardados no armazenamento seguro do Windows não são incluídos no ZIP de cópia de segurança por predefinição. Permanecem apenas nesta máquina, salvo se optar abaixo.';

  @override
  String get configBackupIncludeSecureStorageSecretsLabel =>
      'Incluir segredos encriptados do armazenamento seguro no ZIP de cópia';

  @override
  String get configBackupIncludeSecureStorageSecretsWarning =>
      'A cópia conterá um blob encriptado com palavras-passe ODBC, tokens do hub e segredos de client token. Qualquer pessoa com este ZIP e a aplicação Plug Agente pode desencriptá-lo. Guarde o ficheiro apenas num local de confiança.';

  @override
  String get configBackupExportSecretsNotIncludedNote =>
      'Segredos do armazenamento seguro não foram copiados—o ZIP não inclui segredos ODBC, do hub ou de client token.';

  @override
  String get configBackupExportSecretsIncludedNote =>
      'Foi incluído um blob encriptado de segredos do armazenamento seguro no ZIP de cópia.';

  @override
  String get configBackupRestoreOdbcSecretsWarning =>
      'Esta cópia não inclui segredos do armazenamento seguro. Numa máquina nova ou após restaurar, volte a introduzir as credenciais ODBC nas definições de ligação e autentique-se novamente no hub.';

  @override
  String get configBackupRestoreSecretsIncludedNote =>
      'Esta cópia inclui um blob encriptado de segredos do armazenamento seguro. Palavras-passe ODBC, tokens do hub e segredos de client token serão restaurados quando confirmar.';

  @override
  String get configLastUpdateNever => 'Nunca verificado';

  @override
  String get configUpdatesChecking => 'Verificando atualizações...';

  @override
  String get configCheckUpdatesNow => 'Verificar atualizações';

  @override
  String get configLastUpdatePrefix => 'Última verificação: ';

  @override
  String get configLastBackgroundUpdatePrefix => 'Última verificação em segundo plano: ';

  @override
  String get configLastAutomaticUpdatePrefix => 'Última verificação automática: ';

  @override
  String get configUpdatesAvailable => 'Uma nova versão está disponível. Siga as instruções para atualizar.';

  @override
  String get configUpdatesNotAvailable => 'Você já está na versão mais recente.';

  @override
  String get configUpdatesNotAvailableHint =>
      'Se você acabou de publicar uma nova versão, aguarde até 5 minutos e tente novamente.';

  @override
  String get configUpdateNotificationsToggle => 'Notificar sobre atualizações';

  @override
  String get configUpdateNotificationsDescription =>
      'Exibe avisos no aplicativo e verifica atualizações em segundo plano. Ao desativar, esses avisos e as verificações em segundo plano são ocultados, mas a instalação automática silenciosa continua ativa quando essa opção estiver ligada. A verificação manual permanece disponível.';

  @override
  String get configUpdateNotificationsEnabled => 'Notificações de atualização ativadas.';

  @override
  String get configUpdateNotificationsDisabled => 'Notificações de atualização desativadas.';

  @override
  String get configManualCheckSectionTitle => 'Verificação manual';

  @override
  String get configUseManualOnlyUpdatesLink => 'Usar apenas verificação manual';

  @override
  String get configManualOnlyUpdatesApplied => 'Modo de verificação manual ativado.';

  @override
  String get configUpdatePendingReadyNotice =>
      'Há uma atualização pronta para instalar. Reative as notificações ou use Verificar atualizações para ver os detalhes.';

  @override
  String get configUpdatePendingAwaitingConsentNotice =>
      'Há uma atualização disponível que exige sua confirmação. Reative as notificações ou use Verificar atualizações.';

  @override
  String get configAutomaticSilentUpdatesDisableNotificationsHint =>
      'A instalação automática foi desativada. Para evitar checagens em segundo plano, desative também as notificações de atualização.';

  @override
  String get configUpdateTechnicalPreferencesTitle => 'Preferências de atualização';

  @override
  String get configUpdateTechnicalNotificationsEnabled => 'Notificações de atualização';

  @override
  String get configUpdateTechnicalAutomaticSilentEnabled => 'Instalação automática silenciosa';

  @override
  String get configAutomaticSilentUpdatesToggle => 'Instalar atualizações automaticamente';

  @override
  String get configAutomaticSilentUpdatesDescription =>
      'Baixa, valida e inicia o instalador em modo silencioso. O Windows ainda pode solicitar UAC.';

  @override
  String get configAutomaticSilentUpdatesEnabled => 'Instalação automática de atualizações ativada.';

  @override
  String get configAutomaticSilentUpdatesDisabled => 'Instalação automática de atualizações desativada.';

  @override
  String get configAutomaticSilentUpdatesCheckNow => 'Tentar atualização automática agora';

  @override
  String get configAutomaticSilentUpdatesAutoApplyToggle => 'Aplicar atualizações automaticamente após o download';

  @override
  String get configAutomaticSilentUpdatesAutoApplyDescription =>
      'Quando ativado, o agente fecha e instala a atualização preparada sem aguardar confirmação no banner ou encerramento do app. O Windows ainda pode solicitar UAC durante a instalação.';

  @override
  String get configAutomaticSilentUpdatesAutoApplyEnabled => 'Aplicação automática de atualizações ativada.';

  @override
  String get configAutomaticSilentUpdatesAutoApplyDisabled =>
      'Aplicação automática de atualizações desativada. Atualizações preparadas aguardam confirmação no banner ou encerramento do app.';

  @override
  String get configAutoUpdateFeedOfficial => 'Feed: oficial';

  @override
  String get configAutoUpdateFeedCustom => 'Feed: personalizado';

  @override
  String get configAutoUpdateNotConfigured =>
      'Auto-update está indisponível porque o feed configurado é inválido. Remova AUTO_UPDATE_FEED_URL para usar o feed oficial ou informe um feed Sparkle (.xml).';

  @override
  String configAutoUpdateOfficialFeedExpected(String url) {
    return 'Feed oficial esperado: $url';
  }

  @override
  String get configAutoUpdateNotSupported => 'Auto-update não suportado neste modo de execução.';

  @override
  String get configUpdateTechnicalNoData => 'Sem dados técnicos para a verificação atual.';

  @override
  String get configUpdateTechnicalTitle => 'Detalhes técnicos';

  @override
  String get configUpdateTechnicalBackgroundTitle => 'Detalhes técnicos em segundo plano';

  @override
  String get configUpdateTechnicalAutomaticTitle => 'Detalhes técnicos da atualização automática';

  @override
  String get configUpdateTechnicalCurrentVersion => 'Versão atual';

  @override
  String get configUpdateTechnicalCheckedAt => 'Checado em';

  @override
  String get configUpdateTechnicalConfiguredFeed => 'Feed configurado';

  @override
  String get configUpdateTechnicalRequestedFeed => 'Feed consultado';

  @override
  String get configUpdateTechnicalOfficialFeedYes => 'sim';

  @override
  String get configUpdateTechnicalOfficialFeedNo => 'não';

  @override
  String get configUpdateTechnicalOfficialFeed => 'Feed oficial';

  @override
  String get configUpdateTechnicalProbeRequestUrl => 'URL do probe';

  @override
  String get configUpdateTechnicalProbeSucceeded => 'Probe HTTP bem-sucedido';

  @override
  String get configUpdateTechnicalProbeMatchesSparkle => 'Probe coincide com WinSparkle';

  @override
  String get configUpdateTechnicalCompletionSource => 'Resultado do check';

  @override
  String get configUpdateTechnicalTriggerDurationMs => 'Tempo do disparo (ms)';

  @override
  String get configUpdateTechnicalTotalDurationMs => 'Tempo total (ms)';

  @override
  String get configUpdateTechnicalFeedItemCount => 'Itens no feed';

  @override
  String get configUpdateTechnicalRemoteVersion => 'Versão remota';

  @override
  String get configUpdateTechnicalAssetName => 'Nome do asset';

  @override
  String get configUpdateTechnicalAssetUrl => 'URL do asset';

  @override
  String get configUpdateTechnicalAssetSize => 'Tamanho do asset';

  @override
  String get configUpdateTechnicalSha256 => 'SHA-256 esperado';

  @override
  String get configUpdateTechnicalActualSha256 => 'SHA-256 real';

  @override
  String get configUpdateTechnicalHashValidationStatus => 'Validação do hash';

  @override
  String get configUpdateTechnicalRolloutChannel => 'Canal de update';

  @override
  String get configUpdateTechnicalRolloutPercentage => 'Percentual de rollout';

  @override
  String get configUpdateTechnicalRolloutBucket => 'Bucket de rollout';

  @override
  String get configUpdateTechnicalRolloutEligible => 'Elegível no rollout';

  @override
  String get configUpdateTechnicalPendingVersion => 'Versão pendente';

  @override
  String get configUpdateTechnicalInstallerPath => 'Caminho do instalador';

  @override
  String get configUpdateTechnicalInstallerLogPath => 'Log do instalador';

  @override
  String get configUpdateTechnicalInstallDirectory => 'Diretório de instalação';

  @override
  String get configUpdateTechnicalUpdateDirectorySecurity => 'Segurança do diretório de updates';

  @override
  String get configUpdateTechnicalInstallDirectoryWritable => 'Diretório de instalação gravável';

  @override
  String get configUpdateTechnicalSilentStrategy => 'Estratégia silenciosa';

  @override
  String get configUpdateTechnicalLauncherPath => 'Caminho do launcher';

  @override
  String get configUpdateTechnicalLauncherStatusPath => 'Status do launcher';

  @override
  String get configUpdateTechnicalLauncherState => 'Estado do launcher';

  @override
  String get configUpdateTechnicalAppPid => 'PID do app';

  @override
  String get configUpdateTechnicalSignatureStatus => 'Status da assinatura';

  @override
  String get configUpdateTechnicalSignatureRequired => 'Assinatura obrigatória';

  @override
  String get configUpdateTechnicalCheckId => 'ID da verificação';

  @override
  String get configAutoUpdateClosingTitle => 'Atualização pronta';

  @override
  String configAutoUpdateClosingBody(int seconds) {
    return 'Plug Agente será fechado em ${seconds}s para instalar a atualização.';
  }

  @override
  String get configAutoUpdateReleaseNotesHeader => 'Novidades';

  @override
  String get configAutoUpdateReleaseNotesLink => 'Abrir no navegador';

  @override
  String get autoUpdateReadyBannerTitle => 'Atualização pronta para instalar';

  @override
  String autoUpdateReadyBannerBody(String version) {
    return 'A versão $version já foi baixada. O agente continua online; instale quando quiser para concluir a atualização.';
  }

  @override
  String get autoUpdateReadyBannerUacCancelledTitle => 'A aprovação de administrador foi cancelada';

  @override
  String autoUpdateReadyBannerUacCancelledBody(String version) {
    return 'A versão $version continua baixada. Ao instalar de novo, aprove o aviso do Windows ou tente mais tarde.';
  }

  @override
  String get autoUpdateReadyBannerInstallNow => 'Instalar agora';

  @override
  String get autoUpdateReadyBannerDefer => 'Adiar';

  @override
  String get autoUpdateReadyDialogTitle => 'Instalar atualização agora?';

  @override
  String autoUpdateReadyDialogBody(String version) {
    return 'O Plug Agente será fechado para instalar a versão $version. O agente ficará offline brevemente até reabrir. Deseja continuar?';
  }

  @override
  String get autoUpdateReadyDialogConfirm => 'Instalar e reiniciar';

  @override
  String get autoUpdateReadyDialogCancel => 'Cancelar';

  @override
  String get autoUpdateApplyFailureMessage =>
      'Não foi possível iniciar o instalador. Tente novamente ou consulte o diagnóstico de atualizações.';

  @override
  String get autoUpdateConsentBannerTitle => 'Atualização disponível — requer administrador';

  @override
  String autoUpdateConsentBannerBody(String version) {
    return 'A versão $version está disponível. Instalar exige aprovação do Controle de Conta de Usuário (UAC) do Windows, por isso a atualização automática não foi executada sem confirmação.';
  }

  @override
  String get autoUpdateConsentBannerInstall => 'Baixar e instalar';

  @override
  String get autoUpdateConsentDialogTitle => 'Instalar atualização agora?';

  @override
  String autoUpdateConsentDialogBody(String version) {
    return 'O Plug Agente vai baixar a versão $version e depois fechar para instalá-la. O Windows vai pedir aprovação de administrador (UAC) durante a instalação. Deseja continuar?';
  }

  @override
  String get autoUpdateConsentDialogConfirm => 'Baixar e instalar';

  @override
  String get configUpdateTechnicalHelperSha256 => 'SHA-256 do helper';

  @override
  String get configUpdateTechnicalHelperSignatureStatus => 'Assinatura do helper';

  @override
  String get configUpdateTechnicalFeedSignatureStatus => 'Assinatura do feed';

  @override
  String get configUpdateTechnicalFeedSignatureRequired => 'Assinatura do feed obrigatória';

  @override
  String get configUpdateTechnicalWaitForAppExitDurationMs => 'Espera pelo fechamento do app (ms)';

  @override
  String get configUpdateTechnicalNonAdminExitCode => 'Exit code sem admin';

  @override
  String get configUpdateTechnicalNonAdminDurationMs => 'Duração sem admin (ms)';

  @override
  String get configUpdateTechnicalElevatedExitCode => 'Exit code elevado';

  @override
  String get configUpdateTechnicalElevatedDurationMs => 'Duração elevada (ms)';

  @override
  String get configUpdateTechnicalElevatedRetryStarted => 'Retry elevado iniciado';

  @override
  String get configUpdateTechnicalElevatedCancelled => 'Prompt elevado cancelado';

  @override
  String get configUpdateTechnicalAutomaticFailureCount => 'Contagem de falhas automáticas';

  @override
  String get configUpdateTechnicalAutomaticCooldownUntil => 'Cooldown automático até';

  @override
  String get configUpdateTechnicalUpdaterError => 'Erro do updater';

  @override
  String get configUpdateTechnicalAppcastError => 'Erro ao ler appcast';

  @override
  String get configUpdateCompletionSourceUpdateAvailable => 'Atualização disponível';

  @override
  String get configUpdateCompletionSourceUpdateNotAvailable => 'Sem atualização disponível';

  @override
  String get configUpdateCompletionSourceUpdaterError => 'Falha retornada pelo updater';

  @override
  String get configUpdateCompletionSourceTriggerTimeout => 'Timeout ao disparar o updater';

  @override
  String get configUpdateCompletionSourceCompletionTimeout => 'Timeout aguardando retorno do updater';

  @override
  String get configUpdateCompletionSourceTriggerFailure => 'Falha ao iniciar a checagem';

  @override
  String get configUpdateCompletionSourceNotInitialized => 'Auto-update não inicializado';

  @override
  String get configUpdateCompletionSourceCircuitOpen => 'Checagens pausadas por timeouts repetidos';

  @override
  String get configUpdateCompletionSourceAutomaticDisabled => 'Instalação automática desativada';

  @override
  String get configUpdateCompletionSourceAutomaticPendingCompleted => 'Atualização automática pendente concluída';

  @override
  String get configUpdateCompletionSourceAutomaticPendingFailed => 'Atualização automática pendente não concluída';

  @override
  String get configUpdateCompletionSourceAutomaticUpdateNotAvailable => 'Sem atualização automática disponível';

  @override
  String get configUpdateCompletionSourceAutomaticValidationFailure => 'Validação da atualização automática falhou';

  @override
  String get configUpdateCompletionSourceAutomaticDownloadFailure => 'Download da atualização automática falhou';

  @override
  String get configUpdateCompletionSourceAutomaticInstallReady => 'Atualização baixada e pronta para instalar';

  @override
  String get configUpdateCompletionSourceAutomaticAwaitingUserConsent =>
      'Atualização disponível — aguardando confirmação de administrador';

  @override
  String get autoUpdateApplyOutcomeCooldown =>
      'Atualizações estão pausadas após falhas repetidas. Tente novamente mais tarde.';

  @override
  String get autoUpdateApplyOutcomeSilentDisabled =>
      'Atualizações automáticas estão desativadas. Reative em Configurações para instalar esta atualização.';

  @override
  String get autoUpdateApplyOutcomeCancelled => 'A atualização foi cancelada antes do instalador ficar pronto.';

  @override
  String get autoUpdateApplyOutcomeQuietHours =>
      'Atualizações estão pausadas durante o horário silencioso. Tente novamente fora da janela configurada.';

  @override
  String get autoUpdateApplyOutcomeNoNewVersion => 'Nenhuma nova versão disponível no momento.';

  @override
  String get autoUpdateApplyOutcomeAlreadyInProgress =>
      'Outra verificação de atualização ainda está em andamento. Tente novamente em instantes.';

  @override
  String get autoUpdateApplyOutcomePendingInProgress => 'Uma atualização anterior ainda está sendo aplicada.';

  @override
  String get autoUpdateApplyOutcomeUnknown =>
      'Não foi possível preparar o instalador. Abra os diagnósticos de atualização para detalhes.';

  @override
  String get autoUpdateApplyPhaseDownloading => 'Baixando…';

  @override
  String get autoUpdateApplyPhaseStaging => 'Preparando instalador…';

  @override
  String get autoUpdateApplyPhaseLaunching => 'Iniciando helper de atualização…';

  @override
  String get configUpdateCompletionSourceAutomaticInstallStarted => 'Instalador automático iniciado';

  @override
  String get configUpdateCompletionSourceAutomaticInstallFailure => 'Falha ao iniciar instalador automático';

  @override
  String get configUpdateCompletionSourceAutomaticCooldown => 'Atualizações automáticas pausadas';

  @override
  String get configUpdateCompletionSourceAutomaticRolloutSkipped => 'Atualização automática ignorada pelo rollout';

  @override
  String get configUpdateCompletionSourceAutomaticCancelled => 'Atualização automática cancelada';

  @override
  String get configUpdateCompletionSourceAutomaticQuietHours => 'Ignorada por janela silenciosa';

  @override
  String get configCopyUpdateDiagnostics => 'Copiar diagnóstico de update';

  @override
  String get configUpdateDiagnosticsCopied => 'Diagnóstico de update copiado.';

  @override
  String get configStartupDiagnosticsCopied => 'Diagnóstico de inicialização copiado.';

  @override
  String get configStartupDiagnosticsCopyFailed => 'Falha ao copiar diagnóstico de inicialização.';

  @override
  String get gsSectionAppearance => 'Aparência';

  @override
  String get gsToggleDarkTheme => 'Tema escuro';

  @override
  String get gsSectionSystem => 'Sistema';

  @override
  String get gsToggleStartWithWindows => 'Iniciar com o Windows';

  @override
  String get gsToggleStartMinimizedRequiresTray => 'Requer suporte à bandeja neste ambiente.';

  @override
  String get gsToggleStartWithWindowsAdminHint =>
      'Se o app não iniciar com o Windows, verifique também em Aplicativos de Inicialização do Windows.';

  @override
  String get gsToggleStartWithWindowsOpenStartupAppsHint =>
      'Confira se o Plug Agente está ativado em Inicialização do Windows. No login, o app inicia na bandeja.';

  @override
  String get gsToggleStartWithWindowsNoTrayHint =>
      'A inicialização com o Windows está ativa. Como a bandeja não está disponível nesta sessão, o app abrirá a janela no login.';

  @override
  String get gsToggleMinimizeToTray => 'Minimizar para bandeja';

  @override
  String get gsToggleCloseToTray => 'Fechar para bandeja';

  @override
  String get gsSectionUpdates => 'Atualizações';

  @override
  String get gsCheckUpdatesWithDate => 'Verificar atualizações';

  @override
  String get gsSectionAbout => 'Sobre';

  @override
  String get gsLabelVersion => 'Versão';

  @override
  String get gsLabelLicense => 'Licença';

  @override
  String get gsLicenseMit => 'MIT License';

  @override
  String get gsButtonOpenSettings => 'Abrir configurações';

  @override
  String get gsButtonRepairStartup => 'Reparar';

  @override
  String get gsStartupLaunchConfigurationReady => 'Entrada de inicialização pronta.';

  @override
  String get gsStartupLaunchConfigurationRepaired => 'Entrada de inicialização reparada.';

  @override
  String get gsStartupLaunchConfigurationNeedsRepair => 'Entrada de inicialização precisa de reparo.';

  @override
  String get gsStartupLaunchConfigurationRepairFailed => 'Não foi possível reparar a entrada de inicialização.';

  @override
  String get gsStartupLaunchConfigurationRepairedWithLegacyEntry =>
      'Inicialização ativa. Não foi possível remover uma entrada legada do instalador; pode ser necessário administrador.';

  @override
  String get gsStartupFailureUacCancelled => 'Autorização de administrador cancelada.';

  @override
  String get gsStartupFailureAccessDenied => 'Permissão de administrador necessária.';

  @override
  String get gsStartupFailureRegistryDelete => 'Não foi possível remover a entrada legada de inicialização.';

  @override
  String get gsStartupFailureRegistryWrite => 'Não foi possível gravar a entrada de inicialização.';

  @override
  String get gsStartupFailureRegistryRead => 'Não foi possível ler a entrada de inicialização.';

  @override
  String get gsStartupFailureRollbackFailed =>
      'Não foi possível salvar a preferência e o Windows não pôde ser revertido. Use Reparar para restaurar um estado consistente.';

  @override
  String get gsStartupFailureDuplicateEntryHint => 'Pode existir uma entrada antiga do instalador duplicada.';

  @override
  String get gsButtonCopyStartupDiagnostic => 'Copiar diagnóstico';

  @override
  String get gsErrorStartupToggleFailed => 'Falha ao alterar configuração de inicialização';

  @override
  String get gsErrorStartupServiceUnavailable => 'Configurações de inicialização não disponíveis neste ambiente';

  @override
  String get gsErrorStartupOpenSystemSettingsFailed => 'Falha ao abrir configurações do sistema';

  @override
  String get gsErrorSettingsPersistenceFailed => 'Falha ao salvar preferência local';

  @override
  String get gsErrorTrayUnavailable =>
      'A bandeja não está disponível nesta sessão. As preferências foram preservadas para a próxima inicialização.';

  @override
  String get gsErrorTrayBehaviorApplyFailed => 'Não foi possível aplicar o comportamento da janela para a bandeja';

  @override
  String gsErrorWithDetail(String message, String detail) {
    return '$message: $detail';
  }

  @override
  String get gsStartupEnabledSuccess => 'Inicialização com o Windows ativada';

  @override
  String get gsStartupDisabledSuccess => 'Inicialização com o Windows desativada';

  @override
  String get diagnosticsSectionTitle => 'Diagnóstico avançado';

  @override
  String get diagnosticsWarningTitle => 'Dados sensíveis nos logs';

  @override
  String get diagnosticsWarningBody =>
      'As opções abaixo podem gravar SQL ou detalhes técnicos nos logs do aplicativo. Use apenas para depuração e desative em produção quando houver dados pessoais ou segredos.';

  @override
  String get diagnosticsOdbcPaginatedSqlLogLabel => 'Log de SQL paginada (ODBC)';

  @override
  String get diagnosticsOdbcPaginatedSqlLogDescription =>
      'Quando ativado, o agente registra a SQL final após reescrita de paginação gerenciada (developer log).';

  @override
  String get diagnosticsHubReconnectSectionTitle => 'Reconexão com o hub (recuperação offline)';

  @override
  String get diagnosticsHubReconnectMaxTicksLabel => 'Máximo de falhas de reconexão do socket antes de desistir';

  @override
  String get diagnosticsHubReconnectMaxTicksHint =>
      'Somente falhas de reconexão do socket. 0 = tentar indefinidamente. As mudanças valem na próxima vez que a retentativa persistente iniciar (sem reiniciar o app).';

  @override
  String get diagnosticsHubReconnectUnreachableMaxTicksLabel => 'Máximo de falhas de hub inacessível antes de desistir';

  @override
  String get diagnosticsHubReconnectUnreachableMaxTicksHint =>
      'Quando o probe /health do hub não responde. Padrão 160 (~2h a 45s). 0 = ilimitado. As mudanças valem na próxima vez que a retentativa persistente iniciar.';

  @override
  String get diagnosticsHubReconnectIntervalLabel => 'Segundos entre tentativas (após o burst)';

  @override
  String get diagnosticsHubReconnectIntervalHint =>
      'Intervalo permitido: 5–86400. Mudanças de intervalo e orçamentos valem na próxima vez que a retentativa persistente iniciar (sem reiniciar o app).';

  @override
  String get diagnosticsHubReconnectEnvHint =>
      'Se você limpar as preferências (Usar padrões), os valores ainda podem vir de HUB_PERSISTENT_RETRY_MAX_FAILED_TICKS, HUB_PERSISTENT_UNREACHABLE_MAX_FAILED_TICKS e HUB_PERSISTENT_RETRY_INTERVAL_SECONDS no arquivo de ambiente e, em seguida, dos padrões internos.';

  @override
  String get diagnosticsHubReconnectApply => 'Aplicar ajustes de reconexão';

  @override
  String get diagnosticsHubReconnectReset => 'Usar padrões';

  @override
  String get diagnosticsHubReconnectSavedMessage => 'Ajustes de reconexão com o hub foram salvos.';

  @override
  String get diagnosticsHubReconnectInvalidMaxTicks => 'Digite um número inteiro não negativo.';

  @override
  String get diagnosticsHubReconnectInvalidInterval => 'Digite um número inteiro entre 5 e 86400.';

  @override
  String get diagnosticsHubHardReloginEnabledLabel => 'Ativar fallback de hard relogin automático';

  @override
  String get diagnosticsHubHardReloginEnabledDescription =>
      'Quando ativado, após falhas repetidas de reconexão o agente tentará logout, login com credenciais salvas e reconexão do socket.';

  @override
  String get diagnosticsHubHardReloginThresholdLabel => 'Falhas de reconexão antes do hard relogin';

  @override
  String get diagnosticsHubHardReloginThresholdHint => 'Intervalo permitido: 1-20. Valores menores escalam mais cedo.';

  @override
  String get diagnosticsHubHardReloginInvalidThreshold => 'Digite um número inteiro entre 1 e 20.';

  @override
  String get msgServerUrlRequired => 'URL do servidor é obrigatória';

  @override
  String get msgAgentIdRequired => 'ID do agente é obrigatório';

  @override
  String get msgAuthCredentialsRequired => 'Usuário e senha são obrigatórios';

  @override
  String get msgLoginRequiredBeforeConnect => 'Faça login antes de conectar ao hub';

  @override
  String get msgRpcInvalidRequest => 'Requisição inválida. Revise os dados enviados.';

  @override
  String get msgRpcMethodNotFound => 'Método não suportado por esta versão do agente.';

  @override
  String get msgRpcAuthenticationFailed => 'Falha de autenticação. Gere um novo token e tente novamente.';

  @override
  String get msgRpcUnauthorized => 'Você não tem permissão para executar esta operação.';

  @override
  String get msgRpcTimeout => 'A operação excedeu o tempo limite. Tente novamente.';

  @override
  String get msgRpcInvalidPayload => 'Falha ao processar os dados da requisição.';

  @override
  String get msgRpcNetworkError => 'Conexão com o hub foi perdida. Tente novamente.';

  @override
  String get msgRpcRateLimited => 'Muitas requisições em pouco tempo. Aguarde e tente novamente.';

  @override
  String get msgRpcAgentActionsTemporarilyUnavailable =>
      'As ações do agente estão indisponíveis no momento. Aguarde e tente novamente.';

  @override
  String get msgRpcReplayDetected => 'Requisição duplicada detectada. Gere um novo ID e tente novamente.';

  @override
  String get msgRpcSqlValidationFailed => 'Comando SQL inválido. Revise a consulta enviada.';

  @override
  String get msgRpcSqlExecutionFailed => 'Falha ao executar o comando SQL.';

  @override
  String get msgRpcConnectionPoolExhausted => 'Limite de conexões atingido. Aguarde e tente novamente.';

  @override
  String get msgRpcResultTooLarge => 'Resultado muito grande. Aplique filtros e tente novamente.';

  @override
  String get msgRpcDatabaseConnectionFailed => 'Não foi possível conectar ao banco de dados.';

  @override
  String get msgRpcInvalidDatabaseConfig => 'Configuração do banco inválida. Revise os dados de conexão.';

  @override
  String get msgRpcExecutionNotFound => 'Execução não encontrada. Pode ter sido finalizada ou nunca iniciada.';

  @override
  String get msgRpcExecutionCancelled => 'Execução cancelada pelo usuário.';

  @override
  String get msgRpcInternalError => 'Falha interna no processamento da requisição.';

  @override
  String get tabWebSocketConnection => 'Conexão WebSocket';

  @override
  String get tabClientTokenAuthorization => 'Autorização de token do cliente';

  @override
  String get tabWebSocketDiagnostics => 'Diagnóstico';

  @override
  String get wsSectionConnection => 'Conexão WebSocket';

  @override
  String get wsSectionOptionalAuth => 'Autenticação (opcional)';

  @override
  String get wsFieldServerUrl => 'URL do servidor';

  @override
  String get wsFieldAgentId => 'ID do agente';

  @override
  String get installationRecover => 'Recuperar agente existente';

  @override
  String get installationConflictTitle => 'CPF/CNPJ já cadastrado';

  @override
  String get installationConflict =>
      'Confira o CPF/CNPJ. Se digitou o número errado, cancele e corrija o perfil. Os dados foram salvos apenas neste computador.\n\nSó recupere o agente se estiver substituindo a instalação dessa mesma empresa.';

  @override
  String get installationOwner =>
      'Use o e-mail e a senha da conta proprietária. Verifique o endereço do servidor antes de continuar.';

  @override
  String get installationFind => 'Buscar agentes';

  @override
  String get installationChoose => 'Selecione o cadastro original para este banco de dados.';

  @override
  String get installationProvisionalCleanup =>
      'Após a reconexão do agente original, o servidor poderá excluir o cadastro provisório deste computador se ele estiver vazio e sem vínculos ou dependências.';

  @override
  String get installationWarningTitle => 'Confira a empresa, o CPF/CNPJ e o banco local';

  @override
  String get installationWarning =>
      'Se você escolher a empresa errada, as solicitações dos clientes dela poderão chegar a este banco. Ao recuperar o agente, a instalação anterior perderá o acesso.\n\nSe o agente estiver conectado, a recuperação será bloqueada. Em caso de dúvida, cancele.';

  @override
  String get installationConfirm => 'Confirmar recuperação';

  @override
  String get installationDone => 'Agente recuperado. Confira as autorizações locais dos clientes.';

  @override
  String get installationEmpty =>
      'Nenhum agente ativo compatível nesta conta. Confira o documento ou contate o suporte.';

  @override
  String get installationSession =>
      'Recuperação bloqueada. O agente está conectado em outro computador. Confira o CPF/CNPJ antes de desconectá-lo. Se não reconhecer a instalação, cancele e procure o suporte.';

  @override
  String get installationChanged => 'A instalação mudou. Consulte os agentes novamente antes de confirmar.';

  @override
  String get installationForbidden => 'Acesso negado. Confira a conta proprietária e a senha.';

  @override
  String get installationUnavailable => 'Este servidor não oferece recuperação de instalação. Atualize o hub.';

  @override
  String get installationStorage =>
      'Não foi possível salvar a recuperação. Confira o armazenamento seguro e retome com a mesma conta.';

  @override
  String get installationVerify =>
      'A troca ainda não foi confirmada neste computador. Retome a recuperação com a mesma conta para verificar o acesso.';

  @override
  String get installationProfile =>
      'Não foi possível validar o perfil original. Confira os dados no servidor antes de continuar.';

  @override
  String get installationConnect => 'Identidade recuperada. A conexão falhou. Confira a rede e conecte novamente.';

  @override
  String get installationConfig =>
      'A configuração está em uso ou vinculada a outro cadastro. Confira o agente e o banco selecionados.';

  @override
  String get installationDatabase => 'Configure e salve o banco local antes de recuperar o agente.';

  @override
  String get installationUrl => 'Use um endereço HTTPS válido ou um servidor local.';

  @override
  String get installationNetwork => 'Não foi possível concluir a consulta. Confira o servidor e a conexão.';

  @override
  String get wsFieldUsername => 'Usuário';

  @override
  String get wsHintServerUrl => 'https://api.example.com';

  @override
  String get wsHintAgentId => 'Gerado automaticamente (somente leitura)';

  @override
  String get wsHintUsername => 'Usuário para autenticação';

  @override
  String get wsHintPassword => 'Senha para autenticação';

  @override
  String get wsButtonAuthenticating => 'Autenticando...';

  @override
  String get wsButtonLogout => 'Logout';

  @override
  String get wsButtonLogin => 'Login';

  @override
  String get wsButtonDisconnect => 'Desconectar';

  @override
  String get wsButtonConnect => 'Conectar';

  @override
  String get wsButtonSaveConfig => 'Salvar configuração';

  @override
  String get wsSectionOutboundCompression => 'Compressão de envio (agente → hub)';

  @override
  String get wsFieldOutboundCompressionMode => 'Modo';

  @override
  String get wsOutboundCompressionOff => 'Desligado';

  @override
  String get wsOutboundCompressionGzip => 'Sempre GZIP';

  @override
  String get wsOutboundCompressionAuto => 'Automático';

  @override
  String get wsOutboundCompressionDescription =>
      'Automático: acima do limite negociado, o agente comprime com GZIP apenas se o resultado for menor que o JSON em UTF-8 (evita CPU e tráfego em dados pouco compressíveis).';

  @override
  String get wsSectionClientTokenPolicy => 'Política de client token (RPC)';

  @override
  String get wsFieldClientTokenPolicyIntrospection => 'Permitir introspecção client_token.getPolicy';

  @override
  String get wsClientTokenPolicyIntrospectionDescription =>
      'Desligado: o hub não pode chamar client_token.getPolicy para ler metadados de permissões; a autorização SQL com client_token não é afetada.';

  @override
  String get wsSectionPayloadSigning => 'Assinatura de PayloadFrame';

  @override
  String get wsPayloadSigningStatusOk => 'Assinatura de payload pronta';

  @override
  String get wsPayloadSigningStatusWarning => 'Assinatura de payload requer atenção';

  @override
  String get wsPayloadSigningStatusError => 'Configuração de assinatura incompleta';

  @override
  String get wsPayloadSigningMetaSigner => 'Assinador';

  @override
  String get wsPayloadSigningMetaActiveKey => 'Chave ativa';

  @override
  String get wsPayloadSigningMetaKeys => 'Chaves';

  @override
  String get wsPayloadSigningMetaSource => 'Origem';

  @override
  String get wsPayloadSigningMetaRotation => 'Rotação';

  @override
  String get wsPayloadSigningSignerConfigured => 'configurado';

  @override
  String get wsPayloadSigningSignerMissing => 'ausente';

  @override
  String get wsPayloadSigningActiveKeyNone => 'não selecionada';

  @override
  String get wsPayloadSigningRotationReady => 'pronta';

  @override
  String get wsPayloadSigningRotationSingleKey => 'chave única';

  @override
  String get wsPayloadSigningSourceNone => 'não configurado';

  @override
  String get wsPayloadSigningSourceEnvironment => 'ambiente';

  @override
  String get wsPayloadSigningSourceSecureStorage => 'armazenamento seguro';

  @override
  String get wsPayloadSigningSourceEnvironmentAndSecureStorage => 'ambiente + armazenamento seguro';

  @override
  String get wsPayloadSigningToggleOutgoing => 'Assinar quadros de saída';

  @override
  String get wsPayloadSigningToggleIncoming => 'Exigir quadros recebidos assinados';

  @override
  String get wsPayloadSigningHelp =>
      'Chaves são lidas do secure storage e das variáveis PAYLOAD_SIGNING_*. Mantenha a exigência de assinaturas recebidas desligada até que o hub confirme assinar os quadros.';

  @override
  String get wsPayloadSigningIssueEnabledWithoutKey =>
      'Assinatura de PayloadFrame de saída está habilitada, mas nenhuma chave de assinatura ativa está configurada.';

  @override
  String get wsPayloadSigningIssueIncomingRequiredWithoutKey =>
      'Assinaturas de PayloadFrame recebidas são exigidas, mas o agente não consegue verificar quadros sem uma chave.';

  @override
  String get wsPayloadSigningIssueActiveKeyMissing =>
      'Existem chaves de assinatura, mas nenhuma chave ativa foi selecionada.';

  @override
  String get wsPayloadSigningIssueActiveKeyNotFound =>
      'A chave ativa selecionada não está presente no conjunto de chaves configurado.';

  @override
  String get wsPayloadSigningIssueSecureStorageUnavailable =>
      'Chaves de assinatura estão configuradas, mas o armazenamento seguro não está disponível neste ambiente.';

  @override
  String get wsPayloadSigningIssueRotationSingleKey =>
      'Apenas uma chave de assinatura está configurada. Adicione uma segunda chave antes de rotacionar identificadores em produção.';

  @override
  String get wsPayloadSigningIssueConfigNotRegistered =>
      'Configuração de assinatura de payload não registrada na inicialização do app.';

  @override
  String wsPayloadSigningIssueGenericWarning(String code) {
    return 'Aviso de configuração de assinatura: $code.';
  }

  @override
  String get dbSectionTitle => 'Configuração do banco de dados';

  @override
  String get dbFieldDatabaseDriver => 'Driver do banco de dados';

  @override
  String get dbFieldOdbcDriverName => 'Nome do driver ODBC';

  @override
  String get dbFieldHost => 'Host';

  @override
  String get dbHintHost => 'localhost';

  @override
  String get dbFieldPort => 'Porta';

  @override
  String get dbHintPort => '1433';

  @override
  String get dbFieldDatabaseName => 'Nome do banco de dados';

  @override
  String get dbHintDatabaseName => 'Nome da base';

  @override
  String get dbFieldUsername => 'Usuário';

  @override
  String get dbHintUsername => 'Usuário';

  @override
  String get dbHintPassword => 'Senha';

  @override
  String get dbButtonTestConnection => 'Testar conexão com banco';

  @override
  String get dbTabDatabase => 'Banco de dados';

  @override
  String get dbGuardTab => 'SQL protegido';

  @override
  String get dbGuardIntro =>
      'As opções são salvas por tipo de banco. Após alterar, reconecte ao hub. Confirme a compatibilidade da conexão pelo teste.';

  @override
  String get dbGuardDescribe => 'Descrever consulta · sql.describeQuery';

  @override
  String get dbGuardRead => 'Somente leitura · read_only';

  @override
  String get dbGuardDescription => 'Mostra os nomes e tipos das colunas sem executar a consulta.';

  @override
  String get dbGuardReadDescription =>
      'Confere o modo ou as permissões de leitura antes e depois da consulta. Encerra a transação com rollback.';

  @override
  String dbGuardSupported(String engine) {
    return 'Compatível com $engine';
  }

  @override
  String dbGuardUnsupported(String engine) {
    return 'Selecione um banco compatível ($engine).';
  }

  @override
  String get dbGuardNoSelection => 'Selecione e salve um banco de dados.';

  @override
  String get dbGuardTestHelp =>
      'Teste local com a sessão negociada do hub. Use uma tabela de teste autorizada para SELECT. O token é limpo após o teste.';

  @override
  String get dbGuardTable => 'Tabela de teste (esquema.tabela)';

  @override
  String get dbGuardToken => 'Token local do cliente';

  @override
  String get dbGuardRunDescribe => 'Testar descrição';

  @override
  String get dbGuardRunRead => 'Testar leitura';

  @override
  String dbGuardColumns(int count) {
    return 'Descrição confirmada. Colunas encontradas: $count.';
  }

  @override
  String get dbGuardReadOk => 'Leitura protegida confirmada. Rollback concluído.';

  @override
  String get dbGuardEmpty => 'Tabela sem linhas visíveis.';

  @override
  String get dbGuardSaveError => 'Não foi possível salvar a opção. Confira as permissões da pasta de configurações.';

  @override
  String get dbGuardRestoreError => 'Não foi possível restaurar a opção. Confira as configurações antes de reconectar.';

  @override
  String get dbGuardConfigError => 'Salve a conexão selecionada e confirme que é a conexão ativa antes de testar.';

  @override
  String get dbGuardSessionError =>
      'Recurso não negociado. Reconecte este agente ao hub e confira se o servidor oferece suporte.';

  @override
  String get dbGuardInputError =>
      'Informe o token local e uma tabela no formato esquema.tabela, sem aspas ou comandos SQL.';

  @override
  String get dbGuardFailed =>
      'Teste não confirmado. Verifique o token, a permissão de SELECT na tabela, o driver e o acesso aos metadados do banco.';

  @override
  String get dbGuardAccount => 'Conta exclusiva de leitura';

  @override
  String get dbGuardAccountHelp =>
      'Use uma conta diferente da principal, com SELECT direto na tabela local, sem escrita nem administração. As credenciais ficam no cofre deste computador.';

  @override
  String get dbGuardUser => 'Usuário de leitura';

  @override
  String get dbGuardPassword => 'Senha de leitura';

  @override
  String get dbGuardSaveAccount => 'Salvar conta';

  @override
  String get dbGuardRemove => 'Remover conta';

  @override
  String get dbGuardSaved => 'Conta salva. Teste a leitura para verificar as permissões.';

  @override
  String get dbGuardRemoved => 'Conta removida. A leitura protegida requer outra conta.';

  @override
  String get dbGuardReaderError =>
      'Confira a conta exclusiva e a senha. Não use a conta principal, contas administrativas, ponto e vírgula ou chaves.';

  @override
  String get dbGuardAnywhere =>
      'SQL Anywhere exige a identificação DBA.se7e_source_identity. A descrição usa sa_describe_query. A leitura exige SELECT direto e identificadores entre aspas habilitados.';

  @override
  String get dbGuardPg =>
      'Requer o driver psqlODBC Unicode. Ative a opção e reconecte ao hub para testar a descrição no PostgreSQL.';

  @override
  String get dbGuardRestrictedError =>
      'Confira a conta de leitura, o SELECT direto, os papéis herdados e a identificação do banco. Use uma tabela local sem colunas calculadas e um token autorizado.';

  @override
  String dbGuardConditional(String engine) {
    return 'Disponibilidade sujeita ao teste em $engine';
  }

  @override
  String get dbGuardChanged => 'Opção salva. Reconecte ao hub para atualizar os recursos da sessão.';

  @override
  String get dbTabAdvanced => 'Avançado';

  @override
  String get odbcErrorPoolRange => 'Tamanho do pool deve ser entre 1 e 20';

  @override
  String get odbcErrorLoginTimeoutRange => 'Login timeout deve ser entre 1 e 120 segundos';

  @override
  String get odbcErrorBufferRange => 'Buffer de resultados deve ser entre 8 e 256 MB';

  @override
  String get odbcErrorChunkRange => 'Chunk do streaming deve ser entre 64 e 8192 KB';

  @override
  String get odbcErrorSaveFailed => 'Falha ao salvar configurações avançadas. Tente novamente.';

  @override
  String get odbcErrorLoadFailed => 'Falha ao carregar configurações avançadas.';

  @override
  String get odbcSuccessAppliedNow =>
      'As configurações de pool, timeout e streaming foram salvas e aplicadas para novas conexões.';

  @override
  String get odbcSuccessAppliedGradually =>
      'As configurações de pool, timeout e streaming foram salvas. As novas opções serão aplicadas gradualmente em novas conexões.';

  @override
  String get odbcModalTitleSaved => 'Configurações salvas';

  @override
  String get odbcSectionTitle => 'Pool de conexões e timeouts';

  @override
  String get odbcBlockPool => 'Pool de conexões';

  @override
  String get odbcBlockPoolDescription =>
      'Múltiplas conexões são reutilizadas automaticamente. Melhora performance em cenários de alta concorrência.';

  @override
  String get odbcFieldPoolSize => 'Tamanho máximo do pool';

  @override
  String get odbcHintPoolSize => '8';

  @override
  String get odbcTextPoolSizeLimiterHelp =>
      'Este valor também limita conexões ODBC diretas simultâneas (streaming e fallback de batch via DirectOdbcConnectionLimiter).';

  @override
  String get odbcTextPoolRuntimeDiagnosticsTitle => 'Diagnóstico do pool em runtime (somente leitura):';

  @override
  String odbcTextPoolEffectiveStrategy(String strategy) {
    return 'Estratégia efetiva: $strategy';
  }

  @override
  String get odbcTextPoolAdaptiveModeEnabled => 'Pool adaptativo experimental: habilitado';

  @override
  String get odbcTextPoolAdaptiveModeDisabled => 'Pool adaptativo experimental: desabilitado';

  @override
  String get odbcTextPoolNativeEligibleYes => 'Pool nativo elegível para o driver atual: sim';

  @override
  String get odbcTextPoolNativeEligibleNo => 'Pool nativo elegível para o driver atual: não';

  @override
  String get odbcTextPoolNativeCircuitOpen => 'Circuit breaker nativo aberto; fallback para lease ativo.';

  @override
  String odbcTextPoolNativeSkipReason(String reason) {
    return 'Motivo de skip nativo: $reason';
  }

  @override
  String get odbcBlockTimeouts => 'Timeouts';

  @override
  String get odbcFieldLoginTimeout => 'Login timeout (segundos)';

  @override
  String get odbcHintLoginTimeout => '30';

  @override
  String get odbcFieldResultBuffer => 'Buffer de resultados (MB)';

  @override
  String get odbcHintResultBuffer => '32';

  @override
  String get odbcTextResultBufferHelp =>
      'Tamanho máximo do buffer em memória para resultados de queries. Aumentar pode melhorar performance em queries grandes.';

  @override
  String get odbcBlockStreaming => 'Streaming';

  @override
  String get odbcFieldChunkSize => 'Tamanho do chunk (KB)';

  @override
  String get odbcHintChunkSize => '1024';

  @override
  String get odbcTextStreamingHelp =>
      'Controla o tamanho dos chunks enviados para a UI durante queries em streaming. Valores maiores reduzem eventos de atualização e podem melhorar throughput.';

  @override
  String get odbcTextQuickRecommendation => 'Recomendação rápida:';

  @override
  String get odbcTextQuickRecommendationItems =>
      '• 256-512 KB: feedback visual mais frequente\n• 1024 KB: equilíbrio geral (padrão)\n• 2048-4096 KB: maior throughput em datasets grandes';

  @override
  String get odbcTextChunkWarning => 'Se houver travamentos de UI ou uso alto de memória, reduza o chunk.';

  @override
  String get odbcButtonRestoreDefault => 'Restaurar padrão';

  @override
  String get odbcButtonSaveAdvanced => 'Salvar configurações avançadas';

  @override
  String get ctSectionTitle => 'Autorização de token do cliente';

  @override
  String get ctFieldClientId => 'Client ID (gerado automaticamente)';

  @override
  String get ctFieldAgentIdOptional => 'Agent ID (opcional)';

  @override
  String get ctFieldName => 'Nome (opcional)';

  @override
  String get ctHintName => 'Ex: Cliente XYZ — Produção';

  @override
  String get ctFieldPayloadJsonOptional => 'Payload JSON (opcional)';

  @override
  String get ctHintClientId => 'Gerado automaticamente';

  @override
  String get ctHintAgentId => 'Identificador deste agente';

  @override
  String get ctAgentIdFaithfulHelp => 'Obrigatório para entrada fiel. Use o identificador deste agente.';

  @override
  String get ctHintPayloadJson => 'Objeto JSON. Para entrada fiel, inclua os escopos agent_actions.';

  @override
  String get ctButtonIncludeFaithfulIoScopes => 'Incluir escopos de entrada fiel';

  @override
  String get ctButtonFormatPayloadJson => 'Formatar JSON';

  @override
  String get ctFlagAllTables => 'all_tables';

  @override
  String get ctFlagAllViews => 'all_views';

  @override
  String get ctFlagAllPermissions => 'all_permissions';

  @override
  String get ctSectionRulesByResource => 'Regras por recurso';

  @override
  String get ctRuleTitlePrefix => 'Regra';

  @override
  String get ctButtonAddRule => 'Adicionar regra';

  @override
  String get ctButtonCreateToken => 'Criar token';

  @override
  String get ctButtonNewToken => 'Novo token';

  @override
  String get ctButtonRefreshList => 'Atualizar lista';

  @override
  String get ctButtonAutoRefreshOn => 'Atualizar após salvar: ligado';

  @override
  String get ctButtonAutoRefreshOff => 'Atualizar após salvar: desligado';

  @override
  String get ctButtonViewDetails => 'Ver detalhes';

  @override
  String get ctButtonCopyClientToken => 'Copiar token';

  @override
  String get ctTooltipCopyClientToken => 'Copiar token do cliente';

  @override
  String get ctInfoClientTokenCopied => 'Token do cliente copiado';

  @override
  String get ctInfoClientTokenCopyFailed => 'Não foi possível copiar o token. Tente novamente.';

  @override
  String get ctInfoClientTokenLoadFailed => 'Nao foi possivel carregar o segredo deste token';

  @override
  String get ctInfoClientTokenUnavailable =>
      'Token indisponivel para este registro. Gere um novo token para copiar o valor secreto.';

  @override
  String get ctButtonEdit => 'Editar';

  @override
  String get ctButtonClearFilters => 'Limpar filtros';

  @override
  String get ctSectionRegisteredTokens => 'Tokens cadastrados';

  @override
  String get ctMsgNoTokenFound => 'Nenhum token encontrado.';

  @override
  String get ctMsgNoTokenMatchFilter => 'Nenhum token corresponde aos filtros aplicados.';

  @override
  String get ctFilterClientId => 'Filtrar por Client ID';

  @override
  String get ctFilterStatus => 'Filtrar por status';

  @override
  String get ctFilterSort => 'Ordenar por';

  @override
  String get ctFilterStatusAll => 'Todos';

  @override
  String get ctFilterStatusActive => 'Ativos';

  @override
  String get ctFilterStatusRevoked => 'Revogados';

  @override
  String get ctSortNewest => 'Mais novos';

  @override
  String get ctSortOldest => 'Mais antigos';

  @override
  String get ctSortClientAsc => 'Client A-Z';

  @override
  String get ctSortClientDesc => 'Client Z-A';

  @override
  String get ctMsgTokenCreatedCopyNow => 'Token criado com sucesso (copie e guarde agora):';

  @override
  String get ctLabelClient => 'Client';

  @override
  String get ctLabelId => 'ID';

  @override
  String get ctLabelAgent => 'Agent';

  @override
  String get ctLabelCreatedAt => 'Criado em';

  @override
  String get ctLabelStatus => 'Status';

  @override
  String get ctLabelScope => 'Escopo';

  @override
  String get ctLabelRules => 'Regras';

  @override
  String get ctLabelPayload => 'Payload';

  @override
  String get ctScopeAllPermissions => 'Todas as permissões';

  @override
  String get ctScopeAllSqlPermissions => 'Acesso SQL total';

  @override
  String get ctRuntimeRestrictionsActive => 'Restrições em vigor';

  @override
  String get ctRuntimeRestrictionsNone => 'Nenhuma';

  @override
  String get ctLabelSqlPermissions => 'Permissões SQL';

  @override
  String get ctLabelRuntimeRestrictions => 'Restrições em tempo de execução';

  @override
  String get ctLabelDatabaseRestriction => 'Banco restrito';

  @override
  String get ctLabelAgentActionAuthorization => 'Ações remotas';

  @override
  String get ctAgentActionScopes => 'Escopos configurados';

  @override
  String get ctAgentActionAllowlist => 'Lista de ações específica';

  @override
  String get ctAgentActionAllowlistAny => 'Qualquer ação dentro dos escopos';

  @override
  String get ctPayloadRestrictionsHint => 'O payload contém restrições que prevalecem sobre o acesso SQL global.';

  @override
  String get ctLabelPayloadAdvanced => 'Payload avançado';

  @override
  String get ctScopeRestricted => 'Permissões restritas';

  @override
  String get ctScopeTables => 'Tabelas';

  @override
  String get ctScopeViews => 'Views';

  @override
  String get ctScopeNotInformed => 'não informado pela API';

  @override
  String get ctNoRulesConfigured => 'Nenhuma regra específica configurada';

  @override
  String get ctStatusRevoked => 'revogado';

  @override
  String get ctStatusActive => 'ativo';

  @override
  String get ctButtonRevoked => 'Revogado';

  @override
  String get ctButtonRevoke => 'Revogar';

  @override
  String get ctButtonDelete => 'Excluir';

  @override
  String get ctConfirmRevokeTitle => 'Revogar token';

  @override
  String get ctConfirmRevokeMessage =>
      'Tem certeza que deseja revogar este token? O token deixará de funcionar imediatamente.';

  @override
  String get ctConfirmDeleteTitle => 'Excluir token';

  @override
  String get ctConfirmDeleteMessage => 'Tem certeza que deseja excluir este token? Esta ação não pode ser desfeita.';

  @override
  String get ctErrorRuleOrAllPermissionsRequired => 'Adicione ao menos uma regra valida ou marque all_permissions.';

  @override
  String get ctErrorRuleOrGlobalPermissionsRequired =>
      'Adicione ao menos uma regra valida quando o escopo global estiver desligado.';

  @override
  String get ctErrorGlobalPermissionRequired =>
      'Selecione ao menos uma permissao global quando all_tables ou all_views estiver ativo.';

  @override
  String get ctErrorPayloadMustBeJsonObject => 'Payload deve ser um objeto JSON valido.';

  @override
  String get ctErrorPayloadInvalidJson => 'Payload JSON invalido.';

  @override
  String get ctErrorPayloadDatabaseMustBeString => 'payload.database deve ser uma string.';

  @override
  String get ctErrorPayloadDatabaseCannotBeEmpty => 'payload.database nao pode ficar vazio.';

  @override
  String get ctErrorPayloadRuntimeRestrictionsInvalid =>
      'As restricoes de runtime devem usar strings ou listas de strings.';

  @override
  String get ctPermissionRead => 'Read';

  @override
  String get ctPermissionInsert => 'Insert';

  @override
  String get ctPermissionUpdate => 'Update';

  @override
  String get ctPermissionDelete => 'Delete';

  @override
  String get ctRuleTypeTable => 'Tabela';

  @override
  String get ctRuleTypeView => 'View';

  @override
  String get ctRuleTypeUnknown => 'Desconhecido';

  @override
  String get ctRuleEffectAllow => 'Permitir';

  @override
  String get ctRuleEffectDeny => 'Negar';

  @override
  String get ctDialogDismissCreateToken => 'Dispensar dialogo de criacao de token';

  @override
  String get ctDialogDismissRule => 'Dispensar dialogo de regra';

  @override
  String get ctPermissionDdl => 'DDL';

  @override
  String get ctGlobalScopeRulesDisabled =>
      'O escopo global esta ativo. As regras por recurso ficam ocultas e serao removidas ao salvar este token.';

  @override
  String get ctGridColumnType => 'Tipo';

  @override
  String get ctGridColumnResource => 'Recurso';

  @override
  String get ctGridColumnEffect => 'Efeito';

  @override
  String get ctGridColumnPermissions => 'Permissões';

  @override
  String get ctGridColumnActions => 'Ações';

  @override
  String get ctNoRulesAdded => 'Nenhuma regra adicionada. Clique em \"Adicionar regra\".';

  @override
  String get ctDialogAddRuleTitle => 'Adicionar regra';

  @override
  String get ctDialogCreateTokenTitle => 'Criar token do cliente';

  @override
  String get ctDialogEditTokenTitle => 'Editar token do cliente';

  @override
  String get ctButtonSaveTokenChanges => 'Salvar alterações';

  @override
  String get ctDialogEditRuleTitle => 'Editar regra';

  @override
  String get ctDialogSaveRule => 'Salvar regra';

  @override
  String get ctEditUpdatesTokenHint =>
      'Alterações apenas nos metadados mantêm o token. Mudanças nas regras de acesso, incluindo permissões e restrições no payload, rotacionam o token.';

  @override
  String get ctEditPolicyChangedHint => 'Salvar ira rotacionar o token porque as regras de acesso mudaram.';

  @override
  String get ctEditMetadataOnlyHint => 'Regras de acesso inalteradas. O token atual sera mantido.';

  @override
  String get ctEditNoChangesHint => 'Nenhuma alteracao para salvar.';

  @override
  String get ctMsgTokenRotated => 'Token rotacionado. Copie o novo valor antes de fechar.';

  @override
  String get ctMsgTokenMetadataUpdated => 'Metadados do token atualizados. O valor do token foi mantido.';

  @override
  String get ctMsgTokenNoChanges => 'Nenhuma alteracao detectada. O token nao foi modificado.';

  @override
  String get ctButtonCopyToken => 'Copiar token';

  @override
  String get ctDialogTokenDetailsTitle => 'Detalhes do token';

  @override
  String get ctRuleNoPermission => 'Sem permissões';

  @override
  String get ctTooltipEditRule => 'Editar regra';

  @override
  String get ctTooltipDeleteRule => 'Excluir regra';

  @override
  String get ctTooltipEditToken => 'Editar token';

  @override
  String get ctErrorRuleResourceRequired => 'Informe ao menos um recurso (schema.nome).';

  @override
  String get ctErrorRulePermissionRequired => 'Selecione ao menos uma permissão para a regra.';

  @override
  String ctErrorRuleResourceInvalidChars(String resource) {
    return 'Nome de recurso inválido: \"$resource\". Use apenas letras, números, underscores e um ponto opcional (schema.nome).';
  }

  @override
  String ctRuleWarnDuplicates(String resources) {
    return 'As regras a seguir já existem e serão substituídas: $resources. Confirme para continuar.';
  }

  @override
  String get ctDialogConfirmReplace => 'Confirmar substituição';

  @override
  String get ctRuleImportFile => 'Importar .txt';

  @override
  String get ctButtonExportRules => 'Exportar regras';

  @override
  String get ctButtonImportRules => 'Importar regras';

  @override
  String get ctExportRulesDefaultFileName => 'regras_token.txt';

  @override
  String ctImportRulesErrorInvalidFormat(int line, String content) {
    return 'Linha $line: \"$content\" — formato inválido. Cada linha deve estar no padrão completo: recurso;tipo;efeito;permissões (ex: dbo.clientes;table;allow;read).';
  }

  @override
  String get ctImportRulesErrorEmpty => 'O arquivo está vazio ou não contém regras válidas.';

  @override
  String get ctImportRulesErrorReadFailed => 'Não foi possível ler o arquivo selecionado.';

  @override
  String get ctImportRulesErrorFileTooLarge => 'O arquivo excede o tamanho máximo permitido (512 KB).';

  @override
  String get ctExportRulesError => 'Não foi possível exportar as regras para o arquivo selecionado.';

  @override
  String ctImportRulesSuccess(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count regras importadas com sucesso.',
      one: '1 regra importada com sucesso.',
    );
    return '$_temp0';
  }

  @override
  String ctRuleImportSuccess(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count regras importadas com sucesso.',
      one: '1 regra importada com sucesso.',
    );
    return '$_temp0';
  }

  @override
  String get ctRuleImportErrorEmpty => 'O arquivo está vazio.';

  @override
  String get ctRuleImportErrorNoValidLines => 'Nenhuma linha válida encontrada no arquivo.';

  @override
  String get ctRuleImportErrorFileTooLarge => 'O arquivo excede o tamanho máximo permitido (512 KB).';

  @override
  String ctRuleImportErrorLineInvalid(int line, String content) {
    return 'Linha $line: \"$content\" — formato inválido. Use schema.nome ou schema.nome;table;allow;read.';
  }

  @override
  String get ctRuleFieldType => 'Tipo';

  @override
  String get ctRuleFieldEffect => 'Efeito';

  @override
  String get ctRuleFieldResource => 'Recurso (schema.nome)';

  @override
  String get ctRuleHintResource => 'dbo.clientes; dbo.pedidos';

  @override
  String get ctLabelPayloadColon => 'Payload:';

  @override
  String get ctLabelRulesColon => 'Regras:';

  @override
  String get ctRuleFieldEffectColon => 'Efeito:';

  @override
  String get ctGridColumnPermissionsColon => 'Permissões:';

  @override
  String get connectionStatusHubConnected => 'Hub: Conectado';

  @override
  String get connectionStatusHubConnecting => 'Hub: Conectando...';

  @override
  String get connectionStatusHubReconnecting => 'Hub: Reconectando...';

  @override
  String get connectionStatusHubReconnectingSigningIn => 'Hub: A iniciar sessão novamente...';

  @override
  String get connectionStatusHubReconnectingSocket => 'Hub: A restabelecer ligação...';

  @override
  String get connectionStatusHubReconnectingWaitingHub => 'Hub: A aguardar o servidor...';

  @override
  String get connectionStatusHubReconnectingNegotiationTimedOut => 'Hub: Negociação de protocolo parada; a repetir...';

  @override
  String get connectionStatusSessionAuthenticated => 'Sessão: autenticado';

  @override
  String get connectionStatusSessionUnauthenticated => 'Sessão: sem autenticação';

  @override
  String get connectionStatusSessionError => 'Sessão: erro';

  @override
  String get hubSessionExpiredSignInAgain => 'A sessão com o hub expirou. Inicie sessão novamente.';

  @override
  String get wsSubtitleSessionWaitingForHub => 'Sessão ativa; a aguardar a ligação ao hub.';

  @override
  String get diagnosticsHubRecoverySnapshotTitle => 'Recuperação do hub (em tempo real)';

  @override
  String get diagnosticsHubRecoveryRecoveryId => 'recovery_id';

  @override
  String get diagnosticsHubRecoveryConnectionStatus => 'connection_status';

  @override
  String get diagnosticsHubRecoveryUiHint => 'ui_hint';

  @override
  String get diagnosticsHubRecoveryConsecutiveFailures => 'consecutive_failures';

  @override
  String get diagnosticsHubRecoveryPersistentTick => 'persistent_tick_count';

  @override
  String get diagnosticsHubRecoveryPersistentFailures => 'persistent_failure_count';

  @override
  String get diagnosticsHubRecoveryPersistentUnreachableFailures => 'persistent_unreachable_failure_count';

  @override
  String get diagnosticsHubRecoveryHardReloginAttempted => 'hard_relogin_attempted_in_cycle';

  @override
  String get diagnosticsHubRecoveryLastError => 'last_error';

  @override
  String get diagnosticsHubRecoveryCopyAll => 'Copiar tudo';

  @override
  String get diagnosticsHubRecoveryCopiedToast => 'Diagnóstico de recuperação do hub copiado.';

  @override
  String get connectionStatusHubError => 'Hub: Erro de conexão';

  @override
  String get connectionStatusHubDisconnected => 'Hub: Desconectado';

  @override
  String get msgHubPersistentRetryExhausted =>
      'Não foi possível alcançar o hub após várias tentativas. Verifique a URL do servidor, a rede e o login e toque em Conectar.';

  @override
  String get connectionStatusDatabaseConnected => 'BD: Conectado';

  @override
  String get connectionStatusDatabaseDisconnected => 'BD: Desconectado';

  @override
  String get connectionStatusDatabaseTooltip =>
      'Última verificação ODBC bem-sucedida (teste de conexão ou consulta). Não indica uma sessão permanente com o banco.';

  @override
  String get formHintCep => '00.000-000';

  @override
  String get formHintPhone => '(00) 0000-0000';

  @override
  String get formHintMobile => '(00) 00000-0000';

  @override
  String get formHintDocument => '000.000.000-00 ou 00.000.000/0000-00';

  @override
  String get formHintState => 'SP';

  @override
  String get formValidationEmailInvalid => 'E-mail inválido';

  @override
  String get formValidationUrlHttpHttps => 'Informe uma URL com http:// ou https://';

  @override
  String get formValidationCepDigits => 'CEP deve ter 8 dígitos';

  @override
  String get formValidationPhoneDigits => 'Telefone deve ter 10 dígitos (DDD + número)';

  @override
  String get formValidationMobileDigits => 'Celular deve ter 11 dígitos';

  @override
  String get formValidationMobileNineAfterDdd => 'Celular deve começar com 9 após o DDD';

  @override
  String get formValidationDocumentDigits => 'CPF (11) ou CNPJ (14) dígitos';

  @override
  String get formValidationStateLetters => 'UF com 2 letras';

  @override
  String get formFieldLabelPassword => 'Senha';

  @override
  String get formPasswordDefaultHint => 'Digite a senha';

  @override
  String get formPasswordShow => 'Mostrar senha';

  @override
  String get formPasswordHide => 'Ocultar senha';

  @override
  String get buttonLoadingSemanticsSuffix => ', carregando';

  @override
  String formPasswordRequired(String fieldLabel) {
    return '$fieldLabel é obrigatória.';
  }

  @override
  String get formNumericInvalidValue => 'Valor inválido';

  @override
  String formNumericMinValue(int min) {
    return 'Valor mínimo: $min';
  }

  @override
  String formNumericMaxValue(int max) {
    return 'Valor máximo: $max';
  }

  @override
  String get legacyDatabaseMigrationFailedTitle => 'Falha na migração do banco de dados legado';

  @override
  String get bootstrapFailureTitle => 'Falha na inicialização';

  @override
  String get bootstrapFailureButtonClose => 'Fechar aplicativo';

  @override
  String get bootstrapFailureTechnicalDetails => 'Detalhes técnicos:';

  @override
  String get bootstrapFailureStorageMessage =>
      'Não foi possível iniciar porque o aplicativo não conseguiu acessar um diretório global de configuração.\n\nExecute o Plug Agente como administrador ou ajuste as permissões de escrita em ProgramData/Public Documents.';

  @override
  String get bootstrapFailureGenericMessage =>
      'Ocorreu uma falha durante a inicialização do aplicativo. Feche e abra novamente. Se o problema persistir, execute como administrador e revise as permissões do sistema.';

  @override
  String get bootstrapFailureUnsupportedOsMessage =>
      'Este computador não atende aos requisitos mínimos do Plug Agente. Atualize o Windows ou consulte a documentação de compatibilidade antes de tentar novamente.';

  @override
  String get bootstrapFailureOdbcMessage =>
      'Não foi possível inicializar o acesso ODBC. Verifique se o driver ODBC correto está instalado, se o DSN ou a string de conexão está configurada e se o Plug Agente tem permissão para carregar o driver.';

  @override
  String get configBackupSingleInstanceDialogMessage => 'O aplicativo Plug Agente já está em execução.';

  @override
  String get agentProfileOpenCnpjEmptyResponse => 'Resposta vazia do serviço de consulta de CNPJ.';

  @override
  String get agentProfileOpenCnpjInvalidPayload => 'Resposta inválida do serviço de consulta de CNPJ.';

  @override
  String get agentProfileOpenCnpjNotFound => 'CNPJ não encontrado na base consultada.';

  @override
  String get agentProfileOpenCnpjRateLimit =>
      'Limite de consultas ao serviço de CNPJ excedido. Tente novamente em instantes.';

  @override
  String get agentProfileOpenCnpjNetworkError => 'Não foi possível consultar o CNPJ. Verifique a conexão.';

  @override
  String get agentProfileOpenCnpjUnexpectedError => 'Erro inesperado ao consultar o CNPJ.';

  @override
  String get agentProfileViaCepNotFound => 'CEP não encontrado.';

  @override
  String get agentProfileViaCepEmptyResponse => 'Resposta vazia do serviço de consulta de CEP.';

  @override
  String get agentProfileViaCepInvalidPayload => 'Resposta inválida do serviço de consulta de CEP.';

  @override
  String get agentProfileViaCepNetworkError => 'Não foi possível consultar o CEP. Verifique a conexão.';

  @override
  String get agentProfileViaCepUnexpectedError => 'Erro inesperado ao consultar o CEP.';

  @override
  String get agentActionsFormRuntimeUnit => 'Unidade do tempo máximo';

  @override
  String get agentActionsFormRuntimeUnitMinutes => 'Minutos';

  @override
  String get agentActionsFormRuntimeUnitSeconds => 'Segundos';

  @override
  String get agentActionsFormMaxRuntimeSeconds => 'Tempo máximo (segundos)';

  @override
  String get agentActionsFormStopTime => 'Encerrar às (opcional, horário local)';

  @override
  String get agentActionsFormStopTimeHint =>
      'Encerra o processo no próximo horário HH:mm do computador, ou antes pelo tempo máximo. Se o horário já passou, usa o dia seguinte. O limite também vale para novas tentativas.';

  @override
  String get agentActionsFormInvalidStopTime =>
      'Informe HH:mm entre 00:00 e 23:59 e habilite o encerramento no timeout.';

  @override
  String get agentActionsProcessTerminationUnavailable =>
      'Esta ação não possui processo cancelável. O timeout limita a espera; a operação pode continuar. E-mail e COM não podem ser interrompidos após iniciarem. Confira o resultado antes de repetir.';

  @override
  String get agentActionsTriggerTypeActionSucceeded => 'Após sucesso de outra ação';

  @override
  String get agentActionsTriggerTypeActionFailed => 'Após falha ou timeout de outra ação';

  @override
  String get agentActionsTriggerSourceAction => 'Ação que dispara o evento';

  @override
  String get agentActionsTriggerValidationSourceAction => 'Selecione outra ação como origem do evento.';

  @override
  String get agentActionsTriggerValidationInvalidDateRange =>
      'Informe datas inicial e final válidas ou deixe os campos opcionais vazios.';

  @override
  String get agentActionsTriggerScheduleHint =>
      'Os gatilhos automáticos dependem do agente aberto. A data final impede novos disparos; para parar um processo, use o timeout ou o horário de parada da ação.';

  @override
  String get agentActionsTriggerCommandLineRestriction =>
      'Linha de comando aceita apenas execução manual local. Use Executável ou Script para gatilhos automáticos ou remotos.';

  @override
  String get agentActionsTriggerAppCloseRequirements =>
      'Configure o tempo máximo em até 5 segundos, uma única tentativa e encerramento no timeout. O fechamento exige uma ação com processo, sem UAC e sem aprovação remota.';

  @override
  String get agentActionsFormWaitBeforeKillSeconds => 'Aguardar ao fechar (segundos, até 30)';

  @override
  String get agentActionsFormInvalidWaitBeforeKill =>
      'Informe uma espera positiva de até 30 segundos ao fechar o agente.';

  @override
  String get agentActionsEditorIdentity => 'Identificação';

  @override
  String get agentActionsEditorTarget => 'O que executar';

  @override
  String get agentActionsEditorSchedule => 'Quando executar';

  @override
  String get agentActionsEditorLimits => 'Limites e encerramento';

  @override
  String get agentActionsEditorAdvanced => 'Configurações avançadas';

  @override
  String get agentActionsEditorIdentityTab => 'Identificação';

  @override
  String get agentActionsEditorTargetTab => 'Execução';

  @override
  String get agentActionsEditorScheduleTab => 'Agenda';

  @override
  String get agentActionsEditorLimitsTab => 'Limites';

  @override
  String get agentActionsEditorAdvancedTab => 'Avançado';

  @override
  String get agentActionsEditorNotificationsTab => 'Notificações';

  @override
  String get agentActionsEditorAdvancedSummary => 'Contexto, ambiente, permissões, filas, saída e acesso remoto';

  @override
  String get agentActionsEditorRequiredHint => 'Obrigatório';

  @override
  String get agentActionsEditorOptionalHint => 'Opcional';

  @override
  String get pagedViewPrevious => 'Anterior';

  @override
  String get pagedViewNext => 'Próxima';

  @override
  String pagedViewPosition(int current, int total) {
    return '$current de $total';
  }

  @override
  String get agentActionsEditorNameHint => 'Ex.: Atualizar estoque';

  @override
  String get agentActionsEditorDescriptionHint => 'Descreva a finalidade da ação e quando utilizá-la.';

  @override
  String get agentActionsEditorActivationSteps =>
      'Salve a ação, use Testar ação para validar e depois altere o estado para Ativa. A validação verifica a configuração sem executar a tarefa.';

  @override
  String get agentActionsEditorScheduleSaveFirst =>
      'Salve a ação para cadastrar gatilhos. Depois, abra a ação e configure seus horários nesta seção.';

  @override
  String get agentActionsEditorScheduleLocalOnly =>
      'Este tipo permite somente execução manual local. Para agendar, crie uma ação Executável ou Script.';

  @override
  String get agentActionsEditorScheduleHint =>
      'Os gatilhos executam a versão salva da ação e exigem que o agente esteja aberto. Salvar gatilho aplica a alteração imediatamente, mesmo que você feche ou descarte este formulário. As demais alterações dependem de Salvar ação.';

  @override
  String get agentActionsEditorStopDependency =>
      'Para usar o horário de parada, habilite “Encerrar processo ao atingir o limite”. Sem essa opção, apenas a duração máxima é aplicada conforme a política de acompanhamento.';

  @override
  String get agentActionsEditorWaitHint =>
      'Aguarda de 0,001 a 30 segundos ao fechar o agente; encerra o processo se ele continuar ativo.';

  @override
  String get agentActionsEditorContextTitle => 'Parâmetros e contexto';

  @override
  String get agentActionsEditorSecurityTitle => 'Permissões de execução';

  @override
  String get agentActionsEditorRemoteUnavailable => 'Execução remota indisponível para este tipo de ação.';

  @override
  String get agentActionsEditorOutputTitle => 'Janela e saída do processo';

  @override
  String get agentActionsEditorNoScheduledRun =>
      'Nenhum próximo disparo por horário. Consulte os gatilhos por evento abaixo.';

  @override
  String agentActionsEditorNextRun(String time) {
    return 'Próximo disparo: $time';
  }

  @override
  String get updateRecoveryTitle => 'Recuperação necessária';

  @override
  String get updateMaintenanceTitle => 'Manutenção para atualização';

  @override
  String get updateRecoveryRetryFailed =>
      'O serviço não confirmou a recuperação. Verifique o serviço de atualização e tente reconciliar novamente.';

  @override
  String get updateRecoveryDescription =>
      'O agente não pode retomar suas operações. Verifique o serviço de atualização e reconcilie para reiniciar com segurança.';

  @override
  String get updateMaintenanceDescription =>
      'O agente está concluindo o trabalho para atualizar. Ações e configurações estão temporariamente indisponíveis.';

  @override
  String get updateReconcileAction => 'Reconciliar operação';

  @override
  String get ctSavedListStale => 'Alteração salva; lista desatualizada';

  @override
  String get ctListStale => 'Atualize a lista para refletir as alterações salvas.';

  @override
  String get ctPreferencesSaveFailed =>
      'Não foi possível persistir as preferências. A seleção atual continua aplicada.';

  @override
  String ctPaginationSummary(int page, int totalPages, int totalCount) {
    return 'Página $page de $totalPages · $totalCount tokens';
  }

  @override
  String get ctPolicyInvalid => 'Política inválida';

  @override
  String get ctPolicyInvalidRecovery =>
      'Alguns tokens têm a política salva inválida e não podem autorizar acesso. Revogue ou exclua os tokens identificados e crie outros com as permissões necessárias.';

  @override
  String get triggerInvalidTimezone => 'Informe um fuso IANA válido.';

  @override
  String get triggerRearmRequired => 'Confirme o reagendamento para executar novamente.';

  @override
  String get triggerRearm => 'Reagendar a execução única para a nova data';

  @override
  String get triggerCategory => 'Categoria do gatilho';

  @override
  String get triggerDemand => 'Sob demanda';

  @override
  String get triggerSchedule => 'Agendamento';

  @override
  String get triggerApplication => 'Aplicativo';

  @override
  String get triggerResult => 'Resultado de outra ação';

  @override
  String get triggerManualDescription => 'Executa quando você inicia a ação manualmente.';

  @override
  String get triggerRemoteDescription => 'Permite solicitações remotas, sujeitas à autorização da ação.';

  @override
  String get triggerOnceDescription => 'Executa uma única vez na data e hora informadas.';

  @override
  String get triggerIntervalDescription => 'Repete em minutos. Aceita frações: 1,5 equivale a 90 segundos.';

  @override
  String get triggerDailyDescription => 'Executa todos os dias no horário escolhido.';

  @override
  String get triggerWeeklyDescription => 'Executa nos dias da semana selecionados.';

  @override
  String get triggerMonthlyDescription => 'Executa no dia escolhido; meses sem esse dia são ignorados.';

  @override
  String get triggerStartDescription => 'Executa ao iniciar o aplicativo.';

  @override
  String get triggerCloseDescription => 'Executa ao encerrar o aplicativo, respeitando os limites de fechamento.';

  @override
  String get triggerSuccessDescription => 'Executa após outra ação terminar com sucesso.';

  @override
  String get triggerFailureDescription => 'Executa após outra ação falhar ou exceder o tempo limite.';

  @override
  String get triggerPickDateTime => 'Escolher data e hora';

  @override
  String get triggerPickTime => 'Escolher horário';

  @override
  String get triggerLocalDates => 'Datas de início e fim usam o fuso local do computador.';

  @override
  String get triggerLocalTime => 'Horário no fuso local do computador';

  @override
  String get triggerNoFutureRun => 'Este gatilho não possui execução futura. Revise as datas ou o reagendamento.';

  @override
  String get triggerPreviewIncomplete => 'Preencha um agendamento válido para ver a próxima execução.';

  @override
  String get triggerPreviewDisabled => 'Gatilho desativado: nenhuma execução será agendada.';

  @override
  String get triggerPreviewLocal => 'Prévia no fuso local do computador';

  @override
  String get triggerPreviewCatchUp => 'Execução pendente: pode iniciar assim que o gatilho for salvo.';

  @override
  String get triggerApply => 'Aplicar';

  @override
  String get agentActionsCpuLimitTitle => 'CPU por ação';

  @override
  String get agentActionsCpuLimitHelp =>
      'Limite local para cada nova ação e seus processos filhos. Ações simultâneas têm limites separados. Não altera execuções em andamento, e-mail ou COM. Um limite menor pode aumentar a duração da tarefa. Em sessões remotas, o Windows pode recusar este controle.';

  @override
  String get agentActionsCpuUnlimited => 'Sem limite adicional';

  @override
  String get agentActionsLiveCpu => 'CPU da ação e filhos (total da máquina)';

  @override
  String get agentActionsCpuUnavailable => 'Indisponível';

  @override
  String get configUpdateCompletionSourceAutomaticRecoveryRequired => 'Atualização exige recuperação';

  @override
  String get installationPreparationTitle => 'Preparação da instalação';

  @override
  String get installationPreparationWaiting => 'Aguardando a conclusão das operações em andamento.';

  @override
  String get installationPreparationClosing => 'Encerrando com segurança para instalar.';

  @override
  String get installationPreparationBlocked => 'A instalação está bloqueada por operações em andamento.';

  @override
  String get installationPreparationCancelled => 'A preparação da instalação foi cancelada.';

  @override
  String get installationPreparationRecovery =>
      'O encerramento seguro não foi confirmado. Revise a recuperação com o suporte.';

  @override
  String get agentActionsFaithfulIoLabel => 'Permitir entrada e saída remota fiel';

  @override
  String get agentActionsFaithfulIoHelp =>
      'Transfere os bytes originais pelos pipes do processo. Alterar esta opção exige nova aprovação local. A disponibilidade depende do suporte negociado pelo agente.';

  @override
  String get agentActionsFaithfulIoUnavailable =>
      'Disponível para ações salvas de executável, script, Java e desenvolvedor, sem elevação.';

  @override
  String agentActionsIoProcessState(String state) {
    String _temp0 = intl.Intl.selectLogic(
      state,
      {
        'queued': 'Na fila',
        'starting': 'Iniciando',
        'running': 'Em execução',
        'finished': 'Finalizado',
        'other': 'Desconhecido',
      },
    );
    return 'Processo: $_temp0';
  }

  @override
  String agentActionsIoInputState(String state) {
    String _temp0 = intl.Intl.selectLogic(
      state,
      {
        'pending': 'Pendente',
        'open': 'Aberta',
        'closing': 'Fechando',
        'closed': 'Fechada',
        'failed': 'Falhou',
        'other': 'Desconhecida',
      },
    );
    return 'Entrada: $_temp0';
  }

  @override
  String agentActionsIoCaptureState(String state) {
    String _temp0 = intl.Intl.selectLogic(
      state,
      {
        'capturing': 'Em andamento',
        'draining': 'Drenando',
        'complete': 'Completa',
        'incomplete': 'Incompleta',
        'expired': 'Expirada',
        'other': 'Desconhecida',
      },
    );
    return 'Captura: $_temp0';
  }

  @override
  String get agentActionsIoOutputExpired => 'A saída armazenada expirou. O resultado da execução foi preservado.';

  @override
  String get agentActionsIoPreviewNotice =>
      'Prévia UTF-8, até 64 KiB por página. Caracteres inválidos ou divididos podem aparecer como símbolos de substituição. Os bytes armazenados não são alterados.';

  @override
  String get agentActionsIoNextPage => 'Ler próxima página de saída';

  @override
  String get agentActionsIoEmptyPage => 'Nenhuma saída nesta página.';

  @override
  String get agentActionsIoPendingOutput => 'Ainda não há nova saída.';

  @override
  String get agentActionsIoSaveFile => 'Salvar arquivo';

  @override
  String agentActionsIoDownloadStream(String stream) {
    return 'Baixar $stream';
  }

  @override
  String get agentActionsIoDownloadFailed =>
      'Não foi possível salvar a saída. Verifique as permissões, o destino e o espaço disponível.';

  @override
  String get agentActionsIoDownloadComplete => 'O stream capturado completo foi salvo.';

  @override
  String get agentActionsIoDownloadPartial =>
      'Uma saída parcial foi salva. Este arquivo não representa uma captura completa.';

  @override
  String get agentActionsIoDownloadReplaceNotice =>
      'Escolha um nome de arquivo. Salvar substitui um arquivo existente com esse nome. A saída pode ser parcial se a execução ou captura estiver incompleta.';

  @override
  String get remoteAccessTitle => 'Ações remotas e entrada/saída';

  @override
  String get remoteAccessEnabled => 'Permitir ações remotas';

  @override
  String get remoteAccessIo => 'Permitir entrada/saída de processos';

  @override
  String get remoteAccessDescription =>
      'Somente ações salvas e aprovadas localmente podem ser executadas remotamente. Credenciais, permissões e limites de execução continuam obrigatórios.';

  @override
  String get remoteAccessRestart =>
      'Após alterar estas opções, saia do agente pela bandeja e abra-o novamente para preparar a entrada/saída e reconectar ao Hub. Processos ativos não são cancelados automaticamente.';

  @override
  String get remoteAccessSaveError =>
      'Não foi possível salvar as opções de acesso remoto. Verifique as permissões de armazenamento e tente novamente.';

  @override
  String get remoteAccessAdHoc => 'Permitir política ad-hoc de ações salvas';

  @override
  String get remoteAccessAdHocHelp =>
      'Habilita a política ad-hoc das ações aprovadas. Não concede permissões, elevação nem comandos fora do contrato remoto suportado.';

  @override
  String get remoteCheckActions => 'Ative as ações remotas para iniciar a verificação de entrada e saída.';

  @override
  String get remoteCheckIo => 'Ative a entrada e saída de processos neste agente.';

  @override
  String get remoteCheckApproval => 'Salve uma ação com entrada e saída fiel e aprove a definição atual.';

  @override
  String get remoteCheckHub =>
      'Após mudar as preferências, reinicie o agente. Use validateRun pelo hub para verificar a conexão, a credencial e o gatilho.';

  @override
  String agentActionsIoByteCounts(int input, int written, int output, int error) {
    return 'Entrada admitida: $input bytes · Escrita confirmada em stdin: $written bytes · stdout: $output bytes · stderr: $error bytes';
  }

  @override
  String get catalogPublicDescription => 'Descrição pública da ação';

  @override
  String get catalogStdinDescription => 'Formato de entrada (stdin)';

  @override
  String get catalogStdoutDescription => 'Formato de saída (stdout)';

  @override
  String get catalogStderrDescription => 'Formato de erros (stderr)';

  @override
  String get catalogCheckMaintenance => 'Saia da manutenção para testar a execução.';

  @override
  String get catalogCheckConnection => 'Conecte o agente ao hub e verifique a negociação pelo cliente.';

  @override
  String get catalogCheckExecutor => 'Use um executor compatível com pipes e desative a elevação.';

  @override
  String get catalogCheckTrigger => 'Verifique se existe um gatilho remoto ativo para esta ação.';

  @override
  String get catalogNegotiated => 'A conexão atual negociou entrada e saída remota.';

  @override
  String get catalogIncompatible =>
      'Esta conexão não negociou entrada e saída. Verifique a versão e a configuração do hub e reconecte o agente.';

  @override
  String get catalogAwaiting => 'Negociação de entrada e saída ainda não confirmada.';

  @override
  String get agentActionsDiagnosticsCorrectiveCleanup =>
      'Não foi possível confirmar o encerramento do processo ou a liberação dos fluxos. Verifique a árvore de processos antes de tentar novamente; a vaga ocupada permanece protegida.';

  @override
  String agentActionsIoPid(int pid) {
    return 'ID do processo: $pid';
  }

  @override
  String agentActionsIoBlocker(String id, int seconds) {
    return 'Ao expirar a espera na fila, a execução $id ocupava uma vaga havia $seconds segundos.';
  }

  @override
  String agentActionsIoMilestone(String stage, String time) {
    String _temp0 = intl.Intl.selectLogic(
      stage,
      {
        'queued': 'Entrada na fila',
        'queueReleased': 'Saída da fila',
        'processCreated': 'Processo criado',
        'processResumed': 'Processo liberado para executar',
        'inputWritten': 'Primeira escrita de entrada confirmada',
        'inputClosed': 'Entrada fechada',
        'timeoutRequested': 'Timeout de execução solicitado',
        'processExited': 'Saída do processo observada',
        'captureDrained': 'Captura de saída drenada',
        'cleanupConfirmed': 'Liberação nativa confirmada',
        'other': 'Evento da execução',
      },
    );
    return '$_temp0: $time';
  }
}
