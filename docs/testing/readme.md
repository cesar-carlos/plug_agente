# Testing

[Documentation](../readme.md) · [Flutter CI](../../.github/workflows/flutter_ci.yml) · [Integration setup](e2e_setup.md)

## Run on Windows

1. Open PowerShell at the repository root. Use the Flutter version pinned in
   [Flutter CI](../../.github/workflows/flutter_ci.yml) (currently 3.50.4)
   and make sure Python is on your path. Run `flutter doctor -v` to check
   the Windows desktop toolchain.
2. Follow [Windows native preparation](e2e_setup.md#windows-powershell)
   to resolve packages and set `ODBC_FAST_NATIVE_LIBRARY` in this shell.
3. Run `flutter run -d windows` to launch the desktop app. To check the
   build without starting the agent, run `flutter build windows --debug`.
4. For database access, configure the [64-bit ODBC driver](../database/readme.md)
   for the target engine. Use [integration setup](e2e_setup.md) for live tests.

## Local checks

Before Flutter setup, run `python -m tool.ci.check_documentation_impact` for
[changed code](../implemente/readme.md#review-behavior-changes). This includes
the [static index check](../implemente/readme.md#check-coverage-after-a-change).
After setup, use [focused verification](../implemente/readme.md#verify-related-tests)
to select related tests and inspect coverage for the changed lines.

From the repository root, use the shell where you completed
[native preparation](e2e_setup.md#executar). The standard Flutter checks
exclude the `live`, `slow` and `perf` tags.

```powershell
flutter analyze --no-pub
flutter test --no-pub --exclude-tags "live || slow || perf"
```

## Clean up after local tests

1. Give each run a unique temporary directory. Keep a record of any extra
   checkouts, build trees, test databases and processes created for that run.
   Register cleanup immediately, before setup or assertions can fail. In Dart
   use `addTearDown` and await deletion. In Python manage `TemporaryDirectory`
   through a context manager or `self.enterContext`. Use `finally` for scripts.
2. Close handles and stop only the services started by this run. Remove its
   credentials, temporary clones, extracted installers and duplicate builds.
   Resolve each path first. Never follow plugin links into package caches,
   sweep shared temp or build directories, or delete another session's files.
3. Keep requested [installer outputs](../install/release_guide.md#conferir-o-resultado)
   outside the scratch directory. Verify the saved executable against its
   SHA-256 before removing a staging copy. Retain required sanitized evidence
   separately. A Git ignore rule does not clean up files.
4. After success, failure or cancellation, check that the run's paths and
   processes are gone and the retained files still match. After a hard stop,
   use the run record to check leftovers before restarting. Report any
   blocked cleanup with the exact path and reason, without secrets.

The [Windows UI probe](../../tool/benchmarks/action_ui_resources.py) copies
samples and logs but leaves its temporary directory. After the process exits,
verify the output and remove only the directory recorded as `fixture` in
that run's `run.json`. Check its location and ownership before removal.

To check a test for leaks, point `TEMP`, `TMP` and `TMPDIR` **only in the
test subprocess** at a new empty directory. After it exits, check for the
test's files and directories **before** removing the outer directory.
Repeat with a failing assertion in a disposable copy. Distinguish compiler
and SDK caches from files created by the test.

<a id="e2e"></a>
<a id="outros"></a>

## Select a test family

For a specific change, find the [focused check by implementation](../implemente/readme.md#find-one-task)
first. Use the family guide for prerequisites and wider validation.

| Scope | Guide |
| --- | --- |
| OpenRPC, schemas, framing and hub fixtures | [Communication checks](../communication/readme.md#contract-validation) |
| API or Socket.IO against a test hub | [HTTP authentication](e2e_api.md) and [hub scenarios](e2e_hub.md) |
| Reinstall and verify the original agent ID and provisional cleanup | [Recovery checks](e2e_hub.md#agent-installation-recovery) |
| Investigate missing hub audit events | [Delivery checks](e2e_hub.md#correlate-a-missing-event) and [test isolation](e2e_hub.md#test-isolation-and-readiness) |
| Plan for a hub database outage | [Write modes](e2e_hub.md#verify-the-hubs-persistent-audit-queue), [capacity](e2e_hub.md#size-the-queue-per-hub-instance) and [alerts](e2e_hub.md#validate-alerts-before-deployment) |
| Compare recovery and latency under burst traffic | [Load profiles](e2e_hub.md#hub-audit-load-tests) and [individual handler measurements](e2e_hub.md#individual-writes-with-longer-segments) |
| Scheduled actions, COM and elevated runner | [Action tests](e2e_actions.md) and [operational gate](e2e_setup.md#agent-actions-operational-gate-local--ci) |
| Manual remote process I/O | [Saved action and echo test](../testes_acao_remota/LEIA-ME.md) and [I/O acceptance](../communication/action_io.md#acceptance-evidence) |
| Database drivers and workload | [ODBC integration](e2e_odbc.md) and [SQL queue concurrency](sql_queue_concurrency_tests.md) |
| Windows desktop behavior | [Multi-user single instance](single_instance_multiuser.md) and [startup registry](e2e_setup.md#auto-start-windows-registro-real) |
| Persona SQL | [Private fixture setup](e2e_setup.md#persona-sql-mandatory-homologation) and [required engine matrix](../communication/sql_operations.md#mandatory-real-engine-matrix) |

<a id="opt-in"></a>

## Live and isolated tests

Check [E2E setup](e2e_setup.md) before enabling `RUN_LIVE_*`, `RUN_ODBC_*`,
`ODBC_E2E_*` or `RUN_LIVE_STARTUP_REGISTRY_TESTS`. Run
`dart run tool/e2e/check_e2e_env.dart` to identify missing settings.
Optional suites can skip when prerequisites are absent. The mandatory persona
matrix requires its own private manifest and fails if it is missing.

For targeted validation, use [the actions runner](../../tool/agent_actions/run_agent_actions_operational_gate.py)
or [the ODBC runner](../../tool/odbc/run_odbc_operational_validation.py).
The [2026-10-24 report](homologation_2026-10-24.md) records the revisions,
engines and limitations of that run.

## Installer and updater checks

The following checks cover cooperative shutdown, installer scripts, feed
validation and update orchestration. The Python suites require their build
dependencies, including `cryptography`. The Inno syntax check needs ISCC.
Run CTest after building the Windows Debug targets.

```powershell
flutter test --no-pub test/application/services/installation_preparation_service_test.dart test/infrastructure/services/windows_installation_preparation_monitor_test.dart test/installer/setup_script_test.dart
flutter test --no-pub test/infrastructure/services/appcast_transport_test.dart
dart analyze lib test
python -m unittest discover -s tool/updater -p "test_*.py"
python -m unittest discover -s tool/release -p "test_*.py"
python -m unittest tool.appcast.test_appcast_manager tool.appcast.test_validate_release tool.appcast.test_appcast_signing tool.release.test_publish_release -v
python tool/release/release_preflight.py --compile-iss
flutter build windows --debug --no-pub
ctest --test-dir build/windows/x64/updater -C Debug --output-on-failure --no-tests=error
```

Installed acceptance requires a fresh private fixture tied to the final
revision, separate administrative authorization and the full
[Windows matrix](../implemente/plano_auto_update_evolution.md#trabalho-restante--homologação-e-liberação).
Check [vault compatibility](../../third_party/flutter_secure_storage_windows/README.md)
before testing upgrade and rollback. A Debug build, a skipped case or a
prepare/cancel cycle cannot certify the installed lifecycle.

## Evidence for reviews and improvements

The canonical requirements live in
[`testing.mdc`](../../.cursor/rules/testing.mdc): consult its regression,
review evidence and performance sections for every code review or improvement.
Use [`testing_dart_flutter.mdc`](../../.cursor/rules/testing_dart_flutter.mdc)
for framework conventions and
[the live test rules](../../.cursor/rules/plug/integration.md)
for local integration requirements.

Report the affected contract, commands, results and remaining limitations.
For fixes, retain the test that reproduces the defect and record its failure
before the fix and success afterward. For performance work, link the baseline,
candidate and repeated measurements as well as correctness tests. Existing
tests may supply adequate coverage; a documentation-only update needs reference
and consistency checks rather than artificial runtime tests.

The latest ODBC review evidence and rejected experiments are documented in the
[runtime guide](../runtime/odbc_pool_and_transactions.md#odbc-flow-review-evidence).
Its microbenchmarks do not establish database throughput or production latency.

## Regression history for 2026-10-25

The [updater plan](../implemente/plano_auto_update_evolution.md) records
shutdown, cancellation, lost replies, native IPC and persistence checks,
Pascal migration fixtures, scheduler timing, downloads and startup recovery.
The five-gap review also covered corrupted settings, concurrent helper
operations, legacy pending state and exceptions from metrics and callbacks.
Its local logs were `build/update-five-gaps-red.log`, `build/update-five-gaps-green.log`,
`build/update-five-gaps-suite-final.log`, `build/update-five-gaps-analysis-final.log`
and `build/update-five-gaps-windows.log`.
