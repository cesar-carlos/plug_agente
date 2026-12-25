"""Opt-in two-fault checks in disposable copies of the reviewed Flutter tests."""

from __future__ import annotations

import re
import secrets
import tempfile
from collections import Counter, defaultdict
from dataclasses import replace
from hashlib import sha256
from itertools import combinations
from pathlib import Path
from typing import NamedTuple

from tool.ci import short_circuit_mutations as m
from tool.ci.guard_assertions import challenges, clone
from tool.ci.guard_expectations import SCENARIOS, Effect, Probe, Scenario
from tool.ci.guard_negatives import MATCHERS


# Keyed by suite and both (injection line, invocation) pairs. A different
# failure anywhere else, even in this test, supplies no evidence.
BACKUPS = {
    ("agent_action_execution_orchestrator_test.dart", (49, 1), (49, 2)): "216:11",
    ("agent_action_execution_orchestrator_test.dart", (50, 1), (50, 2)): "217:11",
    ("rpc_request_schema_validator_test.dart", (33, 11), (33, 23)): "42:11",
    ("rpc_batch_inbound_handler_parallel_test.dart", (206, 1), (208, 1)): "213:5",
}

# Original observation -> second observation, primary matcher, independent
# input check. These locations share the reviewed source + suite fingerprint.
CROSS_SITES = {
    ("sql_operation_contract_test.dart", 64):
        (81, 82, "accepted.steps.map((step) => step.effect)", "84:5"),
    ("sql_operation_capability_test.dart", 55):
        (58, 59, "advertisement['protectedBatch']", "63:5"),
    ("rpc_batch_inbound_handler_parallel_test.dart", 194):
        (198, 199, "replyIds", "214:5"),
}


class Plan(NamedTuple):
    scenario: Scenario
    cases: dict[str, tuple[str, tuple[int, ...]]]
    probes: list[Probe | Effect]
    pairs: list[tuple[int, int]]
    conflicts: list[tuple[int, int]]
    locations: list[str]
    cross: dict[tuple[int, int], tuple[int, str]]


def matrix(scenario):
    """Two guards can review the same observation. Inject it only once."""
    probes = list(dict.fromkeys(
        c.probe for entry in scenario.checks.values() for c in challenges(entry)
    ))
    pairs, conflicts = [], []
    for a, b in combinations(range(len(probes)), 2):
        x, y = probes[a], probes[b]
        same = (x.line, x.occurrence) == (y.line, y.occurrence)
        (conflicts if same else pairs).append((a, b))
    return probes, pairs, conflicts


def cross_matrix(scenario, probes, conflicts):
    """Keep collisions excluded. Exercise both orders at distinct boundaries."""
    expanded, peers, cross = list(probes), {}, {}
    for i in sorted({i for pair in conflicts for i in pair}):
        p = probes[i]
        site = CROSS_SITES.get((Path(scenario.suite).name, p.line))
        if not site:
            raise ValueError("A new collision requires an independently reviewed observation")
        line, assertion, actual, backup = site
        if (line == p.line or assertion == p.assertion or p.occurrence != 1
                or int(backup.split(":")[0]) <= int(p.secondary.split(":")[0])):
            raise ValueError("Invalid cross-check locations")
        if isinstance(p, Probe):
            peer = replace(p, line=line, assertion=assertion, actual=actual)
        else:
            # Mirror the same ID loss or duplication on the returned IDs.
            if not all("dispatched." in expr for expr in (p.valid, p.action, p.changed)):
                raise ValueError("Review the dispatch effect before mirroring it")
            peer = replace(p, line=line, assertion=assertion,
                           valid=p.valid.replace("dispatched.", actual + "."),
                           action=p.action.replace("dispatched.", actual + "."),
                           changed=p.changed.replace("dispatched.", actual + "."))
        peers[i] = len(expanded), backup
        expanded.append(peer)
    for a, b in conflicts:
        for i, j in ((a, b), (b, a), (a, a), (b, b)):
            k, backup = peers[j]
            if probes[i].secondary != expanded[k].secondary:
                raise ValueError("Crossed faults require a shared comparison")
            cross[i, k] = j, backup
    return expanded, cross


