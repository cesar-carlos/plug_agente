# Plug Agente

Start with the [rules index](.cursor/rules/rules_index.mdc). It takes
precedence. For code and tests always read [project specifics](.cursor/rules/project_specifics.mdc).
Reuse context already supplied.

Search the [implementation index](docs/implemente/readme.md#find-one-task)
from the repository root by key or symptom. Read one matching row.

```powershell
rg -I '^\| provisional ' docs/implemente/index
rg -Ii '^\| [^|]*(agentId|CNPJ)' docs/implemente/index
python tool/ci/check_implementation_index.py --find hub_persistent_retry_coordinator.dart
```

Links are relative to `docs/implemente/index/`. Open the relevant section,
source and focused check. Expand for dependencies and required validation.
Keep evidence, limits and next steps in the owning guide.
For changes [check impact and tests](docs/implemente/readme.md#verify-related-tests)
with `python -m tool.ci.check_documentation_impact --task <key>` after setup.

Never replay unknown SQL. Keep SQL opt-in and automatic update application
disabled by default. Persona-v2 acceptance remains pending.
[Exceptions](docs/install/release_guide.md#stable-release-exceptions) cover exact builds only.
