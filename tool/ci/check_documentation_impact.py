"""Require task ownership and documentation review for source changes since a Git base."""

from __future__ import annotations

import argparse
import ast
import posixpath
import re
import subprocess
import sys
from collections import defaultdict
from pathlib import Path

from tool.ci.check_implementation_index import (
    DOCS, INTERNAL, LINK, ROOT, TASK, Index, inspect_index, is_implementation,
    markdown_sections, prose,
)
from tool.ci.related_checks import Analysis
from tool.ci.condition_outcomes import run_outcomes
from tool.ci.mcdc import run_mcdc
from tool.ci.mutations import run_mutations
from tool.ci.guard_assertions import verify as verify_guard_assertions
from tool.ci.short_circuit_mutations import run_stops


class Base:
    """Read a base tree without changing the working tree or Git configuration."""

    def __init__(self, root: Path, revision: str, trust: bool = False):
        self.root = root
        self.command = ["git"]
        if trust:
            self.command.extend(["-c", f"safe.directory={root.as_posix()}"])
        self.tree = self.git("rev-parse", "--verify", "--end-of-options", revision + "^{tree}").strip()
        self.paths = self.names("ls-tree", "-r", "--name-only", "-z", self.tree)
        self.cache: dict[str, str] = {}

    def git(self, *args: str) -> str:
        result = subprocess.run(
            [*self.command, *args], cwd=self.root, capture_output=True, encoding="utf-8",
        )
        if result.returncode:
            raise ValueError(result.stderr.strip() or f"git {args[0]} failed")
        return result.stdout

    def names(self, *args: str) -> set[str]:
        return set(self.git(*args).split("\0")) - {""}

    def changes(self) -> set[str]:
        tracked = self.names("diff", "--name-only", "--no-renames", "--no-ext-diff", "-z", self.tree, "--")
        return tracked | self.names("ls-files", "--others", "--exclude-standard", "-z")

    def hunks(self, path: str) -> list[tuple[range, range]]:
        if path not in self.paths:
            return []
        diff = self.git("diff", "--no-ext-diff", "--no-textconv", "--no-color", "--no-renames",
                        "--unified=0", "--inter-hunk-context=0", self.tree, "--", ":(literal)" + path)

        def span(start, count):
            return range(int(start), int(start) + int(count or 1))

        header = r"^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@"
        return [(span(a, b), span(c, d)) for a, b, c, d in re.findall(header, diff, re.MULTILINE)]

    def read(self, path: str) -> str:
        if path not in self.paths:
            return ""
        if path not in self.cache:
            self.cache[path] = self.git("cat-file", "blob", f"{self.tree}:{path}")
        return self.cache[path]


def previous_owners(base: Base) -> dict[str, set[str]]:
    owners = defaultdict(set)
    for line in base.read(INTERNAL.as_posix()).splitlines()[1:]:
        path, _, key = line.partition("\t")
        owners[path].add(key)
    for table in base.paths:
        if not table.startswith(f"{DOCS.as_posix()}/index/") or not table.endswith(".md"):
            continue
        for _, row in prose(base.read(table).splitlines()):
            cells = row.strip().strip("|").split("|")
            if len(cells) == 4 and (task := TASK.fullmatch(cells[0].strip())):
                for target in LINK.findall(cells[1]):
                    path = posixpath.join(posixpath.dirname(table), target.partition("#")[0])
                    owners[posixpath.normpath(path)].add(task[1])
    return owners


# Only skip edits when token equality is clear. Keep operators and literal
# contents intact, including URLs and whitespace inside quoted values.
DART_TOKEN = re.compile(
    r"""(?P<space>\s+)|(?P<comment>//[^\n]*|/\*[\s\S]*?\*/)"""
    r"""|(?P<string>r?'(?:\\.|[^'\\\n])*'|r?"(?:\\.|[^"\\\n])*")"""
    r"""|(?P<invalid>['"]|/\*)|[\w$]+|[!%&*+\-./:<=>?^|~]+|.""",
)