def matching_control(passive, normal, blind, repeat, backup):
    """Equal corruptions must pass only when the independent check is weakened."""
    reference, error = passive
    trace, failure = normal
    mark = f"s{backup.split(':')[0]};"
    return bool(reference and not error and failure == backup and reference.count(mark) == 1
                and reference.startswith(trace + mark)
                and blind == repeat == (reference.replace(mark, "d" + mark[1:]), None))


def complete(ids, trace):
    events = trace.split(";")
    return (events.pop() == "" and sorted(events) == sorted(f"{tag}{i}" for i in ids for tag in "ow")
            and all(events.index(f"o{i}") < events.index(f"w{i}") for i in ids))


def markers(trace):
    return re.sub(r"s\d+;", "", trace)


def drift_control(ids, passive, first, repeat, secondary):
    """The earlier call must succeed, the later one must refuse the extra increment."""
    reference, error = passive
    if not reference or error or first != repeat:
        return False
    for a, b in (ids, ids[::-1]):
        if markers(reference) == f"o{a};o{b};w{a};w{b};":
            return first == (f"o{a};b{b};w{a};", secondary)
    return False


def classify(ids, later, controls, passive, first, repeat, *, backup=None):
    reference, error = passive
    if not controls or first != repeat or error or not reference or not complete(ids, markers(reference)):
        return "unverified"
    trace, failure = first
    trace = markers(trace)
    if complete(ids, trace):
        checks = {f"s{loc.split(':')[0]};" for loc in later}
        if (not all(mark in reference for mark in checks) or markers(reference) != trace
                or not reference.startswith(first[0])):
            return "unverified"
        if failure is None:
            return "escaped" if first == passive else "unverified"
        if failure in later and reference.startswith(first[0] + f"s{failure.split(':')[0]};"):
            return "rejected"
        if failure == backup and all(mark in first[0] for mark in checks):
            return "rescued"
    # A previous side effect may invalidate a second precondition, or a
    # secondary assertion may end the test before the second observation.
    for i, j in (ids, ids[::-1]):
        if trace == f"o{i};w{i};" and failure == later[ids.index(i)]:
            return "interrupted"
        if (trace in (f"o{i};b{j};w{i};", f"o{i};w{i};b{j};")
                and failure == later[ids.index(i)]):
            return "blocked"
    return "unverified"


# One group per variant gives each run its own state, setup and teardown.
# Keep original line numbers. Every trigger and weak match carries its own ID.
_HARNESS = """
class _Trial {
  _Trial(this.mode, this.ids);
  final String mode;
  final Set<int> ids;
  final counts = <int, int>{};
  final pending = <int, List<int>>{};
  final increments = <int, int>{};
  bool get active => mode != 'passive';
  bool get weakenInput => active && mode == 'blind';
  bool wants(int id, int occurrence) => ids.contains(id) &&
      counts.update(id, (n) => n + 1, ifAbsent: () => 1) == occurrence;
  void observe(int id, int line, bool valid) {
    if (!valid) {
      print('NONCE:b$id;');
      return;
    }
    print('NONCE:o$id;');
    if (mode != 'strong') (pending[line] ??= []).add(id);
  }
  T value<T>(int id, int call, int line, T real, bool Function(T) valid, T wrong) {
    if (!wants(id, call)) return real;
    final ok = valid(real);
    observe(id, line, ok);
    return active && ok ? wrong : real;
  }
  void increment(int id, int line, bool matches, int Function() read, void Function() advance) {
    final prior = increments[line] ?? 0;
    if (!matches || read() != prior) {
      observe(id, line, false);
      return;
    }
    if (active) {
      advance();
      if (read() != prior + 1) {
        observe(id, line, false);
        return;
      }
      increments[line] = prior + 1;
      // Deliberately unaccounted change in a separate negative control.
      if (mode == 'drift' && prior == 0) advance();
    }
    observe(id, line, true);
  }
  bool weak(int line) => pending.containsKey(line);
  void checked(int line) {
    for (final id in pending.remove(line) ?? <int>[]) {
      print('NONCE:w$id;');
    }
  }
}
"""


