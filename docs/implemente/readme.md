# Implementation plans and acceptance

[Documentation](../readme.md) · [Release criteria](../install/release_guide.md#release-eligibility) · [Testing](../testing/readme.md)

| Area | Status and remaining work | Related references |
| --- | --- | --- |
| Scheduled and remote actions | [Delivery plan and backlog](plano_acoes_agendadas_execucoes.md) | [RPC entry points](acoes/contrato_remoto.md), [UI](acoes/ui_acoes.md), [security](acoes/seguranca_acoes.md) |
| Remote process I/O | [Development acceptance](../communication/action_io.md#acceptance-evidence) | [Manual verification](../testes_acao_remota/LEIA-ME.md) |
| Windows updates | [Remaining installed scenarios](plano_auto_update_evolution.md#trabalho-restante--homologação-e-liberação) | [Acceptance criteria](plano_auto_update_evolution.md#homologacao-e-criterios-de-conclusao), [threat model](../security/auto_update_threat_model.md) |
| Durable SQL operations | [Three-engine matrix](../communication/sql_operations.md#mandatory-real-engine-matrix) | [Coordinated manifest](../../contracts/persona-v2-release.json), [source discovery](../communication/source_discovery.md) |
| Socket.IO protocol | [Open work](../communication/socket_communication_backlog.md) | [Delivery history](../communication/socket_communication_roadmap.md) |

## Maintenance

Update the owning plan when a feature changes. Preserve the dates and scope
of prior evidence. Link to stable section anchors for procedures, the
[wire contracts](../communication/readme.md) and the
[repository rules](../../.cursor/rules/rules_index.mdc).
