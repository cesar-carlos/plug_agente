"""Check reviewed guard assertions in disposable Flutter suites, without bypassing guards."""

from __future__ import annotations

import argparse
import json
import re
from functools import partial
from hashlib import sha256
from pathlib import Path

from tool.ci import short_circuit_mutations as m
from tool.ci.guard_expectations import SCENARIOS, Challenge, Effect, Probe
from tool.ci.guard_negatives import weaken
from tool.ci.mcdc import run_mcdc


def rejected(pair, path, key, location, control, trial, repeat, *, later_calls=0):
    """Credit only the intended matcher, after the intended outcome, with unchanged peers."""
    if (not trial or trial != repeat or control.failures or trial.failures != {key: location}
            or trial.traces.keys() != control.traces.keys() or key not in control.traces
            or any(trial.traces[k] != v for k, v in control.traces.items() if k != key)):
        return False
    actual = trial.traces[key]
    if not control.traces[key].startswith(actual):
        return False
    paths = m.vectors(actual, pair, active=False)
    return bool(paths and 0 <= later_calls < len(paths) and paths[-1 - later_calls] == (path, False))


def clone(code: str, name: str, probe: Probe | Effect, nonce: str, active: bool):
    """Keep the original matcher and line numbers. Evaluate its actual argument just once."""
    lines = code.splitlines(keepends=True)
    assertion = probe.assertion or probe.line
    location = f"{assertion}:{lines[assertion - 1].index('expect(') + 1}"
    if probe.secondary:
        later, column = map(int, probe.secondary.split(":"))
        if (not assertion < later <= len(lines) or lines[later - 1].count("expect(") != 1
                or lines[later - 1].index("expect(") + 1 != column):
            raise ValueError("Review the secondary assertion location")
        if isinstance(probe, Probe) and probe.catches:
            # Capture only a successful return. A genuine refusal leaves the plan unset.
            binding = re.fullmatch(r"expect\(\(\) => (\w+) = " + re.escape(probe.actual) + r", invalid\);",
                                   lines[assertion - 1].strip())
            if (probe.line != assertion or not binding
                    or not lines[later - 1].strip().startswith(f"expect({binding[1]} != null, ")):
                raise ValueError("Refusal probe requires the captured plan at both assertions")
        elif isinstance(probe, Probe):
            # A substitution inside expect cannot be observed by a second matcher.
            binding = re.fullmatch(r"final (\w+) = " + re.escape(probe.actual) + ";", lines[probe.line - 1].strip())
            if (probe.line >= assertion or not binding
                    or f"expect({binding[1]}," not in lines[assertion - 1]):
                raise ValueError("Secondary evidence requires a shared result before the first assertion")
    helper = f"_challenge{nonce}"
    # All reviewed suites start with a single-line import.
    if not lines[0].startswith("import "):
        raise ValueError("Review the test imports")
    lines[0] = f"import 'package:test_api/hooks.dart' as h{nonce}; " + lines[0]
    literal = json.dumps(name).replace("$", r"\$")
    if isinstance(probe, Effect):
        line = lines[probe.line - 1].rstrip()
        if not line.endswith(";") or assertion <= probe.line:
            raise ValueError("Effect requires a complete statement before the assertion")
        # Record the marker only after the altered double reports the reviewed state.
        change = f"{probe.action}; if ({probe.changed}) " if active else ""
        lines[probe.line - 1] = (
            f"{line} if (h{nonce}.TestHandle.current.name == {literal} && "
            f"++{helper}Count == {probe.occurrence} && ({probe.valid})) {{ "
            f"{change}print('{nonce}:observation'); }}\n"
        )
        return "".join(lines) + f"\nint {helper}Count = 0;\n", location
    actual = probe.actual
    if probe.catches:
        # Return a real accepted plan in place of the expected typed refusal.
        replacement = (f"(() {{ try {{ return {actual}; }} on SqlOperationFailure catch (error) {{ "
                       f"if ({helper}(error, (v) => {probe.valid}, null) == null) return {probe.wrong}; rethrow; }} }})()")
    else:
        replacement = f"{helper}({actual}, (v) => {probe.valid}, {probe.wrong})"
    line = lines[probe.line - 1]
    if line.count(actual) != 1:
        raise ValueError("Missing or ambiguous observation. Review the test.")
    lines[probe.line - 1] = line.replace(actual, replacement)
    result_type = "T" if probe.secondary and not probe.catches else "Object?"
    return "".join(lines) + f"""
int {helper}Count = 0;
{result_type} {helper}<T>(T value, bool Function(T) valid, {result_type} wrong) {{
  if (h{nonce}.TestHandle.current.name != {literal} ||
      ++{helper}Count != {probe.occurrence} || !valid(value)) return value;
  print('{nonce}:observation');
  return {'wrong' if active else 'value'};
}}
""", location