def effect_code(i, p):
    prefix = f" if (trial.wants({i}, {p.occurrence})) {{ "
    if p.counter:
        guard = f"{p.counter} == 0 && "
        if (not p.valid.startswith(guard) or p.action != f"{p.counter}++"
                or p.changed != f"{p.counter} == 1"):
            raise ValueError("Review the counter precondition and unit increment")
        return (prefix + f"trial.increment({i}, {p.assertion}, {p.valid[len(guard):]}, "
                f"() => {p.counter}, () {{ {p.action}; }}); }}")
    return (prefix + f"if ({p.valid}) {{ if (trial.active) {{ {p.action}; }} "
            f"trial.observe({i}, {p.assertion}, !trial.active || ({p.changed})); "
            f"}} else {{ trial.observe({i}, {p.assertion}, false); }} }}")


def instrument(code, scenario, probes, nonce, cases, cross):
    lines = code.splitlines()
    if lines.count("void main() {") != 1:
        raise ValueError("Review the Flutter entry point")
    lines[lines.index("void main() {")] = "void _register(_Trial trial) {"
    assertions, observations = defaultdict(list), defaultdict(list)
    locations = []
    for i, p in enumerate(probes):
        if not p.secondary:
            raise ValueError("Each fault needs a reviewed secondary assertion")
        _, location = clone(code, scenario.name, p, nonce, False)
        locations.append(location)
        assertions[p.assertion or p.line].append(i)
        observations[p.line].append(i)

    effects = defaultdict(str)
    for n, ids in observations.items():
        expression = None
        for i in ids:
            p = probes[i]
            target = p.assertion or n
            if isinstance(p, Effect):
                effects[n] += effect_code(i, p)
                continue
            if expression is None:
                actual = expression = p.actual
            if actual != p.actual:
                raise ValueError("Ambiguous expressions on a shared line")
            if p.catches:
                expression = (f"(() {{ try {{ return {actual}; }} on SqlOperationFailure catch (v) {{ "
                              f"if (trial.wants({i}, {p.occurrence})) {{ final ok = {p.valid}; "
                              f"trial.observe({i}, {target}, ok); if (trial.active && ok) return {p.wrong}; }}"
                              " rethrow; } })()")
            else:
                expression = (f"trial.value({i}, {p.occurrence}, {target}, {expression}, "
                              f"(v) => {p.valid}, {p.wrong})")
        if expression:
            lines[n-1] = lines[n-1].replace(actual, expression)

    matchers = MATCHERS[Path(scenario.suite).name].copy()
    for (_, k), (j, _) in cross.items():
        matchers[probes[k].assertion] = matchers[probes[j].assertion]
    for n, ids in assertions.items():
        weak = matchers[n]
        first = probes[ids[0]]
        # throwsA observes the refusal inside the matcher. All other probes
        # arm the weak matcher only after the selected occurrence is seen.
        if isinstance(first, Probe) and first.catches:
            gate = f"trial.mode != 'strong' && trial.ids.contains({ids[0]})"
            prefix, original = lines[n-1].rsplit(", invalid);", 1)[0], "invalid"
            suffix = ""
        else:
            gate = f"trial.weak({n})"
            prefix, args = lines[n-1].split(", ", 1)
            original, sep, reason = args.removesuffix(");").partition(", reason: ")
            suffix = sep + reason
        lines[n-1] = f"{prefix}, {gate} ? {weak} : ({original}){suffix}); trial.checked({n});"

    # In a separate negative control, retain the actual and weaken just the
    # independent check. Preserve the exact column of the original expect.
    for backup in {loc for _, loc in cross.values()}:
        n, column = map(int, backup.split(":"))
        line = lines[n-1]
        if (n in assertions or not line.endswith(");") or line.index("expect(") + 1 != column
                or line.count(", ") != 1):
            raise ValueError("Review the independent input assertion")
        prefix, expected = line[:-2].split(", ")
        lines[n-1] = (f"{prefix}, trial.weakenInput ? anything : ({expected})); "
                      f"print(trial.weakenInput ? '{nonce}:d{n};' : '{nonce}:s{n};');")

    # Prove that a passing pair actually reached its independent checks.
    # A line can also be the primary matcher of a different fault.
    for n in {int(p.secondary.split(":")[0]) for p in probes}:
        mark = f"print('{nonce}:s{n};');"
        if n in assertions:
            reset = f"trial.checked({n});"
            lines[n-1] = lines[n-1].replace(reset, f"if (!trial.weak({n})) {mark} {reset}")
        else:
            end = next(k for k in range(n-1, len(lines)) if lines[k].endswith(");"))
            lines[end] += " " + mark
    for n, effect in effects.items():
        lines[n-1] += effect
    registrations = [f"group('{name}', () => _register(_Trial('{mode}', <int>{{{','.join(map(str, ids))}}})));"
                     for name, (mode, ids) in cases.items()]
    body = "\n".join(lines) + _HARNESS.replace("NONCE", nonce)
    return body + "\nvoid main() {\n" + "\n".join(registrations) + "\n}\n", locations


