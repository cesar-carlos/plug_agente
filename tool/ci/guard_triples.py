"""Three-fault plans and repeated diagnostic checks for guard_pairs --triples."""

import re
from collections import Counter
from itertools import combinations
from typing import NamedTuple


# This last comparison guards a non-null cast on the following line.
# Keep the real expect active even in the non-stopping diagnostic.
TERMINAL = "245:7"

# A queued receipt must change both the persisted status and the write log.
# Only the fingerprinted save after refusal has this additional obligation.
REQUIRED = {(196, "201:11"): {"201:11", "202:11"}}
MISMATCH = re.compile(r"f(\d+);(?=s\1;)")


class Triples(NamedTuple):
    direct: list[tuple[int, ...]]
    excluded: list[tuple[int, ...]]
    crossed: list[tuple[int, ...]]
    extra_pairs: list[tuple[int, int]]


def instrument(lines, sites):
    """Wrap only the matcher argument of these fingerprinted synchronous expects."""
    for n in sites:
        line = lines[n-1]
        if f"{n}:{line.index('expect(') + 1}" == TERMINAL:
            continue
        start = line.index("expect(") + len("expect(")
        # The two compound actuals are a Dart record and a spread list.
        if line.startswith("(guardedCode, reason)", start):
            start += len("(guardedCode, reason)")
        elif line.startswith("[...replyIds,", start):
            start = line.index("], ", start) + 1
        split = line.index(", ", start) + 2
        end = next(k for k in range(n-1, len(lines)) if lines[k].endswith(");"))
        lines[n-1] = line[:split] + f"trial.diagnostic({n}, " + line[split:]
        lines[end] = lines[end][:-2] + "));"


def schedule(size, conflicts, cross):
    """Mirror either member of one collision. Never assign two values to one call."""
    direct, excluded, crossed = [], [], []
    mirrors = {(i, j): k for (i, k), (j, _) in cross.items() if i != j}
    for ids in combinations(range(size), 3):
        collisions = [pair for pair in combinations(ids, 2) if pair in conflicts]
        if not collisions:
            direct.append(ids)
            continue
        excluded.append(ids)
        if len(collisions) == 1:
            a, b = collisions[0]
            other, = set(ids) - {a, b}
            for i, j in ((a, b), (b, a)):
                crossed.append(tuple(sorted((other, i, mirrors[i, j]))))
    extra = {pair for ids in crossed for pair in combinations(ids, 2)
             if pair[1] >= size and pair not in cross}
    return Triples(direct, excluded, crossed, sorted(extra))


def assess(ids, later, backups, controls, passive, first, repeat, survey, second, *, required=frozenset()):
    """The first real failure must match a full, non-stopping diagnostic replay."""
    unknown = "unverified", ()
    reference, error = passive
    scan, stopped = survey
    if (not controls or not reference or error or first != repeat or not scan
            or survey != second or len(set(ids)) != 3):
        return unknown
    sites = set(later) | backups | required
    assertions = {loc.split(":")[0]: loc for loc in sites}
    if len(assertions) != len(sites):
        return unknown
    observed = reference.split(";")
    if observed.pop() or not all("s" + line in observed for line in assertions):
        return unknown
    events = [e for e in observed if not re.fullmatch(r"s\d+", e)]
    if (sorted(events) != sorted(f"{tag}{i}" for i in ids for tag in "ow")
            or any(events.index(f"o{i}") > events.index(f"w{i}") for i in ids)):
        return unknown
    # fN is emitted only by a mismatching diagnostic matcher immediately
    # before its completion sN. Preserve every occurrence, including loops.
    failures = [(m.start(), m[1]) for m in MISMATCH.finditer(scan)]
    expected = reference
    terminal_line = TERMINAL.split(":")[0]
    terminal_mark = f"s{terminal_line};"
    if any(line == terminal_line for _, line in failures):
        return unknown
    if stopped is not None:
        if stopped != TERMINAL or stopped not in later or not reference.endswith(terminal_mark):
            return unknown
        expected = reference[:-len(terminal_mark)]
        failures.append((len(scan), terminal_line))
    if MISMATCH.sub("", scan) != expected or any(line not in assertions for _, line in failures):
        return unknown
    if not required.issubset({assertions[line] for _, line in failures}):
        return unknown
    missed = tuple(sorted({loc.split(":")[0] for loc in later} - {line for _, line in failures}))
    if not failures:
        return ("escaped", missed) if first == passive else unknown
    offset, line = failures[0]
    prefix, site = scan[:offset], assertions[line]
    if first != (prefix, site) or not all(f"w{i};" in prefix for i in ids):
        return unknown
    if site in later:
        return "rejected", missed
    if site in backups and all(f"s{loc.split(':')[0]};" in prefix for loc in later):
        return "rescued", missed
    return unknown


def report(triples, probes, backups, verified_pairs, drift, stable, first, repeat):
    totals = Counter()
    for ids in triples.excluded:
        print(f"  triple {ids} conflicting substitutions")
    for kind, cases in (("direct", triples.direct), ("crossed", triples.crossed)):
        for ids in cases:
            later = tuple(probes[i].secondary for i in ids)
            controls = drift.get(ids, True) and all(pair in verified_pairs for pair in combinations(ids, 2))
            required = {loc for i in ids for loc in REQUIRED.get((probes[i].line, probes[i].secondary), ())}
            key, diagnostic = ("weak", ids), ("survey", ids)
            result, missed = assess(ids, later, backups, controls, stable("passive", ids),
                                    first[key], repeat[key], first[diagnostic], repeat[diagnostic], required=required)
            totals[kind, result] += 1
            if missed:
                totals[kind, "passed_checks"] += 1
            if result in ("rejected", "rescued"):
                trace, stopped = first[diagnostic]
                if len(set(MISMATCH.findall(trace))) + int(stopped is not None) == 1:
                    totals[kind, "single_check"] += 1
            print(f"  triple {kind} {ids} {result} | {first[key]} | survey {first[diagnostic]}"
                  f" | passed {missed}")
    return totals


def verified(plans, totals):
    excluded = sum(len(p.excluded) for p in plans)
    print(f"Conflicting triples: {excluded}. Additional pair controls: {sum(len(p.extra_pairs) for p in plans)}.")
    ok = True
    for kind in ("direct", "crossed"):
        size = sum(len(getattr(p, kind)) for p in plans)
        counts = {label: n for (group, label), n in totals.items() if group == kind}
        print(f"Triples {kind}: {size}. {counts}")
        if (not size or totals[kind, "rejected"] + totals[kind, "rescued"] != size
                or any(label not in ("rejected", "rescued", "passed_checks", "single_check") for label in counts)):
            ok = False
    return ok