def checkpoint(stream, nonce, group, name, *, weak_delay=None):
    """Bind a unique observation and optional weak match to the same test and decisions."""
    test_id = None
    seen = 0
    position = None
    finished = False
    matched = False
    for line in stream.splitlines():
        event = json.loads(line)
        if event["type"] == "testStart" and event["test"]["name"] == name:
            if test_id is not None:
                return None
            test_id = event["test"]["id"]
        if event["type"] in {"error", "testDone"} and event["testID"] == test_id:
            finished = True
        if event["type"] != "print":
            continue
        message = event["message"]
        if message == f"{nonce}:observation":
            if finished or test_id is None or event["testID"] != test_id or position is not None:
                return None
            position = seen
        elif message == f"{nonce}:weakened":
            if (weak_delay is None or matched or finished or event["testID"] != test_id
                    or position is None or seen != position + weak_delay):
                return None
            matched = True
        elif event["testID"] == test_id and message.startswith((f"{nonce}:g{group}@", f"{nonce}:g{group}:")):
            if message.endswith((":DT", ":DF")):
                seen += 1
    return position if matched == (weak_delay is not None) else None


def trials(dest, nonce, cases, *, weakened=False):
    results = {}
    for file, stream, code in m.suites(dest, sorted(cases)):
        stop, key, _, probe = cases[file]
        stream = stream.replace(Path(file).name, Path(key[0]).name)
        delay = probe.remaining if isinstance(probe, Effect) else 0
        position = checkpoint(stream, nonce, stop.group, key[1], weak_delay=delay if weakened else None)
        run = m.observe(dest, key[0], stream, code, nonce, -1, stop)
        results[file] = position, run
    return results


def challenges(entry):
    left, right, first, second, *extra = entry
    result = [Challenge("primary", left, first), Challenge("primary", right, second), *extra]
    if (any(c.vector not in (left, right) for c in result)
            or len({(c.vector, c.label) for c in result}) != len(result)
            or len({(c.vector, c.probe) for c in result}) != len(result)):
        raise ValueError("Ambiguous guard challenge or unrelated path")
    return result


def confirmed(pair, challenge, key, location, control, neutral, active, repeated_neutral, repeated_active):
    position, trial = active
    probe = challenge.probe
    remaining = probe.remaining if isinstance(probe, Effect) else 0
    if (not position or not 0 <= probe.later_calls < position or remaining < 0
            or neutral != repeated_neutral or neutral != (position, control)
            or position != repeated_active[0] or not trial or key not in trial.traces
            or trial.traces[key].count("D") != position + remaining):
        return False
    return rejected(pair, challenge.vector, key, location, control, trial, repeated_active[1],
                    later_calls=probe.later_calls + remaining)


def negative_confirmed(pair, challenge, key, location, control, reference, neutral, active,
                       repeated_neutral, repeated_active):
    """Require the weak match and any independent later rejection in both full traces."""
    expected = reference, control
    if not reference or neutral != expected or repeated_neutral != expected:
        return False
    later = challenge.probe.secondary
    if later:
        expected = reference, m.Run(control.traces, {key: later})
    if active != expected or repeated_active != expected:
        return False
    return not confirmed(pair, challenge, key, location, control, neutral, active, repeated_neutral, repeated_active)