def shared_counter(x, y):
    return (isinstance(x, Effect) and isinstance(y, Effect) and x.counter is not None
            and (x.counter, x.assertion, x.secondary) == (y.counter, y.assertion, y.secondary))


def variants(index, probes, pairs, cross=None):
    tests = [("passive", ())]
    for i in range(len(probes)):
        tests.extend((mode, (i,)) for mode in ("passive", "strong", "weak"))
    for ids in pairs:
        tests.extend((mode, ids) for mode in ("passive", "weak"))
        if shared_counter(*(probes[i] for i in ids)):
            tests.append(("drift", ids))
    for ids, (j, _) in (cross or {}).items():
        tests.extend((mode, ids) for mode in ("passive", "weak"))
        if ids[0] == j:
            tests.append(("blind", ids))
    return {f"p{index}x{n}": case for n, case in enumerate(tests)}


def execute(dest, nonce, plans):
    pattern = "|".join(f"^p{i}x[0-9]+ {re.escape(plan.scenario.name).replace(chr(92)+' ', ' ')}$"
                       for i, plan in enumerate(plans.values()))
    runs = {}
    marker = re.compile(rf"{nonce}:(?P<mark>[owbsd]\d+;)")
    for file, stream, rc in m.suites(dest, sorted(plans), name_pattern=pattern):
        scenario, cases, *_ = plans[file]
        run = m.read_run(stream, rc, dest, {file}, nonce, -1, pattern=marker)
        keys = {(file, f"{name} {scenario.name}"): case for name, case in cases.items()}
        if not run or run.traces.keys() != keys.keys():
            raise ValueError(f"Incomplete or unreliable pair run for {file}")
        runs[file] = {case: (run.traces[key], run.failures.get(key)) for key, case in keys.items()}
    return runs


def report(plan, first, repeat):
    scenario, _, probes, pairs, conflicts, locations, cross = plan

    def stable(mode, ids):
        key = mode, ids
        return first[key] if first[key] == repeat[key] else (None, None)

    base, failed = stable("passive", ())
    baseline = base is not None and not markers(base) and failed is None
    singles = []
    for i, p in enumerate(probes):
        passive, error = stable("passive", (i,))
        strong, primary = stable("strong", (i,))
        weak, secondary = stable("weak", (i,))
        ok = bool(baseline and passive and not error and markers(passive) == f"o{i};w{i};"
                  and f"s{p.secondary.split(':')[0]};" in passive
                  and strong and markers(strong) == f"o{i};" and primary == locations[i]
                  and weak and markers(weak) == f"o{i};w{i};" and secondary == p.secondary)
        singles.append(ok)
        print(f"  {i} line {p.line} call {p.occurrence} {locations[i]} -> {p.secondary}"
              f" {'verified' if ok else 'unverified'}")
    counts = Counter()
    for ids in conflicts:
        print(f"  {ids} conflicting substitutions")
    for ids in pairs:
        later = tuple(probes[i].secondary for i in ids)
        controls = all(singles[i] for i in ids)
        if shared_counter(*(probes[i] for i in ids)):
            drift = "drift", ids
            guarded = drift_control(ids, stable("passive", ids), first[drift], repeat[drift], later[0])
            print(f"  {ids} drift {'verified' if guarded else 'unverified'} | {first[drift]}")
            controls = controls and guarded
        key = "weak", ids
        sites = sorted((probes[i].line, probes[i].occurrence) for i in ids)
        backup = BACKUPS.get((Path(scenario.suite).name, *sites))
        outcome = classify(ids, later, controls, stable("passive", ids), first[key], repeat[key], backup=backup)
        counts[outcome] += 1
        print(f"  {ids} {outcome} | {first[key]} | expected {later}")
    extra = Counter()
    for ids, (j, backup) in cross.items():
        i, k = ids
        passive, trial = stable("passive", ids), first["weak", ids]
        same = i == j
        controls = all(singles[x] for x in (i, j, k))
        later = (probes[i].secondary, probes[k].secondary)
        outcome = classify(ids, later, controls, passive, trial, repeat["weak", ids],
                           backup=backup if same else None)
        if same and outcome != "escaped":
            if outcome != "rescued" or not matching_control(
                    passive, trial, first["blind", ids], repeat["blind", ids], backup):
                outcome = "unverified"
        extra[outcome] += 1
        kind = "matching" if same else "crossed"
        evidence = f" | blind {first['blind', ids]}" if same else ""
        print(f"  {kind} ({i}, {j}) {outcome} | sites {probes[i].line}, {probes[k].line} | {trial}{evidence}")
    return counts, sum(singles), len(probes), len(conflicts), extra


