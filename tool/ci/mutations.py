"""Advisory mutation checks for comparisons in changed Dart decisions."""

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
from tool.ci.related_checks import local_flutter, parse_dart

OPERATORS = {">": ">=", ">=": ">", "<": "<=", "<=": "<", "==": "!=", "!=": "=="}
Test = tuple[str, str]


@dataclass(frozen=True)
class Site:
    path: str
    line: int
    column: int
    start: int
    end: int
    offset: int
    original: str

    @property
    def replacement(self) -> str:
        return OPERATORS[self.original]


def select_sites(sources: dict[str, str], targets: dict[str, set[int]]) -> list[Site]:
    parsed = parse_dart({p: sources[p] for p in targets if targets[p]}, probes=True)
    sites = []
    for path, result in sorted(parsed.items()):
        if result.get("invalid"):
            raise ValueError(f"Cannot select mutations in {path}")
        for group in result["decisions"]:
            if not targets[path].isdisjoint(range(group["line"], group["last"] + 1)):
                sites.extend(Site(path, *row) for row in group["mutations"])
    return sorted(sites, key=lambda s: (s.path, s.offset))


def variants(sources: dict[str, str], sites: list[Site], nonce: str, active: int | None) -> dict[str, str]:
    """Keep identical observers on controls and mutants. Edit one operator at its AST offset."""
    edits = defaultdict(lambda: defaultdict(list))
    for i, site in enumerate(sites):
        wrap(edits[site.path], site.start, site.end, nonce, f"{i}:")
    copies = {}
    for path, insertions in edits.items():
        code = sources[path]
        if active is not None and sites[active].path == path:
            site = sites[active]
            start = 2 * site.offset
            data = code.encode("utf-16-le")
            end = start + 2 * len(site.original)
            if data[start:end].decode("utf-16-le") != site.original:
                raise ValueError("Stale mutation offset")
            # Preserve the original offsets until the observers are inserted.
            replacement = site.replacement.ljust(len(site.original))
            data = data[:start] + replacement[:len(site.original)].encode("utf-16-le") + data[end:]
            insertions[end // 2].insert(0, replacement[len(site.original):])
            code = data.decode("utf-16-le")
        copies[path] = rewrite(code, insertions, nonce)
    return copies


@dataclass
class Run:
    traces: dict[Test, str]
    failures: dict[Test, str]


def read_run(output: str, code: int, root: Path, files: set[str], nonce: str, site: int,
             *, pattern: re.Pattern | None = None) -> Run | None:
    """Match assertions by full suite path, test name and assertion location."""
    suites, tests, traces, failures = {}, {}, {}, {}
    completed = set()
    hits = defaultdict(list)
    frames = defaultdict(dict)
    marker = pattern or re.compile(rf"{re.escape(nonce)}:{site}:([TF])")
    done = None
    try:
        for line in output.splitlines():
            if not line.startswith("{"):
                continue
            event = json.loads(line)
            kind = event["type"]
            if done is not None:
                return None
            if kind == "suite":
                suite = event["suite"]
                path = Path(suite["path"]).relative_to(root).as_posix()
                if path not in files:
                    return None
                suites[suite["id"]] = path
            elif kind == "testStart":
                test = event["test"]
                if test["id"] in tests:
                    return None
                tests[test["id"]] = (suites[test["suiteID"]], test["name"])
            elif kind == "done":
                done = event["success"]
            elif kind in {"print", "error", "testDone"}:
                tid = event["testID"]
                if tid in completed:
                    return None
                key = tests[tid]
                if kind == "print":
                    match = marker.fullmatch(event["message"])
                    if event.get("messageType") == "print" and match:
                        if key in failures:
                            return None
                        groups = match.groupdict()
                        value = groups.get("mark", match[1])
                        frame = groups.get("frame")
                        if frame is None:
                            hits[tid].append(value)
                        elif value == "B" and frame not in frames[tid]:
                            frames[tid][frame] = "B"
                        elif frame in frames[tid] and value != "B":
                            frames[tid][frame] += value
                        else:
                            return None
                elif kind == "error":
                    stack = event["stackTrace"].replace("\\", "/")
                    location = re.search(rf"(?m)^{re.escape(key[0])}\s+(\d+:\d+)\b", stack)
                    if (event.get("isFailure") is not True or key in failures or not location
                            or not re.search(r"(?m)^package:(?:matcher|checks)\b", stack)):
                        return None
                    failures[key] = location[1]
                else:
                    completed.add(tid)
                    if tid in frames:
                        # Preserve invocation order even when an await completes out of order.
                        for trace in frames[tid].values():
                            if not re.fullmatch(r"B(?:[TF]X?|(?:\d+[TF]X?)*)D[TF]", trace):
                                return None
                            hits[tid].append(trace)
                    if event["result"] != ("failure" if key in failures else "success"):
                        return None
                    if event["hidden"] or event["skipped"]:
                        if key in failures or hits[tid]:
                            return None
                        continue
                    if key in traces:
                        return None
                    traces[key] = "".join(hits[tid])
    except (KeyError, TypeError, ValueError):
        return None
    if (done is not (not failures) or code != int(bool(failures)) or completed != tests.keys()
            or {path for path, _ in traces} != files):
        return None
    return Run(traces, failures)


def classify(control: Run, first: Run | None, repeat: Run | None) -> tuple[str, Test | None]:
    if (control.failures or first is None or first != repeat or first.traces.keys() != control.traces.keys()):
        return "inconclusive", None
    # A different hit count alone does not prove that a comparison changed.
    flipped = {key for key, values in first.traces.items()
               if any(a != b for a, b in zip(values, control.traces[key]))}
    if first.failures:
        if not first.failures.keys() <= flipped:
            return "inconclusive", None
        ordinary = [key for key in first.failures if "[fault injection]" not in key[1]]
        return ("detected", min(ordinary)) if ordinary else ("defensive", min(first.failures))
    if flipped:
        return "survived", min(flipped)
    if first.traces != control.traces:
        return "inconclusive", None
    return ("unchanged" if any(control.traces.values()) else "unreached"), None


def execute(dest: Path, sources: dict[str, str], sites: list[Site], active: int | None,
            files: set[str]) -> dict[int, Run | None]:
    nonce = secrets.token_hex(16)
    for path, code in variants(sources, sites, nonce, active).items():
        (dest / path).write_text(code, encoding="utf-8")
    selected = range(len(sites)) if active is None else [active]
    try:
        result = subprocess.run([
            shutil.which("flutter") or "flutter", "test", "--no-pub", "--machine", "--concurrency=1",
            "--exclude-tags", "live || slow || perf", "--timeout", "45s", *sorted(files),
        ], cwd=dest, stdout=subprocess.PIPE, stderr=subprocess.PIPE, encoding="utf-8", errors="replace", timeout=480)
    except subprocess.TimeoutExpired as error:
        raise ValueError("Mutation run timed out. No detection inferred.") from error
    return {i: read_run(result.stdout, result.returncode, dest, files, nonce, i) for i in selected}


def run_mutations(root: Path, targets: dict[str, set[int]], tests: set[str], sources: dict[str, str]) -> None:
    sites = select_sites(sources, targets)
    if not sites or not tests:
        print("No eligible changed comparisons or local tests. Mutation evidence unavailable.")
        return
    if not all(local_flutter(path) for path in tests):
        raise ValueError("Mutations require local tests")
    counts = Counter()
    print(f"Mutation review: {len(sites)} comparisons. Checking two isolated controls...", flush=True)
    with tempfile.TemporaryDirectory() as tmp:
        dest = Path(tmp)
        copy_package(root, dest)
        for path in {s.path for s in sites}:
            if (dest / path).read_text(encoding="utf-8") != sources[path]:
                raise ValueError(f"{path} changed during analysis. Run again.")
        controls = execute(dest, sources, sites, None, tests)
        repeat = execute(dest, sources, sites, None, tests)
        for i, site in enumerate(sites):
            control = controls[i]
            witness = None
            if not control or control.failures or control != repeat[i]:
                status = "inconclusive"
            elif not any(control.traces.values()):
                status = "unreached"
            else:
                files = {path for (path, _), trace in control.traces.items() if trace}
                subset = Run({k: v for k, v in control.traces.items() if k[0] in files}, {})
                first = execute(dest, sources, sites, i, files)[i]
                second = execute(dest, sources, sites, i, files)[i]
                status, witness = classify(subset, first, second)
            counts[status] += 1
            detail = f" | {witness[0]} | {witness[1]}" if witness else ""
            if witness and status in {"detected", "defensive"}:
                detail += f" | assertion {first.failures[witness]}"
            print(f"  {site.path}:{site.line}:{site.column} {site.original} -> {site.replacement} {status}{detail}",
                  flush=True)
    print("Mutations: " + ", ".join(f"{counts[k]} {k}" for k in
          ("detected", "defensive", "survived", "unchanged", "unreached", "inconclusive")))