def tokens(path: str, text: str) -> object:
    if path.endswith(".dart"):
        if any(marker in text for marker in ("'''", '"""', "// @dart")) or re.search(r"\$\{[^}]*['\"]", text):
            return text
        result = []
        for match in DART_TOKEN.finditer(text):
            if match.lastgroup == "invalid" or match[0].count("/*") > 1:
                return text
            if match.lastgroup not in {"space", "comment"}:
                result.append(match[0])
        return result
    if path.endswith(".py"):
        try:
            return ast.dump(ast.parse(text))
        except (SyntaxError, ValueError):
            return text
    return text


REVIEW = re.compile(r"> (Reviewed|Removed) `([^`]+)` — (.+)")


def notes(text: str) -> set[tuple[str, str, str]]:
    return {(m[1], m[2], " ".join(m[3].split())) for _, line in prose(text.splitlines())
            if (m := REVIEW.fullmatch(line))}


def changed_evidence(root: Path, base: Base, changed: set[str], index: Index) -> tuple[set[str], set[str]]:
    evidence, removals = set(), set()
    for topic in sorted((root / DOCS / "index").glob("*.md")):
        table = topic.relative_to(root).as_posix()
        if table not in changed:
            continue
        current = notes(topic.read_text(encoding="utf-8"))
        for kind, key, reason in sorted(current - notes(base.read(table))):
            if kind == "Removed" and reason and key in base.paths and key in changed and not (root / key).exists():
                removals.add(key)
            elif kind != "Reviewed" or index.tables.get(key) != table or not reason:
                index.errors.append(f"{table}: invalid review for {key}")
            else:
                evidence.add(key)
    guides = defaultdict(list)
    for key, row in index.tasks.items():
        for link in LINK.findall(row.split("|")[4]):
            target, _, anchor = link.partition("#")
            path = posixpath.normpath(posixpath.join(posixpath.dirname(index.tables[key]), target))
            if path not in changed or not path.endswith(".md") or not (root / path).is_file():
                continue
            guides[path].append((key, anchor))
    for path, references in guides.items():
        old = base.read(path)
        new = (root / path).read_text(encoding="utf-8")
        before = markdown_sections(old)
        after = markdown_sections(new)
        for key, anchor in references:
            previous = before.get(anchor, "") if anchor else old
            current = after.get(anchor, "") if anchor else new
            if current.strip() and previous.split() != current.split():
                evidence.add(key)
    return evidence, removals


