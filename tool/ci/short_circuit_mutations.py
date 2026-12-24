"""Opt-in mutations for observed MC/DC pairs in disposable Dart suites."""

from __future__ import annotations

import json
import re
import secrets
import shutil
import subprocess
import tempfile
from collections import Counter, defaultdict
from dataclasses import dataclass
from pathlib import Path

from tool.ci.condition_outcomes import copy_package, rewrite, wrap
from tool.ci.mcdc import Decision, assess
from tool.ci.mutations import Run, read_run
from tool.ci.related_checks import local_flutter, parse_dart


@dataclass(frozen=True)
class Pair:
    decision: Decision
    index: int
    source: str
    target: str
    fault_test: str | None

    @property
    def force(self):
        return self.target[self.index]


def select_pair(decision, index, assessment):
    """Only use a previously observed opposite path, never an invented combination."""
    if decision.ambiguous or decision.coupled or not assessment.pair:
        return None
    a, b = assessment.pair
    if assessment.status == "strict":
        # The final operand can be biased towards the result of its nearest
        # short-circuit path. This also respects negation in the expression.
        if index != len(a) - 1 or "-" in a + b:
            return None
        skipped = [v for v in decision.paths if v[index] == "-"]
        if not skipped:
            return None
        nearest = min(skipped, key=lambda v: sum(x != y for x, y in zip(a, v)))
        if decision.paths[nearest] == decision.paths[a]:
            a, b = b, a
        return Pair(decision, index, a, b, None)
    if assessment.status == "defensive" and assessment.shared_test:
        ordinary = {v[index] for v in decision.examples if v[index] != "-"}
        if len(ordinary) == 1:
            if a[index] in ordinary:
                a, b = b, a
            if b in decision.examples:
                return Pair(decision, index, a, b, assessment.shared_test)
    return None


@dataclass(frozen=True)
class Stop:
    path: str
    group: int
    index: int
    line: int
    column: int
    start: int
    end: int
    outer: tuple[int, int]
    force: str
    scope: int | None = None
    pair: Pair | None = None


def directions(decision, index, assessment):
    if decision.ambiguous or decision.coupled or not assessment.pair:
        return
    if assessment.status == "defensive":
        pair = select_pair(decision, index, assessment)
        if not pair:
            return
        fault = pair.fault_test
    elif assessment.status in {"strict", "short-circuit"}:
        fault = None
    else:
        return
    a, b = assessment.pair
    for source, target in ((a, b), (b, a)):
        yield Pair(decision, index, source, target, fault)


def select_stops(sources, targets, decisions: dict[int, Decision], *, pairs=False, bidirectional=False) -> list[Stop]:
    parsed = parse_dart({path: sources[path] for path in targets if targets[path]}, probes=True)
    groups = {(path, tuple(map(tuple, group["leaves"]))): group
              for path, result in parsed.items() for group in result["decisions"]}
    stops = []
    for key, decision in decisions.items():
        group = groups[decision.path, tuple(map(tuple, decision.leaves))]
        numeric = {(row[2], row[3]) for row in group["mutations"]}
        for i, (line, col, start, end) in enumerate(decision.leaves):
            assessment = assess(decision, i)
            if bidirectional:
                options = list(directions(decision, i, assessment))
                if not options:
                    print(f"  {decision.path}:{line}:{col} no reliable pair. Review both directions manually.")
                for pair in options:
                    if group["guardBypass"][i] == pair.force:
                        print(f"  {decision.path}:{line}:{col} {pair.source[i]}->{pair.force} protected guard")
                        continue
                    stops.append(Stop(decision.path, key, i, line, col, start, end,
                                      (group["start"], group["end"]), pair.force, group.get("scope"), pair))
                continue
            if (start, end) in numeric:
                continue
            if pairs:
                pair = select_pair(decision, i, assessment)
                if pair:
                    stops.append(Stop(decision.path, key, i, line, col, start, end,
                                      (group["start"], group["end"]), pair.force, group.get("scope"), pair))
                elif assessment.status in {"strict", "defensive"}:
                    print(f"  {decision.path}:{line}:{col} no reliable mutation direction. Review manually.")
                continue
            if assessment.status != "short-circuit":
                continue
            # Only bias the operand towards skipping its immediate successor.
            sides = {v[i] for v in decision.paths if i + 1 < len(v) and v[i] != "-" and v[i+1] == "-"}
            if len(sides) == 1 and not decision.ambiguous:
                stops.append(Stop(decision.path, key, i, line, col, start, end,
                                  (group["start"], group["end"]), sides.pop(), group.get("scope")))
            else:
                print(f"  {decision.path}:{line}:{col} no unambiguous stopping side. Review manually.")
    return stops


