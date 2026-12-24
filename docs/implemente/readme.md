# Implementation index

[Documentation](../readme.md) · [Rules](../../.cursor/rules/rules_index.mdc) · [Local checks](../testing/readme.md#local-checks) · [Handoffs](#continuing-work)

| Area | Scope |
| --- | --- |
| [Identity](index/identity.md) | Login, token renewal, profiles, document conflict, recovery and cleanup. |
| [Transport](index/transport.md) | Frames, negotiation, authorization, relay delivery and hub audit. |
| [SQL](index/sql.md) | ODBC, execution, transactions, pagination, schema guards and journals. |
| [Actions](index/actions.md) | Scheduling, remote calls, I/O, approvals, history and retention. |
| [Action adapters](index/adapters.md) | Command line, executables, scripts, Java, COM, Data7 and email. |
| [Desktop](index/desktop.md) | Pages, startup, logging, local data, backups and Windows vault. |
| [Windows builds](index/windows.md) | Local builds, installation, update service, rollback and release gates. |
| [Tools](index/tools.md) | CI, integration prerequisites, benchmarks and operational checks. |

## Find one task

If you know a file name, use the [lookup tool](../../tool/ci/check_implementation_index.py).
It prints the matching paths, any mirrored tests and their task rows. Use
a path suffix when names collide. There is no need to load the whole map.

```powershell
python tool/ci/check_implementation_index.py --find hub_persistent_retry_coordinator.dart
```

From the repository root, list keys or search by symptom, RPC method or
exact key. Each result links to source, a focused check and the relevant
guide. Resolve paths from `docs/implemente/index/`. Check [prerequisites](../testing/readme.md#select-a-test-family)
before testing. A component test covers only its own scope.

```powershell
rg -I -o '^\| ([a-z0-9-]+) —' -r '$1' docs/implemente/index
rg -I -i '^\| [^|]*(agentId|CNPJ)' docs/implemente/index
rg -I '^\| [^|]*\bsql\.execute\b' docs/implemente/index
rg -I '^\| provisional ' docs/implemente/index
```

For a long guide, locate the heading first. This example prints only the
profile sync and token refresh subsection, stopping at the next heading.

```powershell
$file = 'docs/communication/socket_communication_standard.md'
$heading = '#### Profile synchronization and token refresh'
$show = $false
switch -File $file {
    { $_ -eq $heading } { $show = $true; $_; continue }
    { $show -and $_ -match '^#{1,4} ' } { break }
    { $show } { $_ }
}
```

## Continuing work

- Pick the row that matches the change. For example, use `profile` for the
  conflict message, `recovery` for restoring the original identity and
  `provisional` for cleanup eligibility. Follow a second row only for a
  dependency or a failed check. For missing hub audit events use `audit`.
- In the owning guide or plan, keep the current behavior, last verified
  revision and environment, outstanding constraint and next check together.
  Preserve dated evidence separately. Keep this index limited to pointers.
- For protocol work distinguish [current contracts](../communication/readme.md),
  [open items](../communication/socket_communication_backlog.md) and
  [delivered changes](../communication/socket_communication_roadmap.md).
  Recheck the current source before relying on historical results.
- When documentation changes, keep the task key stable and update affected
  links in place. Verify each target, anchor and focused check. If a task
  has no row, search the specific symbol under `lib/`, `test/` or `tool/`
  before expanding to related files.

## Check coverage after a change

Run the same command as [Flutter CI](../../.github/workflows/flutter_ci.yml)
from the repository root with Python 3.11 or later. It uses the standard
library and exits nonzero on errors. The CI analysis job runs the
[regression tests](../../tool/tests/test_implementation_index.py) and the
check before setting up Flutter.

```powershell
python tool/ci/check_implementation_index.py
```

- **New behavior** — add one searchable task to the appropriate topic
  table. Use a unique lowercase key, an em dash and a symptom. Link the
  implementation in **Start in**, a focused check and a related guide.
  Keep one row per line. A directory or a link in another column cannot
  cover a source file.
- **Internal file for an existing task** — add its repository-relative path
  and key to [internal.tsv](internal.tsv), separated by one tab, in path
  order. Use forward slashes. Skip files already linked under **Start in**.
  Remove obsolete mappings on rename, deletion or promotion to a direct link.
- **New public entry** — put the exact OpenRPC method in one task label.
  Link desktop `*_page.dart` under `lib/presentation/pages/` and
  `*_action_adapter.dart` under `lib/infrastructure/actions/` directly in
  **Start in**.

The internal check covers Dart files under directories named `services`,
`external_services`, `use_cases` or `rpc` anywhere in `lib/`, plus
`*_service.dart` in any layer. Subdirectories, contracts and export files
count. Generated `.g.dart` and `.freezed.dart` files are excluded.

The static validator checks local file targets, Markdown section anchors,
keys, mappings and public coverage. It also accepts explicit mappings
outside those directories. A heading inside a fenced example cannot
resolve a section link.

## Review behavior changes

Run from the repository root before committing. The first command compares
the working tree with `HEAD`, including staged, unstaged and untracked files.
For a branch, supply the revision immediately before the work began.

```powershell
python -m tool.ci.check_documentation_impact
python -m tool.ci.check_documentation_impact --base origin/main
```

If Git reports dubious ownership, verify the checkout and its owner first.
For a trusted checkout, append `--trust-checkout` to scope the exception to
these Git reads. The command never writes Git configuration.

1. **Find the owner.** Every changed implementation needs a task, even
   outside the static paths. Use a direct source link or add the exact
   path to [internal.tsv](internal.tsv). Keep mappings for untouched files.
   Review both the old and new paths on rename.
2. **Update the contract.** Edit the affected Markdown section linked from
   the task's last column. For example, a change to protected SQL batch
   dispatch should update [Protected batch v1](../communication/sql_operations.md#protected-batch-v1).
   Editing a sibling section, changing a test or adding a mapping alone
   cannot satisfy that link. For shared files the check accepts evidence
   from any one owner. Review all affected contracts and tests.
3. **Record an internal-only change** when the existing description still
   holds. Add or replace a short note below the table in the owning topic.
   Use the exact key and explain why the observable contract is unchanged.
   A note already present at the base revision does not count.

   ```markdown
   > Reviewed `renew` — Extracted token parsing. Expiry handling and HTTP fields are unchanged.
   ```

4. **Remove stale links.** For deleted files the comparison uses the former
   owner. When retiring an entire task or removing an unmapped legacy file,
   record the deleted path and reason in the relevant topic.

   ```markdown
   > Removed `lib/legacy/old_probe.dart` — The unused probe had no callers or external contract.
   ```

The [comparison](../../tool/ci/check_documentation_impact.py) uses the PR
base against the checked-out merge result, or the previous tip for pushes
to main. A missing requested revision fails the check. Initial pushes
without a predecessor, scheduled runs and manual runs use static validation.

The [source filter](../../tool/ci/check_implementation_index.py) covers Dart,
ARB, native code, scripts, installer sources, SQL and build files regardless
of feature folder. Tests, vendor trees, documentation, build outputs and
known generated files are excluded. Python uses syntax trees. The quick
check uses conservative Dart tokens and can flag complex formatting. For
these cases use the [parser and related tests](#verify-related-tests).
For changed Dart decisions, add [`--run-related --bidirectional-mutations`](#test-both-mutation-directions)
to check which operand changes the selected tests catch. This optional
local review leaves the documentation check and CI defaults unchanged.

## Verify related tests

After `flutter pub get`, use the first command for a summary. Add
`--task <key>` to see only that task's sources, syntax changes and tests.
The second command also runs the selection after [native setup](../testing/e2e_setup.md#executar).
Both accept the same Git options and still check documentation for the full diff.

```powershell
python -m tool.ci.check_documentation_impact --semantic
python -m tool.ci.check_documentation_impact --task negotiation --run-related
```

- The [Dart parser](../../tool/ci/dart_impact.dart) ignores ordinary comments,
  equivalent simple string quotes and optional trailing commas. It preserves
  record commas, language versions and literal values. Syntax errors require
  review. Labels such as `branch`, `failure` or `signature` locate potential
  changes. This comparison cannot prove behavioral equivalence or resolve
  dependencies. Check the diff, including configuration and generated effects.
- The [selection](../../tool/ci/related_checks.py) combines the focused column,
  mirrored Flutter tests and changed tests directly importing the source.
  Existing tests count as candidates even without edits. Review indirect
  dependencies separately. CI plans the selection after setup and keeps
  the full Flutter shards. A plan alone reports no execution.
- Local execution runs `tool/tests/test_*.py` and eligible Flutter files,
  excluding `live`, `slow` and `perf` tags. Integration, installer and other
  manual checks require their own instructions. Review skips separately.
  Add `--coverage-details` to `--run-related` for line numbers by file.

### Read changed-line coverage

Git limits the comparison to edited lines. The parser compares tokens
inside each change. A deletion or an edit inside a multiline token can
require review without adding a current token start to the report.

- **Hit or missed** requires an explicit Flutter line count. A hit says
  the line ran at least once. Verify both outcomes of a changed condition.
- **Unmeasured** means no count for that line. Syntax labels describe the
  enclosing code, not branch coverage. Inspect failures, decisions and
  returned values through assertions on observable effects. Delimiters and
  imports often lack counters. Do not add tests just to change this number.
- **No line data** means the file has no matching counters. Check test
  selection and paths before drawing conclusions. All counts are advisory.

### Review conditions and decisions

The Flutter part of `--run-related` collects line and branch counters in
one run. Start with the summary. Add `--coverage-details` for one task.

```powershell
python -m tool.ci.check_documentation_impact --task definition --run-related --condition-outcomes
```

- Add `--condition-outcomes` locally to rerun the selected Flutter tests
  in a temporary package after a successful baseline. It targets changed
  condition and comparison lines with no `DA` in files with line data.
  Omit `--task` for the full selection. Add `--coverage-details` for every
  observed site. The ordinary CI plan and LCOV results stay separate.
- Read each file, line and column as one expression start. The
  [observer](../../tool/ci/condition_outcomes.py) records only the selected
  true or false arm after evaluation. It keeps short-circuit operands
  separate. Only exact markers from completed, visible, passing tests
  count. A skipped operand, an exception or a missing marker supplies
  no outcome. A failed run supplies no report.
- `both` means both results occurred across the selected tests. One-sided
  or unknown results prompt review only. Check assertions and reachability.
  This does not establish independent influence on the decision (MC/DC).
  Constant contexts, pattern inputs, switch selectors and null-coalescing
  operators alone provide no boolean observation.
- Distinguish the layer under test. [Storage](../../test/infrastructure/repositories/agent_action_repository_test.dart)
  can persist an unguarded record with a null key. [Remote dispatch](../../test/application/use_cases/run_agent_action_via_remote_trigger_test.dart)
  rejects a blank key before queueing. A storage observation cannot prove
  acceptance over RPC.
- Line counts (`DA`) and branch counts (`BRDA`) are independent. A branch
  can have zero observations on a line that ran. The installed Flutter
  coverage formatter combines branch observations by line. Positive counts
  cannot establish both outcomes or independent evaluation of every operand.
- The checker combines repeated observations by file, line, block and
  branch. Zero flags a candidate for review. An absent counter or `-`
  leaves the outcome unknown. No count is inferred from neighboring lines.
- The parser marks condition sites, short-circuit operators and comparisons.
  An enclosing branch, an argument or a returned value alone does not identify
  a decision. Review the actual expression, especially on shared lines.
- For a compound guard, start with a valid case. Vary one input at a time
  while keeping earlier conditions permissive. Assert the response and any
  forbidden effect. See [protected admission](../../test/application/rpc/sql_operation_contract_test.dart)
  and [receipt filtering](../../test/infrastructure/repositories/agent_action_repository_test.dart).
  Keep any unreachable combinations explicit instead of manufacturing hits.

### Review condition independence

Run `python -m tool.ci.check_documentation_impact --run-related --mcdc`
locally. Add `--task definition` to narrow the selection or
`--coverage-details` to see the pairs and their test names.

The [MC/DC checker](../../tool/ci/mcdc.py) reruns the selected Flutter
tests in a temporary copy. It examines entire Dart `&&` and `||` groups
overlapping edited lines, including lines with coverage. It records the
decision result and the evaluated operands in source order. Negation acts
on the recorded value. For `a && !b`, `TF=>T` means a true and b false.
`F-=>F` means b was skipped. No skipped operand is evaluated for reporting.

| Result | How to use it |
| --- | --- |
| `strict` | Two evaluations flipped this operand and the decision. Every other operand was observed and unchanged. |
| `short-circuit` | One or both evaluations skipped an operand. Inspect the inputs and observable effects. |
| `defensive` | Only a fault-injection test supplied the pair. It verifies the guard in isolation. Ordinary reachability remains unproven. |
| `candidate` | The suggested pair needs one or two unobserved paths. Check earlier guards, shared inputs and domain constraints before adding a case. |
| `unknown` | No reliable comparison. Check test selection and discarded traces. |

The structural upper bound counts operands for which the expression
admits two fully evaluated paths that differ only at that operand and
flip the result. It ignores input constraints. In `a && b`, only b
can have such a pair. More tests cannot force b to run when a is false.
The checker highlights partial pairs that could have stronger evidence.
When available, it shows one test that exercised both paths. This alone
cannot establish that the remaining inputs were held constant.

Use `[fault injection]` in the test name for a deliberate break in a
collaborator contract. Include a matching control and the refusal in the
same test. These traces stay separate from ordinary observations. See
[receipt ownership](../../test/application/actions/agent_action_execution_orchestrator_test.dart)
and [protected dispatch](../../test/application/services/sql_operation_executor_test.dart).

Only complete, ordered evaluations from passing tests count. Block-local
identifiers separate concurrent `if` calls where possible. Ambiguous
streams are discarded. Repeated operands and boolean literals require
manual review. The same test can exercise multiple paths. Inspect
its assertions, including rejected effects. Constant contexts are excluded
and groups over 12 operands require manual review. Findings are advisory
and apply only to the selected tests. Never bypass a guard to force a path.

### Check mutations

Run `python -m tool.ci.check_documentation_impact --task protected --run-related --mutations`
locally. Use `--task definition` for action guards or omit `--task` for all
affected tasks. This review is opt-in because it reruns tests for each edit.

The [mutation checker](../../tool/ci/mutations.py) selects comparisons in
nonconstant Dart `&&` and `||` groups overlapping edited lines. It includes
other lines in the same decision. It changes one operator at a time,
switching `>` with `>=`, `<` with `<=`, or `==` with `!=` when the right
operand of the equality check is an integer literal. Other expressions
remain outside this measurement.

The original tests must pass first. Two runs in a temporary package
establish the observed outcomes per test. Each reached mutation runs
twice using only the test files that exercised the comparison.
Detection requires a changed boolean before a repeatable assertion
failure in the same file, test and assertion location.

| Result | Interpretation |
| --- | --- |
| `detected` | At least one ordinary test caught the edit. The report identifies an assertion to inspect. |
| `defensive` | Only tests named with `[fault injection]` caught it. |
| `survived` | The comparison changed and the selected tests passed. Check whether another operand masks the change before adding an assertion. |
| `unchanged` | The comparison ran with the same outcomes. Try the exact limit and one unit beyond it. |
| `unreached` | No observation in the controls. Check test selection and short-circuiting. |
| `inconclusive` | Unstable or incomplete evidence, an unexpected exception, or a failure unrelated to an observed flip. |

Findings are advisory. A timeout or compilation failure supplies no
detection. Compare the intended response and side effects, as in the
[negotiated SQL limits](../../test/application/services/sql_operation_executor_test.dart).
These results apply only to the selected operators and tests.

### Test earlier short-circuit exits

Run `python -m tool.ci.check_documentation_impact --run-related --short-circuit-mutations`.
Add `--task protected` to narrow the review. This includes a fresh MC/DC
run. Add `--mutations` to also exercise the numeric comparisons above.

The [short-circuit checker](../../tool/ci/short_circuit_mutations.py)
selects partial pairs outside the numeric pass. It requires a unique
outcome that skips the next operand. It evaluates the original operand
once and forces only that stopping outcome in a temporary copy. For
`s != null && s.isNotEmpty`, it can stop even for a non-null string.
It never forces the second operand to run on a null string.

Two controls identify the test files that reach the continuing side.
Each temporary suite activates just one mutation and runs twice. A
repeatable assertion must follow an observed change to the **whole
decision** in that test. Check the reported test and assertion location.
Block-local identifiers keep concurrent `if` evaluations in start order
across `await`. Unmatched or incomplete evaluations cannot be paired.
One stable suite can establish a detection even if another is inconclusive.
Survival requires conclusive evidence from every selected, applicable suite.
`masked` means the operand changed while the decision stayed the same.
`inactive` supplies no observed change. An unstable run, invalid trace
or an exception alone cannot establish detection. Investigate a survivor
before changing a test. An earlier exit can leave observable behavior
unchanged, for example when a later guard rejects the same input.

These checks are local and advisory. They supplement the partial pairs
without changing their MC/DC classification. They exercise one direction
per operand and do not measure every possible change.

### Test strict and defensive pairs

Run `python -m tool.ci.check_documentation_impact --run-related --mcdc-mutations`.
Add `--task definition` to focus on action guards. Combine with
`--mutations --short-circuit-mutations` for all three passes. Both
additional passes skip comparisons assigned to the numeric pass.

The [pair checker](../../tool/ci/short_circuit_mutations.py) first measures
MC/DC. It records each operand in evaluation order and checks the complete
decision against the Dart expression. The first changed evaluation must
move between the two observed paths. A dash means the operand was skipped.
Both controls must agree. Both mutation runs must agree on the path,
test and assertion location.

- For a strict pair, the checker changes the final operand toward the
  result of the nearest short-circuit path. The other operands stay
  fixed. Only an ordinary test with a fully evaluated pair can establish
  `detected`. A second failing test can skip an earlier operand only
  if it skips it in both runs and the same final operand alone flips
  its decision. That secondary test supplies no strict evidence.
- For a defensive pair, the checker forces the exceptional operand toward
  its ordinary value. A named `[fault injection]` test must show both the
  normal case and the injected fault. The result stays `defensive`. A
  shared guard can have several witnesses but counts as one condition.
- Review `inconclusive` and `inactive` separately. An exception, changed
  test selection, missing evaluation or a different path cannot prove
  detection. Check `survived` against the expected observable effect.
  This pass covers one mutation direction per selected condition.

### Test both mutation directions

```powershell
python -m tool.ci.check_documentation_impact --run-related --bidirectional-mutations
```

Add `--task definition` for a smaller run. Use `--base <revision>` to
include committed changes since that revision. The default compares
the working tree with `HEAD`. This slower local pass includes strict,
short-circuit and defensive pairs. It also forces the boolean result
of numeric comparisons. Keep `--mutations` for actual operator edits
and boundary values.

- Read `F->T` and `T->F` as changes to the operand before any surrounding
  negation. Each temporary suite enables one direction only in eligible
  tests that reached the source path. If any selected test loses a trace
  or diverges before the first mutation, the suite is inconclusive.
  Other tests in that file must retain their control traces. The original expression runs once per
  evaluation. Both controls must agree, as must both trials.
- A detection requires the selected path change, a changed decision
  and the same failing assertion in the same test twice. A reopened
  branch must actually evaluate its continuation. The checker never
  fills in skipped values. Fault scenarios still require both paths
  in a named injection test and stay separate from ordinary detections.
- `protected guard` withholds a direction that would assume a non-null
  value, a successful type test or a successful result checked with
  `isSuccess()` or `isError()`. This syntactic filter is conservative.
  Ambiguous or incomplete pairs also need manual review. Withheld
  directions count separately from executed mutations.
- Read the direction totals first, then the count of conditions detected
  in both directions, one or neither. A masked change leaves the decision
  unchanged. An exception, a missing trace or an unrelated failure cannot
  prove detection. Review surviving changes against the expected effect.
  These observations do not upgrade partial MC/DC evidence to strict.

#### Investigate masked directions

A masked mutation changes an operand while the whole decision keeps
its result. Check which later condition still determines the outcome.
Vary the test input so that only the relevant constraint fails. For
example, keep the response store available when checking a disabled
cache, or query a consumed key while its receipt is still present.

For a masked direction, the bidirectional checker also looks for a
named `[fault injection]` test that exercises **both** original paths.
It repeats a single mutation in that test only. Both controls must
contain the pair in the same test. The exact target and failing
assertion must repeat. The result is `defensive` with `ordinary masked`.
This establishes behavior under a simulated fault only. The ordinary
MC/DC classification stays unchanged. A surviving mutation cannot be
cleared by an injected failure.

Keep overlapping checks masked when the other constraint always rejects
the same input. The definition guard checks length and then matches
exactly 64 lowercase hexadecimal characters. Forcing the length check
to pass cannot make a short string match. Do not change the expression
or pretend that two simultaneous mutations identify one condition.

#### Investigate inconclusive directions

The bidirectional check automatically retries inconclusive directions
in fresh suites when both controls match and the two trials have the
same parsed result. A single test enables the switch at the first call
that reached the selected source path. Earlier calls and other tests
must retain their control traces. The operand can change only once.

An `isolated call N` result identifies that invocation in decision order
starting at one. The two isolated trials must reproduce the same trace
and assertion. If reopening a short circuit takes a different continuation,
the report shows the actual path. It must have appeared in ordinary MC/DC
observations, preserve the evaluated prefix and shared operand values,
and change the decision. Defensive pairs always require the original
target. A passing isolated test cannot establish survival.

If a direction remains inconclusive, check for a timeout, a missing
mock response or an unchecked result before the assertion. Complete
unexpected work in the test double, await concurrent calls, and assert
the result type before reading its contents. Never count the timeout
or exception itself as a detection.

For a concrete example, the [SQL contract test](../../test/application/rpc/sql_operation_contract_test.dart)
checks the same bounded update on both routes. A read-only plan would
already fail the write requirement and could hide an incorrect insert-only
restriction. For asynchronous [receipt checks](../../test/application/actions/agent_action_execution_orchestrator_test.dart),
await all concurrent replies before the first assertion. A late observation
after a failure invalidates that trace.