def verified_matrix(counts, candidates):
    # Losing one observation is a coverage gap, never a detected pair.
    return (candidates > 0 and sum(counts.values()) == candidates
            and counts["rejected"] + counts["rescued"] == candidates)


def main():
    root = Path.cwd()
    nonce = secrets.token_hex(12)
    plans = {}
    with tempfile.TemporaryDirectory() as tmp:
        dest = Path(tmp)
        m.copy_package(root, dest)
        for i, scenario in enumerate(SCENARIOS):
            if not m.local_flutter(scenario.suite):
                raise ValueError("Pair checks require local Flutter tests")
            code = (dest / scenario.suite).read_text(encoding="utf-8")
            source = (dest / scenario.source).read_text(encoding="utf-8")
            if sha256((source + "\0" + code).encode()).hexdigest() != scenario.fingerprint:
                raise ValueError(f"Review the source and test for {scenario.suite}")
            probes, pairs, conflicts = matrix(scenario)
            probes, cross = cross_matrix(scenario, probes, conflicts)
            cases = variants(i, probes, pairs, cross)
            body, locations = instrument(code, scenario, probes, nonce, cases, cross)
            file = Path(scenario.suite).with_name(f"pairs{i}_{Path(scenario.suite).name}").as_posix()
            with (dest / file).open("x", encoding="utf-8") as out:
                out.write(body)
            plans[file] = Plan(scenario, cases, probes, pairs, conflicts, locations, cross)
        variant_count = sum(len(plan.cases) for plan in plans.values())
        print(f"Running {variant_count} test variants twice...", flush=True)
        first = execute(dest, nonce, plans)
        repeat = execute(dest, nonce, plans)
        counts, extra = Counter(), Counter()
        singles = total = excluded = 0
        for file, plan in plans.items():
            scenario = plan.scenario
            for path in [scenario.source, scenario.suite]:
                if (root / path).read_bytes() != (dest / path).read_bytes():
                    raise ValueError(f"{path} changed during the review")
            print(f"{scenario.suite} | {scenario.name}")
            results, ok, size, conflicts, paired = report(plan, first[file], repeat[file])
            counts.update(results)
            extra.update(paired)
            singles += ok
            total += size
            excluded += conflicts
        candidates = sum(len(plan.pairs) for plan in plans.values())
        matching = sum(len({i for pair in plan.conflicts for i in pair}) for plan in plans.values())
        print(f"Isolated: {singles}/{total}. Conflicting: {excluded}. Pairs: {candidates}.")
        print(dict(counts))
        print(f"Across observations: {dict(extra)}")
        return int(singles != total or not verified_matrix(counts, candidates)
                   or extra != Counter(rejected=2 * excluded, rescued=matching))


if __name__ == "__main__":
    raise SystemExit(main())