def instrument(sources, stops: list[Stop], nonce: str):
    edits = defaultdict(lambda: defaultdict(list))
    switches = defaultdict(list)
    seen = set()
    wrapped = set()
    selected = {(s.group, s.index) for s in stops}
    for number, stop in enumerate(stops):
        positions = edits[stop.path]
        local = f"_frame{nonce}_{stop.group}"
        frame = f"@${local}" if stop.scope is not None else ""
        if stop.group not in seen:
            seen.add(stop.group)
            if stop.scope is not None:
                positions[stop.scope].append(f"final {local} = _next{nonce}_{stop.group}++; ")
                switches[stop.path].append(f"int _next{nonce}_{stop.group} = 0;\n")
            wrap(positions, *stop.outer, nonce, f"g{stop.group}{frame}:D", begin=f"g{stop.group}{frame}:B")
            if stop.pair:
                for index, (_, _, start, end) in enumerate(stop.pair.decision.leaves):
                    if (stop.group, index) not in selected:
                        wrap(positions, start, end, nonce, f"g{stop.group}{frame}:{index}")
        # The original expression runs once. The extra branch retains Dart's
        # promotion for the continuing path. X proves the value actually changed.
        # Opposite switches share one evaluation and one raw trace marker.
        if (stop.group, stop.index) not in wrapped:
            wrapped.add((stop.group, stop.index))
            positions[stop.start].append("(")
            key = f"g{stop.group}{frame}:{stop.index}" if stop.pair else f"s{number}{frame}:"
            wrap(positions, stop.start, stop.end, nonce, key)
            positions[stop.end].insert(1, ")")
        # Test helpers may re-export several instrumented libraries together.
        switches[stop.path].append(f"bool active{nonce}_{number} = false;\n")
        switch = f"(active{nonce}_{number} && _observe{nonce}('s{number}{frame}:X'))"
        op = " || " if stop.force == "T" else " && !"
        positions[stop.end].insert(1, op + switch)
    return {path: rewrite(sources[path], positions, nonce) + "".join(switches[path])
            for path, positions in edits.items()}


def compare_trace(before: str, after: str, force: str) -> str | None:
    """Match invocations up to the first changed decision, never across a missing evaluation."""
    if not re.fullmatch(r"(?:B[TF]?D[TF])*", before) or not re.fullmatch(r"(?:B(?:[TF]X?)?D[TF])*", after):
        return None
    original = re.findall(r"B([TF]?)D([TF])", before)
    changed = re.findall(r"B([TF]?)(X?)D([TF])", after)
    active = False
    for (operand, result), (value, fired, outcome) in zip(original, changed):
        if operand != value or bool(fired) != bool(value and value != force):
            return None
        if result != outcome:
            return "flipped" if fired else None
        active |= bool(fired)
    if len(original) != len(changed):
        return None
    return "masked" if active else "inactive"


def evaluate(control: Run, first: Run | None, repeat: Run | None, force: str):
    if not first or first != repeat or control.failures or first.traces.keys() != control.traces.keys():
        return "inconclusive", None
    effects = {k: compare_trace(control.traces[k], v, force) for k, v in first.traces.items()}
    flipped = {k for k, effect in effects.items() if effect == "flipped"}
    if None in effects.values() or not first.failures.keys() <= flipped:
        return "inconclusive", None
    if first.failures:
        ordinary = [k for k in first.failures if "[fault injection]" not in k[1]]
        return ("detected", min(ordinary)) if ordinary else ("defensive", min(first.failures))
    if flipped:
        return "survived", min(flipped)
    return ("masked" if "masked" in effects.values() else "inactive"), None


