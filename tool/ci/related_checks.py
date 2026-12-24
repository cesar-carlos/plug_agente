"""Classify Dart edits and select local checks without executing Markdown commands."""

from __future__ import annotations

import difflib
import itertools
import json
import posixpath
import re
import shutil
import subprocess
import sys
import tempfile
from collections import Counter, defaultdict
from dataclasses import dataclass, field
from pathlib import Path

from tool.ci.check_implementation_index import LINK, ROOT, Index, is_implementation


@dataclass
class Edit:
    roles: set[str] = field(default_factory=set)
    lines: set[int] = field(default_factory=set)
    kinds: dict[int, str] = field(default_factory=dict)


def changed_ranges(old: list, new: list):
    # Anchor identical edges before matching repeated statements. Otherwise
    # the longest match can move unchanged tokens onto a different line.
    start = 0
    limit = min(len(old), len(new))
    while start < limit and old[start] == new[start]:
        start += 1
    end_old, end_new = len(old), len(new)
    while min(end_old, end_new) > start and old[end_old - 1] == new[end_new - 1]:
        end_old -= 1
        end_new -= 1
    diff = difflib.SequenceMatcher(None, old[start:end_old], new[start:end_new], autojunk=False)
    for tag, i, j, k, end in diff.get_opcodes():
        if tag != "equal":
            yield slice(start + i, start + j), slice(start + k, start + end)


def line_kind(tokens: list) -> str:
    if all(t[0] in {"(", ")", "{", "}", "[", "]", ",", ";"} for t in tokens):
        return "delimiters"
    markers = {t[3] for t in tokens if len(t) > 3}
    roles = {t[2] for t in tokens}
    for marker in ("condition", "comparison"):
        if marker in markers:
            return marker
    if "argument" in markers and "throw" not in {t[0] for t in tokens}:
        return "argument"
    for role in ("failure", "branch", "result", "directive", "signature"):
        if role in roles:
            return role
    return "other"


def dart_edit(before: dict, after: dict, hunks: list[tuple[range, range]] | None = None) -> Edit:
    if before.get("invalid") or after.get("invalid"):
        return Edit({"parse-error"})
    old, new = before["tokens"], after["tokens"]
    edit = Edit()
    if [t[0] for t in old] == [t[0] for t in new]:
        return edit

    # Git owns physical line attribution. Comparing tokens across hunk boundaries
    # can reassign an added argument's comma to an unchanged line.
    def grouped(rows):
        return {n: list(group) for n, group in itertools.groupby(rows, key=lambda t: t[1])}

    def tokens(groups, numbers):
        return [token for n in numbers for token in groups.get(n, ())]

    left, right = grouped(old), grouped(new)
    if not hunks:
        hunks = [(range(1, max(left, default=0) + 1), range(1, max(right, default=0) + 1))]
    for deleted, added in hunks:
        previous = tokens(left, deleted)
        current = tokens(right, added)
        for a, b in changed_ranges([t[0] for t in previous], [t[0] for t in current]):
            edit.roles.update(t[2] for t in previous[a])
            edit.roles.update(t[2] for t in current[b])
            edit.lines.update(t[1] for t in current[b])
    if not edit.roles:
        # A multiline token can start before the edited line. Never suppress
        # the documentation review when the full token streams differ.
        edit.roles.add("syntax")
    edit.kinds = {n: line_kind(right[n]) for n in edit.lines}
    return edit


def parse_dart(sources: dict[str, str], *, probes: bool = False) -> dict:
    if not sources:
        return {}
    result = subprocess.run(
        [shutil.which("dart") or "dart", "tool/ci/dart_impact.dart", *(["--probes"] if probes else [])], cwd=ROOT,
        input=json.dumps(sources), encoding="utf-8", stdout=subprocess.PIPE,
    )
    if result.returncode:
        raise ValueError("Dart analysis failed. Check flutter pub get and the parser diagnostics.")
    return json.loads(result.stdout)


def local_flutter(path: str) -> bool:
    return (bool(re.fullmatch(r"test/(?:[\w-]+/)*[\w-]+_test\.dart", path))
            and not set(path.split("/")) & {"integration", "performance", "e2e", "live"}
            and not re.search(r"_(?:live|e2e|perf|benchmark)(?:_|\.|$)", path))


def imported_source(test: str, uri: str) -> str:
    if uri.startswith("package:plug_agente/"):
        return "lib/" + uri.removeprefix("package:plug_agente/")
    return posixpath.normpath(posixpath.join(posixpath.dirname(test), uri))


