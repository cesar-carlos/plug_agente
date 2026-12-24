# Action adapters

[Task lookup](../readme.md#find-one-task) · [Test prerequisites](../../testing/readme.md#select-a-test-family)

| Key and symptom | Start in | Focused check | Guide or next check |
| --- | --- | --- | --- |
| command — command line | [Source](../../../lib/infrastructure/actions/command_line_action_adapter.dart) | [Tests](../../../test/infrastructure/actions/command_line_action_adapter_test.dart) | [Adapter risks](../plano_acoes_agendadas_execucoes.md#baseline-por-adapter-2026-05-20) |
| exe — executable invocation | [Source](../../../lib/infrastructure/actions/executable_action_adapter.dart) | [Tests](../../../test/infrastructure/actions/executable_action_adapter_test.dart) | [Adapter risks](../plano_acoes_agendadas_execucoes.md#baseline-por-adapter-2026-05-20) |
| script — script execution | [Source](../../../lib/infrastructure/actions/script_action_adapter.dart) | [Tests](../../../test/infrastructure/actions/script_action_adapter_test.dart) | [Adapter risks](../plano_acoes_agendadas_execucoes.md#baseline-por-adapter-2026-05-20) |
| jar — Java archive | [Source](../../../lib/infrastructure/actions/jar_action_adapter.dart) | [Tests](../../../test/infrastructure/actions/jar_action_adapter_test.dart) | [Adapter risks](../plano_acoes_agendadas_execucoes.md#baseline-por-adapter-2026-05-20) |
| com — Windows COM objects | [Source](../../../lib/infrastructure/actions/com_object_action_adapter.dart) | [Tests](../../../test/infrastructure/actions/com_object_action_adapter_test.dart) | [COM stub](../../testing/e2e_actions.md#com-actions-homologation-stub) |
| data7 — Developer Data7 | [Source](../../../lib/infrastructure/actions/developer_data7_action_adapter.dart) | [Tests](../../../test/infrastructure/actions/developer_data7_action_adapter_test.dart) | [Connections](../../../lib/infrastructure/actions/developer_data7_connection_catalog.dart) |
| email — email action | [Source](../../../lib/infrastructure/actions/email_action_adapter.dart) | [Tests](../../../test/infrastructure/actions/email_action_adapter_test.dart) | [Adapter risks](../plano_acoes_agendadas_execucoes.md#baseline-por-adapter-2026-05-20) |
