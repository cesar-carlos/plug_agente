"""Conservative, advisory MC/DC review of changed Dart logical expressions."""

from __future__ import annotations

import secrets
from collections import Counter, defaultdict
from dataclasses import dataclass, field
from pathlib import Path

from tool.ci.condition_outcomes import probe_run, rewrite, successful_markers, wrap
from tool.ci.related_checks import parse_dart

MAX_LEAVES = 12


def paths_for(tree) -> dict[str, str]:
    """Enumerate short-circuit paths without running any application expression."""
    if isinstance(tree, int):
        return {"T": "T", "F": "F"}
    op = tree[0]
    left = paths_for(tree[1])
    if op == "!":
        return {v: "F" if value == "T" else "T" for v, value in left.items()}
    right = paths_for(tree[2])
    skipped = "-" * len(next(iter(right)))
    paths = {}
    for prefix, value in left.items():
        if value == {"&&": "F", "||": "T"}[op]:
            paths[prefix + skipped] = value
        else:
            paths.update({prefix + suffix: result for suffix, result in right.items()})
    return paths


@dataclass
class Decision:
    path: str
    line: int
    leaves: list[list[int]]
    paths: dict[str, str]
    examples: dict[str, str] = field(default_factory=dict)
    ambiguous: bool = False
    coupled: bool = False
    faults: dict[int, dict[str, str]] = field(default_factory=dict)
    tests: dict[int, dict[str, str]] = field(default_factory=dict)

    def observe(self, test_id: int, name: str, vectors: set[str]) -> None:
        # A simulated collaborator failure cannot establish ordinary reachability.
        injected = "[fault injection]" in name
        group = (self.faults if injected else self.tests).setdefault(test_id, {})
        for vector in vectors:
            group.setdefault(vector, name)
            if not injected:
                self.examples.setdefault(vector, name)


def instrument_decisions(sources: dict[str, str], targets: dict[str, set[int]], nonce: str):
    parsed = parse_dart(sources, probes=True)
    copies = {}
    decisions = {}
    for path, code in sorted(sources.items()):
        if parsed[path].get("invalid") or f"_observe{nonce}" in code:
            raise ValueError(f"Cannot instrument {path}")
        insertions = defaultdict(list)
        counter = f"_next{nonce}"
        scoped = False
        for item in parsed[path]["decisions"]:
            if targets[path].isdisjoint(range(item["line"], item["last"] + 1)):
                continue
            leaves = item["leaves"]
            if len(leaves) > MAX_LEAVES:
                print(f"  {path}:{item['line']} more than {MAX_LEAVES} operands. Review manually.")
                continue
            key = len(decisions)
            decisions[key] = Decision(path, item["line"], leaves, paths_for(item["tree"]), coupled=item["coupled"])
            prefix = str(key)
            # A block-local id survives suspension without wrapping the source
            # in a closure, changing its control flow or sharing a pending stack.
            if "scope" in item:
                scoped = True
                local = f"_frame{nonce}_{key}"
                insertions[item["scope"]].append(f"final {local} = {counter}++; ")
                prefix += f"@${local}"
            wrap(insertions, item["start"], item["end"], nonce, f"{prefix}:D", begin=f"{prefix}:B")
            for i, (_, _, start, end) in enumerate(leaves):
                wrap(insertions, start, end, nonce, f"{prefix}:{i}")
        if insertions:
            copies[path] = rewrite(code, insertions, nonce)
            if scoped:
                copies[path] += f"int {counter} = 0;\n"
    return copies, decisions


def traces(events: list[str], paths: dict[str, str]) -> set[str] | None:
    """Reject an ambiguous test/decision stream instead of stitching invocations together."""
    seen = set()
    active = None
    size = len(next(iter(paths)))
    last = -1
    for event in events:
        if event == "B" and active is None:
            active = ["-"] * size
            last = -1
        elif active is None or event == "B":
            return None
        elif event.startswith("D"):
            vector = "".join(active)
            if paths.get(vector) != event[1:]:
                return None
            seen.add(vector)
            active = None
        else:
            if not event[:-1].isdigit():
                return None
            index = int(event[:-1])
            if not last < index < size:
                return None
            active[index] = event[-1]
            last = index
    return seen if active is None else None


def classify(paths: dict[str, str], seen: set[str], index: int) -> tuple[str, tuple[str, str] | None]:
    """Prefer fully observed unique cause. A dash is never evidence for a boolean value."""
    if not seen:
        return "unknown", None
    best = None
    for a in paths:
        if a[index] != "F":
            continue
        for b in paths:
            if b[index] != "T" or paths[a] == paths[b]:
                continue
            if any(i != index and x != y and "-" not in (x, y) for i, (x, y) in enumerate(zip(a, b))):
                continue
            missing = int(a not in seen) + int(b not in seen)
            rank = (missing, a.count("-") + b.count("-"), a, b)
            if best is None or rank < best:
                best = rank
    if best is None:
        return "unknown", None
    missing, skipped, a, b = best
    return ("candidate" if missing else "short-circuit" if skipped else "strict"), (a, b)