@dataclass
class Analysis:
    edits: dict[str, Edit] = field(default_factory=dict)
    imports: dict[str, set[str]] = field(default_factory=lambda: defaultdict(set))
    sources: dict[str, set[str]] = field(default_factory=dict)
    snapshots: dict[str, str] = field(default_factory=dict)

    def compare(self, root: Path, base, changed: set[str]) -> None:
        sources = {}
        tests = set()
        for path in sorted(changed):
            target = root / path
            if not path.endswith(".dart") or target.is_symlink():
                continue
            if is_implementation(path):
                sources["base:" + path] = base.read(path)
                sources[path] = target.read_text(encoding="utf-8") if target.is_file() else ""
            elif local_flutter(path) and target.is_file():
                tests.add(path)
                sources[path] = target.read_text(encoding="utf-8")
        parsed = parse_dart(sources)
        for path in sources:
            if path in tests:
                for uri in parsed[path].get("imports", []):
                    self.imports[imported_source(path, uri)].add(path)
            elif not path.startswith("base:"):
                self.edits[path] = dart_edit(parsed["base:" + path], parsed[path], base.hunks(path))
                self.snapshots[path] = sources[path]

    def plan(self, root: Path, index: Index, task: str | None) -> Plan:
        if task and task not in index.tasks:
            raise ValueError(f"Unknown task: {task}")
        plan = Plan()
        for path, keys in self.sources.items():
            if task and task not in keys:
                continue
            if task:
                keys = {task}
            plan.tasks.update(keys)
            edit = self.edits.get(path)
            if edit and path.startswith("lib/"):
                plan.lines[path] = edit.lines
                plan.kinds[path] = edit.kinds
            candidates = set(self.imports.get(path, ()))
            if path.startswith("lib/") and path.endswith(".dart"):
                mirror = "test/" + path[4:-5] + "_test.dart"
                if (root / mirror).is_file():
                    candidates.add(mirror)
            for key in keys & index.tasks.keys():
                folder = posixpath.dirname(index.tables[key])
                for link in LINK.findall(index.tasks[key].split("|")[3]):
                    candidates.add(posixpath.normpath(posixpath.join(folder, link.partition("#")[0])))
            if not candidates:
                plan.manual.add(path)
            for check in candidates:
                plan.add(root, check)
            if task or (edit and "parse-error" in edit.roles):
                roles = sorted(edit.roles) if edit and edit.roles else ["source"]
                plan.details.append(f"  {path} [{', '.join(roles)}]")
        return plan


@dataclass
class Plan:
    tasks: set[str] = field(default_factory=set)
    details: list[str] = field(default_factory=list)
    flutter: set[str] = field(default_factory=set)
    python: set[str] = field(default_factory=set)
    manual: set[str] = field(default_factory=set)
    lines: dict[str, set[int]] = field(default_factory=dict)
    kinds: dict[str, dict[int, str]] = field(default_factory=dict)
    unmeasured_predicates: dict[str, set[int]] = field(default_factory=dict)

    def describe(self, focused: bool) -> None:
        print(f"Tasks: {', '.join(sorted(self.tasks)) or 'none'} | related files: {len(self.flutter)} Flutter, "
              f"{len(self.python)} Python, {len(self.manual)} manual")
        for line in self.details:
            print(line)
        if focused:
            for path in sorted(self.flutter | self.python):
                print(f"  check: {path}")
        for path in sorted(self.manual):
            print(f"  manual: {path}")
        sys.stdout.flush()

    def add(self, root: Path, path: str) -> None:
        target = root / path
        if not target.is_file() or target.resolve() != target:
            self.manual.add(path)
        elif local_flutter(path):
            self.flutter.add(path)
        elif re.fullmatch(r"tool/tests/test_\w+\.py", path):
            self.python.add(path)
        else:
            self.manual.add(path)

    def run(self, root: Path, *, details: bool = False) -> bool:
        if not self.flutter and not self.python:
            print("No related local tests selected")
            return True
        ok = True
        if self.python:
            result = subprocess.run([sys.executable, "-m", "unittest", *sorted(self.python)], cwd=root)
            ok = result.returncode == 0
        if self.flutter:
            with tempfile.TemporaryDirectory() as tmp:
                report = Path(tmp) / "lcov.info"
                result = subprocess.run([
                    shutil.which("flutter") or "flutter", "test", "--no-pub",
                    "--exclude-tags", "live || slow || perf", "--coverage", "--branch-coverage",
                    "--coverage-path", str(report),
                    "--machine", "--concurrency=1", *sorted(self.flutter),
                ], cwd=root, stdout=subprocess.PIPE, encoding="utf-8", errors="replace")
                completed = flutter_results(result.stdout)
                if result.returncode or not completed:
                    return False
                if not report.is_file():
                    raise ValueError("Flutter produced no coverage report")
                self.unmeasured_predicates = coverage_summary(
                    self.lines, report.read_text(encoding="utf-8"), root, self.kinds, details=details,
                )
        return ok