def check_changes(root: Path, base: Base, index: Index, analysis: Analysis | None = None) -> int:
    changed = base.changes()
    if analysis:
        analysis.compare(root, base, changed)
    previous = previous_owners(base)
    evidence, removals = changed_evidence(root, base, changed, index)
    for path in sorted(previous.keys() - index.owners.keys()):
        if path not in changed and is_implementation(path) and (root / path).is_file():
            index.errors.append(f"{path}: existing task mapping removed")
    count = 0
    for path in sorted(changed):
        if not is_implementation(path):
            continue
        target = root / path
        if target.is_symlink():
            index.errors.append(f"{path}: review linked sources manually")
            continue
        removed = not target.is_file()
        keys = previous.get(path) if removed else index.owners.get(path)
        if not removed and path in base.paths and (keys or not previous.get(path)):
            if analysis and path in analysis.edits:
                if not analysis.edits[path].roles:
                    continue
            elif tokens(path, base.read(path)) == tokens(path, target.read_text(encoding="utf-8")):
                continue
        count += 1
        if analysis:
            analysis.sources[path] = keys or set()
        if removed and path in removals:
            continue
        if removed and not keys:
            index.errors.append(f"{path}: deleted without a previous owner, add a Removed note")
        elif not keys:
            index.errors.append(f"{path}: add a Start in link or internal.tsv mapping")
        elif not keys.intersection(evidence):
            index.errors.append(f"{path}: update a linked guide or explain unchanged behavior "
                                f"for one of {', '.join(sorted(keys))}")
    return count


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base", default="HEAD", help="Git revision before the changes")
    parser.add_argument("--semantic", action="store_true", help="Use the Dart parser and plan related tests")
    parser.add_argument("--task", help="Show one task and scope test selection. All documentation is checked.")
    parser.add_argument("--run-related", action="store_true", help="Run selected local checks with Flutter coverage")
    parser.add_argument("--coverage-details", action="store_true", help="List missed and unmeasured lines per source")
    parser.add_argument("--condition-outcomes", action="store_true",
                        help="Observe unmeasured predicates in a second, isolated Flutter run")
    parser.add_argument("--mcdc", action="store_true",
                        help="Trace changed compound decisions in an isolated Flutter run")
    parser.add_argument("--mutations", action="store_true",
                        help="Test changed numeric comparisons in disposable Flutter copies")
    parser.add_argument("--short-circuit-mutations", action="store_true",
                        help="Test earlier stops on partial MC/DC pairs outside numeric mutations")
    parser.add_argument("--mcdc-mutations", action="store_true",
                        help="Test strict and defensive MC/DC pairs outside numeric mutations")
    parser.add_argument("--bidirectional-mutations", action="store_true",
                        help="Test both operand directions on observed pairs, including numeric predicates")
    parser.add_argument("--trust-checkout", action="store_true",
                        help="Trust only this checkout for Git reads during this check")
    args = parser.parse_args()
    if args.coverage_details and not args.run_related:
        parser.error("--coverage-details requires --run-related")
    if args.condition_outcomes and not args.run_related:
        parser.error("--condition-outcomes requires --run-related")
    if args.mcdc and not args.run_related:
        parser.error("--mcdc requires --run-related")
    if args.mutations and not args.run_related:
        parser.error("--mutations requires --run-related")
    if args.short_circuit_mutations and not args.run_related:
        parser.error("--short-circuit-mutations requires --run-related")
    if args.mcdc_mutations and not args.run_related:
        parser.error("--mcdc-mutations requires --run-related")
    if args.bidirectional_mutations and not args.run_related:
        parser.error("--bidirectional-mutations requires --run-related")
    try:
        index = inspect_index(ROOT)
        if not index.errors:
            analysis = Analysis() if args.semantic or args.task or args.run_related else None
            count = check_changes(ROOT, Base(ROOT, args.base, args.trust_checkout), index, analysis)
            if analysis:
                plan = analysis.plan(ROOT, index, args.task)
                plan.describe(bool(args.task))
                if args.run_related and not index.errors and not plan.run(ROOT, details=args.coverage_details):
                    return 1
                if args.condition_outcomes and not index.errors and not run_outcomes(
                    ROOT, plan.unmeasured_predicates, plan.flutter, analysis.snapshots, details=args.coverage_details,
                ):
                    return 1
                if (args.mcdc or args.short_circuit_mutations or args.mcdc_mutations
                        or args.bidirectional_mutations) and not index.errors:
                    decisions = run_mcdc(ROOT, plan.lines, plan.flutter, analysis.snapshots, details=args.coverage_details)
                    if args.bidirectional_mutations:
                        run_stops(ROOT, plan.lines, plan.flutter, analysis.snapshots, decisions, bidirectional=True,
                                  guard_check=verify_guard_assertions)
                    if args.mcdc_mutations:
                        run_stops(ROOT, plan.lines, plan.flutter, analysis.snapshots, decisions, pairs=True)
                    if args.short_circuit_mutations:
                        run_stops(ROOT, plan.lines, plan.flutter, analysis.snapshots, decisions)
                if args.mutations and not index.errors:
                    run_mutations(ROOT, plan.lines, plan.flutter, analysis.snapshots)
    except (ValueError, OSError) as error:
        parser.error(str(error))
    if index.errors:
        for error in index.errors:
            print(error, file=sys.stderr)
        return 1
    print(f"Documentation impact OK: {count} source changes vs {args.base}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