def vectors(trace, pair, *, active):
    """Validate the raw operand, effective path and decision at every invocation."""
    paths = pair.decision.paths
    if not re.fullmatch(r"(?:B(?:\d+[TF]X?)*D[TF])*", trace):
        return None
    results = []
    for body, outcome in re.findall(r"B([^BD]*)D([TF])", trace):
        values = ["-"] * len(pair.source)
        last = -1
        for position, value, changed in re.findall(r"(\d+)([TF])(X?)", body):
            index = int(position)
            if not last < index < len(values):
                return None
            last = index
            if bool(changed) != (active and index == pair.index and value != pair.force):
                return None
            values[index] = pair.force if changed else value
        vector = "".join(values)
        if paths.get(vector) != outcome:
            return None
        results.append((vector, "X" in body))
    return results


def eligible(key, paths, pair):
    if pair.fault_test:
        observed = key[1] == pair.fault_test or any(
            entries.get(pair.source) == entries.get(pair.target) == key[1]
            for entries in pair.decision.faults.values()
        )
        return (observed and "[fault injection]" in key[1]
                and (pair.target, False) in paths and (pair.source, False) in paths)
    return "[fault injection]" not in key[1] and (pair.source, False) in paths


def selected_names(control, pair):
    names = set()
    for key, trace in control.traces.items():
        paths = vectors(trace, pair, active=False)
        if paths is None:
            raise ValueError(f"Invalid control path in {key[0]}")
        if eligible(key, paths, pair):
            names.add(key[1])
    return names


def all_masked(before, after, pair):
    if len(before) != len(after):
        return False
    for (original, _), (mutated, fired) in zip(before, after):
        if not fired:
            if original != mutated:
                return False
            continue
        if (original[pair.index] != pair.source[pair.index]
                or original[:pair.index] != mutated[:pair.index]
                or pair.decision.paths[original] != pair.decision.paths[mutated]):
            return False
    return True


def evaluate_pair(control, first, repeat, pair, *, scoped=False):
    if not first or first != repeat or control.failures or first.traces.keys() != control.traces.keys():
        return "inconclusive", None
    flipped = set()
    witnesses = set()
    masked = set()
    for key, trace in control.traces.items():
        before = vectors(trace, pair, active=False)
        if before is None:
            return "inconclusive", None
        if scoped and not eligible(key, before, pair):
            if first.traces[key] != trace or key in first.failures:
                return "inconclusive", None
            continue
        after = vectors(first.traces[key], pair, active=True)
        if after is None:
            return "inconclusive", None
        for (original, _), (mutated, fired) in zip(before, after):
            if original == mutated and not fired:
                continue
            if fired and original == pair.source and mutated == pair.target:
                flipped.add(key)
                if eligible(key, before, pair):
                    witnesses.add(key)
            elif (fired and original == pair.source and eligible(key, before, pair)
                  and all_masked(before, after, pair)):
                masked.add(key)
            elif fired and pair.index == len(original) - 1 and not pair.fault_test and "-" in original:
                # Another test may skip an earlier operand (e.g. run vs
                # validateRun). Account for its failure only if the same
                # final operand alone changed. Never credit it as strict.
                if (original[:-1] == mutated[:-1] and original[-1] == pair.source[-1]
                        and pair.decision.paths[original] != pair.decision.paths[mutated]):
                    flipped.add(key)
            break
        # Each selected test reached the source in both controls. A missing
        # or divergent prefix invalidates this suite, even with another witness.
        if scoped and key not in flipped and key not in masked:
            return "inconclusive", None
    # Every failure needs a proven flip. At least one assertion must
    # independently establish the exact selected pair.
    if not first.failures.keys() <= flipped:
        return "inconclusive", None
    if first.failures:
        confirmed = witnesses & first.failures.keys()
        if not confirmed or (pair.fault_test and confirmed != first.failures.keys()):
            return "inconclusive", None
        return ("defensive" if pair.fault_test else "detected"), min(confirmed)
    if witnesses:
        return "survived", min(witnesses)
    return ("masked", min(masked)) if masked else ("inconclusive", None)


