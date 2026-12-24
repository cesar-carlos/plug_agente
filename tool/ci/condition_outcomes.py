"""Opt-in observations for unmeasured predicates in a disposable Flutter package."""

from __future__ import annotations

import json
import re
import secrets
import shutil
import subprocess
import tempfile
from collections import Counter, defaultdict
from pathlib import Path

from tool.ci.related_checks import flutter_results, parse_dart

Site = tuple[str, int, int]


def wrap(insertions, start: int, end: int, nonce: str, key: str, *, begin: str = "") -> None:
    # The literal results preserve flow promotion on both paths.
    helper = f"_observe{nonce}"
    prefix = f"({helper}('{begin}') || true) && " if begin else ""
    insertions[start].append(f"(({prefix}(")
    insertions[end].insert(0, f")) ? ({helper}('{key}T') || true) : ({helper}('{key}F') && false))")


def rewrite(code: str, insertions, nonce: str) -> str:
    # Offsets reported by Dart count UTF-16 code units.
    data = code.encode("utf-16-le")
    for pos in sorted(insertions, reverse=True):
        value = "".join(insertions[pos]).encode("utf-16-le")
        data = data[:pos * 2] + value + data[pos * 2:]
    return data.decode("utf-16-le") + (
        f"\nbool _observe{nonce}(String id) {{ print('{nonce}:$id'); return true; }}\n"
    )


def instrument(sources: dict[str, str], targets: dict[str, set[int]], nonce: str) -> tuple[
    dict[str, str], dict[int, Site]
]:
    """Insert observers at AST boundaries only. Dart offsets count UTF-16 units."""
    parsed = parse_dart(sources, probes=True)
    sites = {}
    copies = {}
    helper = f"_observe{nonce}"
    for path, code in sorted(sources.items()):
        if parsed[path].get("invalid") or helper in code:
            raise ValueError(f"Cannot instrument {path}")
        insertions = defaultdict(list)
        unmatched = targets[path].copy()
        for line, column, start, end, operator in parsed[path]["spans"]:
            if targets[path].isdisjoint((line, operator)):
                continue
            unmatched.difference_update((line, operator))
            key = len(sites)
            sites[key] = (path, line, column)
            wrap(insertions, start, end, nonce, f"{key}:")
        if unmatched:
            print(f"  {path}: no supported predicate at {','.join(map(str, sorted(unmatched)))} (unknown)")
        if insertions:
            copies[path] = rewrite(code, insertions, nonce)
    return copies, sites


def successful_markers(output: str, nonce: str, keys: set[int]) -> list[tuple[int, str, int, list[str]]] | None:
    marker = re.compile(rf"{re.escape(nonce)}:(\d+)(?:@(\d+))?:(B|(?:\d+|D)?[TF])")
    results = []
    pending = defaultdict(lambda: defaultdict(list))
    names = {}
    completed = set()
    done = False
    for raw in output.splitlines():
        if not raw.startswith("{"):
            continue
        event = json.loads(raw)
        kind = event.get("type")
        if kind == "testStart":
            names[event["test"]["id"]] = event["test"]["name"]
        if done or kind == "error":
            return None
        if kind == "done":
            done = event.get("success") is True
            if not done:
                return None
        test = event.get("testID")
        if not isinstance(test, int) or test in completed:
            continue
        if kind == "print" and event.get("messageType") == "print":
            match = marker.fullmatch(event["message"])
            if match and int(match[1]) in keys:
                pending[test][int(match[1]), match[2]].append(match[3])
        elif kind == "testDone":
            completed.add(test)
            if event.get("result") == "success" and not event.get("hidden") and not event.get("skipped"):
                for (key, _), events in pending[test].items():
                    results.append((test, names.get(test, str(test)), key, events))
    return results if done else None


def observations(output: str, nonce: str, keys: set[int]) -> dict[int, set[str]] | None:
    markers = successful_markers(output, nonce, keys)
    if markers is None:
        return None
    results = {key: set() for key in keys}
    for _, _, key, events in markers:
        results[key].update(set(events) & {"T", "F"})
    return results


def copy_package(root: Path, dest: Path) -> None:
    # Copy only package inputs. No .env, Git metadata, build tree or installed data.
    def ignored(folder, names):
        return {name for name in names if name.startswith(".env") or name in {".git", "build"}
                or (Path(folder) / name).is_symlink()}

    for folder in ("lib", "test", "assets", "docs/communication",
                   "packages/windows_action_runtime/lib", "third_party/flutter_secure_storage_windows/lib"):
        shutil.copytree(root / folder, dest / folder, ignore=ignored)
    for name in ("pubspec.yaml", "pubspec.lock", "l10n.yaml", "dart_test.yaml",
                 ".dart_tool/package_config.json", ".dart_tool/package_graph.json",
                 "packages/windows_action_runtime/pubspec.yaml", "third_party/flutter_secure_storage_windows/pubspec.yaml"):
        (dest / name).parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(root / name, dest / name)
    config = json.loads((dest / ".dart_tool/package_config.json").read_text(encoding="utf-8"))
    if not any(p["name"] == "plug_agente" and p["rootUri"] == "../" for p in config["packages"]):
        raise ValueError("The copied package must resolve plug_agente locally")


def probe_run(root: Path, tests: set[str], sources: dict[str, str], copies: dict[str, str]) -> str:
    with tempfile.TemporaryDirectory() as tmp:
        dest = Path(tmp)
        copy_package(root, dest)
        for path, code in copies.items():
            if (dest / path).read_text(encoding="utf-8") != sources[path]:
                raise ValueError(f"{path} changed during coverage. Run again.")
            (dest / path).write_text(code, encoding="utf-8")
        result = subprocess.run([
            shutil.which("flutter") or "flutter", "test", "--no-pub", "--exclude-tags", "live || slow || perf",
            "--machine", "--concurrency=1", *sorted(tests),
        ], cwd=dest, stdout=subprocess.PIPE, encoding="utf-8", errors="replace")
    passed = flutter_results(result.stdout)
    if result.returncode or not passed:
        raise ValueError("Incomplete probe run. No outcomes reported.")
    return result.stdout


def run_outcomes(root: Path, targets: dict[str, set[int]], tests: set[str],
                 sources: dict[str, str], *, details: bool) -> bool:
    nonce = secrets.token_hex(16)
    copies, sites = instrument({p: sources[p] for p in targets}, targets, nonce)
    if not sites:
        print("No supported unmeasured predicates selected. Outcomes unknown.")
        return True
    print(f"Checking {len(sites)} predicates in an isolated copy...", flush=True)
    hits = observations(probe_run(root, tests, sources, copies), nonce, set(sites))
    if hits is None:
        raise ValueError("Invalid probe stream. No outcomes reported.")
    labels = {key: {0: "unknown", 2: "both"}.get(len(values), "true only" if "T" in values else "false only")
              for key, values in hits.items()}
    counts = Counter(labels.values())
    print("Observed predicates: " + ", ".join(f"{counts[k]} {k}" for k in ("both", "true only", "false only", "unknown")))
    for key, (path, line, column) in sites.items():
        if details or labels[key] != "both":
            print(f"  {path}:{line}:{column} {labels[key]}")
    return True