def flutter_results(output: str) -> bool:
    passed = skipped = 0
    done = False
    for line in output.splitlines():
        if not line.startswith("{"):
            continue
        event = json.loads(line)
        kind = event.get("type")
        if kind == "testDone" and not event.get("hidden"):
            if event.get("skipped"):
                skipped += 1
            elif event.get("result") == "success":
                passed += 1
        elif kind == "error":
            print(event["error"], file=sys.stderr)
        elif kind == "done":
            done = event.get("success") is True
    print(f"Flutter: {passed} passed, {skipped} skipped")
    if not done or not passed:
        print("No successful completed Flutter run", file=sys.stderr)
        return False
    return True


BranchKey = tuple[str, int, str, str]


def coverage_records(lines: dict[str, set[int]], report: str, root: Path) -> tuple[
    dict[str, dict[int, bool]], dict[BranchKey, str]
]:
    measured = defaultdict(dict)
    branches = defaultdict(set)
    path = ""
    for entry in report.splitlines():
        if entry.startswith("SF:"):
            path = posixpath.normpath(entry[3:].replace("\\", "/")).removeprefix(root.as_posix() + "/")
        elif entry == "end_of_record":
            path = ""
        elif path in lines and entry.startswith("BRDA:"):
            number, block, branch, count = entry[5:].split(",")
            if int(number) in lines[path]:
                key = (path, int(number), block, branch)
                branches[key].add("unknown" if count == "-" else "positive" if int(count) > 0 else "zero")
        elif path in lines and entry.startswith("DA:"):
            number, hits, *_ = entry[3:].split(",")
            group = measured[path]
            if int(number) in lines[path]:
                group[int(number)] = int(hits) > 0 or group.get(int(number), False)
    # Flutter can combine multiple outcomes under one id. Never derive
    # true/false coverage from its count or conflate distinct counter ids.
    merged = {key: next(s for s in ("positive", "unknown", "zero") if s in states)
              for key, states in branches.items()}
    return measured, merged


def branch_summary(branches: dict[BranchKey, str], lines: dict[str, set[int]],
                   kinds: dict[str, dict[int, str]], *, details: bool) -> None:
    if not any(lines.values()):
        return
    if not branches:
        print("No branch counters on changed lines. Outcomes unknown.")
    else:
        counts = Counter(branches.values())
        observed = len({(p, n) for p, n, _, _ in branches})
        print(f"Branch counters: {counts['positive']} positive, {counts['zero']} zero, "
              f"{counts['unknown']} unknown on {observed}/{sum(map(len, lines.values()))} changed lines. "
              "Counts do not prove both outcomes.")
    sites = defaultdict(set)
    for (path, number, _, _), state in branches.items():
        sites[state, path].add(number)
    for (state, path), numbers in sorted(sites.items()):
        if state == "zero" or (details and state == "unknown"):
            print(f"  {path}: {state} branch counters at {','.join(map(str, sorted(numbers)))}")
    if details:
        for path, changed in sorted(lines.items()):
            checks = [n for n in sorted(changed) if kinds.get(path, {}).get(n) in {"condition", "comparison"}]
            if checks:
                print(f"  {path}: review outcomes at {','.join(map(str, checks))}")


def coverage_summary(lines: dict[str, set[int]], report: str, root: Path,
                     kinds: dict[str, dict[int, str]] | None = None, *, details: bool = False) -> dict[str, set[int]]:
    measured, branches = coverage_records(lines, report, root)
    total = sum(map(len, lines.values()))
    observed = sum(map(len, measured.values()))
    hit = sum(sum(group.values()) for group in measured.values())
    print(f"Changed Dart lines: {hit} hit, {observed - hit} missed, {total - observed} unmeasured")
    unknown = Counter()
    predicates = {}
    for path, changed in sorted(lines.items()):
        group = measured.get(path, {})
        missed = sorted(n for n, covered in group.items() if not covered)
        if missed:
            numbers = missed if details else missed[:5]
            print(f"  {path}: {len(missed)} missed ({'lines' if details else 'first'}: {', '.join(map(str, numbers))})")
        if changed and path not in measured:
            print(f"  {path}: no line data in report")
        missing = defaultdict(list)
        for number in sorted(changed - group.keys()):
            kind = (kinds or {}).get(path, {}).get(number, "other") if path in measured else "no-file-data"
            unknown[kind] += 1
            missing[kind].append(number)
            if kind in {"condition", "comparison"}:
                predicates.setdefault(path, set()).add(number)
        if details and missing:
            labels = [f"{key} {','.join(map(str, values))}" for key, values in sorted(missing.items())]
            print(f"  {path} unmeasured: {' | '.join(labels)}")
    if unknown:
        print("Unmeasured: " + ", ".join(f"{k}={n}" for k, n in sorted(unknown.items())))
    branch_summary(branches, lines, kinds or {}, details=details)
    return predicates