def suites(dest: Path, files: list[str]):
    """Split one machine stream by suite, preserving test identity and global completion checks."""
    for offset in range(0, len(files), 30):
        batch = files[offset:offset+30]
        try:
            result = subprocess.run([
                shutil.which("flutter") or "flutter", "test", "--no-pub", "--machine", "--concurrency=3",
                "--exclude-tags", "live || slow || perf", "--timeout", "45s", *batch,
            ], cwd=dest, stdout=subprocess.PIPE, stderr=subprocess.PIPE, encoding="utf-8", errors="replace", timeout=480)
        except subprocess.TimeoutExpired as error:
            raise ValueError("Short-circuit mutation run timed out") from error
        paths, owners, failed = {}, {}, set()
        events = defaultdict(list)
        done = None
        for line in result.stdout.splitlines():
            if not line.startswith("{"):
                continue
            event = json.loads(line)
            kind = event["type"]
            if done is not None:
                raise ValueError("Unexpected events after the Flutter run")
            if kind == "suite":
                suite = event["suite"]
                path = Path(suite["path"]).relative_to(dest).as_posix()
                if path not in batch or path in paths.values() or suite["id"] in paths:
                    raise ValueError("Ambiguous Flutter suite")
                paths[suite["id"]] = path
            elif kind == "testStart":
                test = event["test"]
                path = paths[test["suiteID"]]
                owners[test["id"]] = path
            elif kind in {"print", "error", "testDone"}:
                path = owners[event["testID"]]
                if kind == "error":
                    failed.add(path)
            elif kind == "done":
                done = event["success"]
                continue
            else:
                continue
            events[path].append(line)
        if done is not (not failed) or result.returncode != int(bool(failed)) or set(events) != set(batch):
            raise ValueError("Incomplete Flutter mutation batch. No reliable evidence.")
        for path, lines in events.items():
            lines.append(json.dumps({"type": "done", "success": path not in failed}))
            yield path, "\n".join(lines), int(path in failed)


def observe(dest, file, stream, code, nonce, number, stop):
    frame = r"@(?P<frame>\d+)" if stop.scope is not None else ""
    value = r"\d+[TF]" if stop.pair else "[TF]"
    pattern = re.compile(rf"{nonce}:(?:g{stop.group}|s{number}){frame}:(?P<mark>B|D[TF]|X|{value})")
    return read_run(stream, code, dest, {file}, nonce, number, pattern=pattern)


def make_suite(dest, file, offsets, stop, number, nonce, *, names=None):
    # Insert at AST offsets without moving any assertion to a different line.
    code = (dest / file).read_text(encoding="utf-8").encode("utf-16-le")
    alias = f"m{nonce}"
    directive = f" import 'package:plug_agente/{stop.path[4:]}' as {alias}; "
    activate = f" {alias}.active{nonce}_{number} = true; "
    if names is not None:
        directive += (f"import 'package:test_api/hooks.dart' as h{nonce}; "
                      f"import 'package:test_api/scaffolding.dart' as t{nonce}; ")
        literals = ", ".join(json.dumps(name).replace("$", r"\$") for name in sorted(names))
        activate = (f" t{nonce}.setUp(() {{ {alias}.active{nonce}_{number} = "
                    f"const <String>{{{literals}}}.contains(h{nonce}.TestHandle.current.name); }}); ")
    for position, fragment in zip(reversed(offsets), (activate, directive)):
        code = code[:position*2] + fragment.encode("utf-16-le") + code[position*2:]
    target = Path(file).with_name(f"m{number}_{Path(file).name}").as_posix()
    with (dest / target).open("x", encoding="utf-8") as out:
        out.write(code.decode("utf-16-le"))
    return target


def controls(dest, tests, stops, nonce):
    result = {}
    for file, stream, code in suites(dest, sorted(tests)):
        if code:
            raise ValueError(f"Instrumented control failed in {file}. No detection inferred.")
        for i, stop in enumerate(stops):
            run = observe(dest, file, stream, code, nonce, i, stop)
            if run is None:
                raise ValueError(f"Unreliable control in {file}")
            if stop.pair:
                if selected_names(run, stop.pair):
                    result[i, file] = run
            elif any(("T" if stop.force == "F" else "F") in re.findall(r"B([TF])D", v)
                     for v in run.traces.values()):
                result[i, file] = run
    return result


def trials(dest, cases, stops, nonce):
    result = {}
    for suite, stream, code in suites(dest, sorted(cases)):
        i, file = cases[suite]
        stream = stream.replace(Path(suite).name, Path(file).name)
        result[i, file] = observe(dest, file, stream, code, nonce, i, stops[i])
    return result