@dataclass(frozen=True)
class Assessment:
    status: str
    pair: tuple[str, str] | None
    strict_possible: bool
    shared_test: str | None = None

    @property
    def skipped_sides(self) -> int:
        return sum("-" in v for v in self.pair or ())


def assess(decision: Decision, index: int) -> Assessment:
    # Upper bound under the current evaluation order, regardless of test inputs.
    # A fully observed pair can only differ at the target position.
    paths = decision.paths
    possible = any(
        paths.get(v[:index] + "T" + v[index + 1:]) == ("F" if value == "T" else "T")
        for v, value in paths.items() if "-" not in v and v[index] == "F"
    )
    if decision.coupled:
        return Assessment("unknown", None, possible)
    status, pair = classify(paths, set(decision.examples), index)
    if pair and status in {"strict", "short-circuit"}:
        shared = next((group[pair[0]] for group in decision.tests.values()
                       if pair[0] in group and pair[1] in group), None)
        return Assessment(status, pair, possible, shared)
    if decision.ambiguous:
        return Assessment("unknown", None, possible)
    for group in decision.faults.values():
        kind, control = classify(paths, set(group), index)
        if control and kind in {"strict", "short-circuit"}:
            return Assessment("defensive", control, possible, group[control[0]])
    return Assessment(status, pair, possible)


def report(decisions: dict[int, Decision], *, details: bool) -> None:
    counts = Counter()
    partial = Counter()
    possible = 0
    rows = []
    for decision in decisions.values():
        for i, (line, column, _, _) in enumerate(decision.leaves):
            result = assess(decision, i)
            status, pair = result.status, result.pair
            possible += result.strict_possible
            counts[status] += 1
            if status == "short-circuit":
                partial[result.skipped_sides] += 1
            stronger = status == "short-circuit" and result.strict_possible
            if not details and status not in {"candidate", "unknown", "defensive"} and not stronger:
                continue
            label = f"  {decision.path}:{line}:{column} [{decision.line} #{i + 1}] {status}"
            if status == "short-circuit":
                label += f" ({result.skipped_sides} incomplete, strict pair {'possible' if stronger else 'precluded by order'})"
            if result.shared_test:
                label += f" | {result.shared_test}"
            if status == "unknown":
                label += " (literal/repeated expression)" if decision.coupled else " (insufficient reliable traces)"
            if pair:
                for vector in pair:
                    name = decision.examples.get(vector)
                    if details or name is None or result.shared_test:
                        label += f" | {vector}=>{decision.paths[vector]}"
                        if not result.shared_test:
                            label += f" {name if name is not None else 'unobserved'}"
            rows.append(label)
    print(f"MC/DC review: {len(decisions)} decisions, {sum(counts.values())} operands. "
          f"{counts['strict']} strict, {counts['short-circuit']} short-circuit, "
          f"{counts['defensive']} defensive only, {counts['candidate']} candidates, {counts['unknown']} unknown.")
    print(f"Strict pairs structurally possible for at most {possible} operands. "
          f"Short-circuit pairs: {partial[1]} incomplete on one side, {partial[2]} on both.")
    print("T/F in source order, - skipped. Unobserved paths are hypotheses. Verify reachability.")
    for row in rows:
        print(row)


def run_mcdc(root: Path, targets: dict[str, set[int]], tests: set[str],
             sources: dict[str, str], *, details: bool) -> dict[int, Decision]:
    nonce = secrets.token_hex(16)
    copies, decisions = instrument_decisions({p: sources[p] for p in targets if targets[p]}, targets, nonce)
    if not decisions or not tests:
        print("No selected compound decisions or Flutter tests. Independence unknown.")
        return {}
    print(f"Tracing {len(decisions)} decisions in an isolated copy...", flush=True)
    markers = successful_markers(probe_run(root, tests, sources, copies), nonce, set(decisions))
    if markers is None:
        raise ValueError("Invalid probe stream. No independence evidence.")
    rejected = 0
    for test_id, name, key, events in markers:
        decision = decisions[key]
        vectors = traces(events, decision.paths)
        if vectors is None:
            decision.ambiguous = True
            rejected += 1
            continue
        decision.observe(test_id, name, vectors)
    if rejected:
        print(f"Discarded {rejected} ambiguous test/decision streams.")
    report(decisions, details=details)
    return decisions