def verify(dest, nonce, sources, stops, withheld, original, repeat, *, negative_controls=False):
    """Challenge both paths of each selected contract. No effect on mutation totals."""
    plans = {(s.source, *site): (s, entry) for s in SCENARIOS for site, entry in s.checks.items()}
    cases, weak_cases, checks = {}, {}, {}
    for i, stop in enumerate(stops):
        pair = withheld.get((stop.group, stop.index))
        site = stop.path, stop.line, stop.column
        if not pair or site not in plans or pair.force == stop.force:
            continue
        scenario, entry = plans[site]
        suite = scenario.suite
        control = original.get((i, suite))
        key = suite, scenario.name
        if not control or (pair.source, pair.target) != entry[:2]:
            continue
        if m.guard_witness(pair, control, repeat.get((i, suite))) != key:
            continue
        code = (dest / suite).read_text(encoding="utf-8")
        digest = sha256((sources[stop.path] + "\0" + code).encode()).hexdigest()
        if digest != scenario.fingerprint:
            continue
        for challenge in challenges(entry):
            probe = challenge.probe
            files, weak_files = [], []
            for active in (False, True):
                content, location = clone(code, scenario.name, probe, nonce, active)
                suffix = f"{nonce}_{len(cases):03}_{Path(suite).name}"
                variants = [("g", cases, files, content)]
                if negative_controls:
                    variants.append(("w", weak_cases, weak_files, weaken(content, suite, scenario.name, probe, nonce)))
                for prefix, collection, names, body in variants:
                    file = Path(suite).with_name(prefix + suffix).as_posix()
                    with (dest / file).open("x", encoding="utf-8") as copy:
                        copy.write(body)
                    collection[file] = stop, key, location, probe
                    names.append(file)
            checks[site, challenge] = control, files, weak_files
    print(f"Repeating {len(cases)} passive and altered assertion suites...", flush=True)
    runs = trials(dest, nonce, cases)
    repeats = trials(dest, nonce, cases)
    if negative_controls:
        print(f"Repeating {len(weak_cases)} deliberately weakened assertion suites...", flush=True)
        runs.update(trials(dest, nonce, weak_cases, weakened=True))
        repeats.update(trials(dest, nonce, weak_cases, weakened=True))
    complete = passed = total = negatives = secondary = 0
    for pair in withheld.values():
        line, col, *_ = pair.decision.leaves[pair.index]
        site = pair.decision.path, line, col
        if site not in plans:
            print(f"Guard assertion {site[0]}:{line}:{col} unverified | no reviewed scenario")
            continue
        expected = challenges(plans[site][1])
        total += len(expected)
        verified = checked = 0
        for challenge in expected:
            label = f"Guard assertion {site[0]}:{line}:{col} {challenge.vector} {challenge.label}"
            if (site, challenge) not in checks:
                print(f"{label} unverified | review the files, paired paths and named test")
                continue
            control, (neutral, active), weak_files = checks[site, challenge]
            _, key, location, probe = cases[active]
            ok = confirmed(pair, challenge, key, location, control, runs[neutral], runs[active],
                           repeats[neutral], repeats[active])
            verified += int(ok)
            print(f"{label} {'rejected' if ok else 'unverified'} | {key[0]} | {key[1]} "
                  f"| observation {probe.line} | assertion {location}")
            if negative_controls:
                weak_neutral, weak_active = weak_files
                detected = ok and negative_confirmed(
                    pair, challenge, key, location, control, runs[neutral][0], runs[weak_neutral], runs[weak_active],
                    repeats[weak_neutral], repeats[weak_active])
                checked += int(detected)
                later = probe.secondary if detected else None
                secondary += int(bool(later))
                print(f"Negative control {site[0]}:{line}:{col} {challenge.vector} {challenge.label} "
                      f"{'withheld' if detected else 'unverified'} | {key[0]} | assertion {location}"
                      + (f" | later rejection {later}" if later else ""))
        complete += int(verified == len(expected) and (not negative_controls or checked == len(expected)))
        passed += verified
        negatives += checked
    print(f"Guard challenges: {passed}/{total} rejected.")
    if negative_controls:
        print(f"Negative controls: {negatives}/{total} withheld. "
              f"{negatives - secondary} escaped, {secondary} caught by a later assertion.")
    print(f"Guard assertions: {complete}/{len(withheld)} pairs verified. No mutation credit.")
    return complete


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--negative-controls", action="store_true",
                        help="Also require each deliberately weakened assertion to lose its evidence.")
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[2]
    targets = {}
    for scenario in SCENARIOS:
        targets.setdefault(scenario.source, set()).update(line for line, _ in scenario.checks)
    sources = {p: (root / p).read_text(encoding="utf-8") for p in targets}
    tests = {s.suite for s in SCENARIOS}
    decisions = run_mcdc(root, targets, tests, sources, details=False)
    total = m.run_stops(root, targets, tests, sources, decisions, bidirectional=True,
                        guard_check=partial(verify, negative_controls=args.negative_controls), controls_only=True)
    return 0 if total == sum(len(s.checks) for s in SCENARIOS) else 1


if __name__ == "__main__":
    raise SystemExit(main())