def run_stops(root, targets, tests, sources, decisions, *, pairs=False, bidirectional=False):
    label = "Bidirectional" if bidirectional else "MC/DC pair" if pairs else "Short-circuit"
    stops = select_stops(sources, targets, decisions, pairs=pairs, bidirectional=bidirectional)
    if not stops or not tests:
        print(f"No eligible {label} mutations.")
        return
    if not all(local_flutter(path) for path in tests):
        raise ValueError("Short-circuit mutations require local tests")
    nonce = secrets.token_hex(12)
    with tempfile.TemporaryDirectory() as tmp:
        dest = Path(tmp)
        copy_package(root, dest)
        for path, code in instrument(sources, stops, nonce).items():
            if (dest / path).read_text(encoding="utf-8") != sources[path]:
                raise ValueError(f"{path} changed during review")
            (dest / path).write_text(code, encoding="utf-8")
        total = len({(s.group, s.index) for s in stops})
        if bidirectional:
            possible = sum(len(d.leaves) for d in decisions.values()) * 2
            print(f"Direction plan: {len(stops)} selected, {possible - len(stops)} withheld of {possible}.")
        print(f"{label} review: {total} conditions. Checking two controls...", flush=True)
        original = controls(dest, tests, stops, nonce)
        repeat = controls(dest, tests, stops, nonce)
        inputs = {file: (dest / file).read_text(encoding="utf-8") for _, file in original}
        parsed = parse_dart(inputs, probes=True)
        cases = {}
        for (i, file), run in original.items():
            entry = parsed[file].get("testEntry")
            if entry and repeat.get((i, file)) == run:
                names = selected_names(run, stops[i].pair) if bidirectional else None
                suite = make_suite(dest, file, entry, stops[i], i, nonce, names=names)
                cases[suite] = i, file
        print(f"Repeating {len(cases)} isolated mutation suites...", flush=True)
        first = trials(dest, cases, stops, nonce)
        second = trials(dest, cases, stops, nonce)
        for path in inputs:
            if (root / path).read_bytes() != (dest / path).read_bytes():
                raise ValueError(f"{path} changed during the mutation run. Repeat the review.")
        for path in {s.path for s in stops}:
            if (root / path).read_text(encoding="utf-8") != sources[path]:
                raise ValueError(f"{path} changed during the mutation run. Repeat the review.")
        counts = Counter()
        confirmed = Counter()
        for i, stop in enumerate(stops):
            by_status = {}
            for key in sorted(original.keys() | repeat.keys()):
                if key[0] != i:
                    continue
                if key not in first:
                    by_status["inconclusive"] = ""
                    continue
                if stop.pair:
                    status, witness = evaluate_pair(original[key], first[key], second[key], stop.pair,
                                                    scoped=bidirectional)
                else:
                    status, witness = evaluate(original[key], first[key], second[key], stop.force)
                detail = f" | {witness[0]} | {witness[1]}" if witness else ""
                if witness and status in {"detected", "defensive"}:
                    detail += f" | assertion {first[key].failures[witness]}"
                if stop.pair and status == "defensive":
                    for case, location in sorted(first[key].failures.items()):
                        if case != witness:
                            print(f"    additional defensive witness {stop.path}:{stop.line}:{stop.column}"
                                  f" | {case[0]} | {case[1]} | assertion {location}")
                by_status.setdefault(status, detail)
            # A repeated assertion in one independent suite is a witness.
            # Claim survival only when every applicable suite was conclusive.
            status = next((s for s in ("detected", "defensive", "inconclusive", "survived", "masked")
                           if s in by_status), "inactive")
            counts[status] += 1
            change = f"stop={stop.force}"
            if stop.pair:
                kind = assess(stop.pair.decision, stop.index).status
                change = f"{kind} {stop.pair.source}->{stop.pair.target}"
                if bidirectional:
                    change = f"{stop.pair.source[stop.index]}->{stop.force} {change}"
                    if status in {"detected", "defensive"}:
                        confirmed[stop.group, stop.index] += 1
            print(f"  {stop.path}:{stop.line}:{stop.column} {change} {status}{by_status.get(status, '')}")
        print(f"{label} mutations: " + ", ".join(f"{counts[s]} {s}" for s in
              ("detected", "defensive", "survived", "masked", "inactive", "inconclusive")))
        if bidirectional:
            both = sum(n == 2 for n in confirmed.values())
            print(f"Conditions with detection: {both} both directions, {len(confirmed) - both} one direction, "
                  f"{possible // 2 - len(confirmed)} neither.")
