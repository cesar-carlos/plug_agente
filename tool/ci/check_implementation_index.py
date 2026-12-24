"""Check implementation ownership and locate a Dart file's task without Flutter."""

from __future__ import annotations

import argparse
import json
import re
import sys
from collections import defaultdict
from collections.abc import Iterator
from dataclasses import dataclass, field
from pathlib import Path


ROOT = Path(__file__).resolve().parents[2]
DOCS = Path("docs/implemente")
INTERNAL = DOCS / "internal.tsv"
RPC = Path("docs/communication/openrpc.json")
DIRECTORY_NAMES = {"services", "external_services", "use_cases", "rpc"}
TASK = re.compile(r"([a-z0-9]+(?:-[a-z0-9]+)*) — (.+)")
LINK = re.compile(r"\[[^]]+\]\(([^)]+)\)")
HEADING = re.compile(r"^(#{1,6})\s+(.+)$")
CODE_SUFFIXES = {
    ".dart", ".arb", ".py", ".js", ".mjs", ".cjs", ".ts", ".cts", ".tsx",
    ".c", ".cpp", ".cc", ".h", ".hpp", ".rs", ".go", ".cs", ".java", ".kt",
    ".swift", ".iss", ".ps1", ".bat", ".cmd", ".sh", ".sql", ".cmake",
}
GENERATED = {
    "lib/l10n/app_localizations.dart", "lib/l10n/app_localizations_en.dart",
    "lib/l10n/app_localizations_pt.dart", "windows/flutter/generated_plugin_registrant.cc",
    "windows/flutter/generated_plugin_registrant.h", "windows/flutter/generated_plugins.cmake",
}


def prose(lines: list[str]) -> Iterator[tuple[int, str]]:
    fence = ""
    for i, line in enumerate(lines):
        if fence:
            if line.strip().startswith(fence) and not line.strip().strip(fence[0]):
                fence = ""
        elif match := re.match(r" {0,3}(`{3,}|~{3,})", line):
            fence = match[1]
        else:
            yield i, line


def markdown_sections(text: str) -> dict[str, str]:
    """Index heading fragments, including child headings and explicit anchor aliases."""
    lines = text.splitlines()
    headings = []
    aliases = []
    used = set()
    for i, line in prose(lines):
        if anchor := re.match(r"""<a (?:id|name)=["']([^"']+)["']""", line):
            aliases.append(anchor[1])
        if not (heading := HEADING.match(line)):
            continue
        label = re.sub(r"\[([^]]+)\]\([^)]+\)", r"\1", heading[2])
        slug = re.sub(r"[^\w -]", "", label.lower().strip()).replace(" ", "-")
        key = slug
        suffix = 0
        while key in used:
            suffix += 1
            key = f"{slug}-{suffix}"
        used.add(key)
        headings.append((i, len(heading[1]), [key, *aliases]))
        aliases.clear()

    sections = {}
    for i, (start, level, keys) in enumerate(headings):
        end = next((n for n, size, _ in headings[i + 1:] if size <= level), len(lines))
        body = "\n".join(lines[start:end]).strip()
        sections.update(dict.fromkeys(keys, body))
    return sections


def is_implementation(source: str) -> bool:
    path = Path(source)
    if not path.parts or path.anchor or ".." in path.parts or path.as_posix() != source:
        return False
    if set(path.parts) & {".git", "test", "tests", "third_party", "node_modules", ".dart_tool", "build"}:
        return False
    if path.parts[0] in {"docs", ".agents", ".codex", ".cursor"}:
        return False
    if source in GENERATED or path.name.endswith((".g.dart", ".freezed.dart", "_test.dart", ".test.js", ".test.ts")):
        return False
    if path.suffix == ".py" and path.name.startswith("test_"):
        return False
    return path.suffix.lower() in CODE_SUFFIXES or path.name == "CMakeLists.txt"


@dataclass
class Index:
    tasks: dict[str, str] = field(default_factory=dict)
    tables: dict[str, str] = field(default_factory=dict)
    owners: dict[str, set[str]] = field(default_factory=lambda: defaultdict(set))
    errors: list[str] = field(default_factory=list)


def read_tasks(root: Path, index: Index) -> None:
    anchors: dict[Path, set[str]] = {}
    for table in sorted((root / DOCS / "index").glob("*.md")):
        for offset, row in prose(table.read_text(encoding="utf-8").splitlines()):
            line = row.strip()
            if not line.startswith("|") or line.startswith(("| Key and symptom |", "| --- |")):
                continue
            where = f"{table.name}:{offset + 1}"
            cells = [s.strip() for s in line.strip("|").split("|")]
            task = TASK.fullmatch(cells[0])
            if not task or len(cells) != 4:
                index.errors.append(f"{where}: expected a key, source, check and guide")
                continue
            key = task[1]
            if key in index.tasks:
                index.errors.append(f"{where}: duplicate key {key}")
            index.tasks[key] = line
            index.tables[key] = table.relative_to(root).as_posix()
            for column, cell in enumerate(cells[1:]):
                links = LINK.findall(cell)
                if not links:
                    index.errors.append(f"{where}: missing link in column {column + 2}")
                for link in links:
                    path, _, anchor = link.partition("#")
                    target = (table.parent / path).resolve()
                    if not target.is_relative_to(root) or not target.exists():
                        index.errors.append(f"{where}: invalid local target {link}")
                        continue
                    if anchor and target.suffix in {".md", ".mdc"} and target.is_file():
                        if target not in anchors:
                            anchors[target] = set(markdown_sections(target.read_text(encoding="utf-8")))
                        if anchor not in anchors[target]:
                            index.errors.append(f"{where}: missing section {link}")
                    if column == 0 and target.is_file():
                        index.owners[target.relative_to(root).as_posix()].add(key)
    if not index.tasks:
        index.errors.append(f"{DOCS}/index: no task rows found")


def check_methods(root: Path, index: Index) -> None:
    catalog = json.loads((root / RPC).read_text(encoding="utf-8"))
    methods = catalog.get("methods") if isinstance(catalog, dict) else None
    if not isinstance(methods, list) or not methods:
        index.errors.append(f"{RPC}: expected a nonempty methods array")
        return
    for item in methods:
        name = item.get("name") if isinstance(item, dict) else None
        if not isinstance(name, str) or not name:
            index.errors.append(f"{RPC}: missing method name")
            continue
        exact = re.compile(rf"(?<![\w.]){re.escape(name)}(?![\w.])")
        keys = [key for key, row in index.tasks.items() if exact.search(row.split("|")[1])]
        if len(keys) != 1:
            index.errors.append(f"{RPC}: {name} needs one task label, found {keys}")


def read_internal(root: Path, index: Index, candidates: set[str]) -> None:
    lines = (root / INTERNAL).read_text(encoding="utf-8").splitlines()
    if not lines or lines[0] != "source\ttask":
        index.errors.append(f"{INTERNAL}: expected source and task headers separated by a tab")
        return
    for number, line in enumerate(lines[1:], 2):
        source, _, key = line.partition("\t")
        where = f"{INTERNAL}:{number}"
        if source not in candidates and not (is_implementation(source) and (root / source).is_file()):
            index.errors.append(f"{where}: stale or out-of-scope source {source}")
        elif source in index.owners:
            index.errors.append(f"{where}: {source} is already indexed")
        elif key not in index.tasks:
            index.errors.append(f"{where}: unknown task {key} for {source}")
        else:
            index.owners[source].add(key)


def inspect_index(root: Path) -> Index:
    root = root.resolve()
    index = Index()
    read_tasks(root, index)
    check_methods(root, index)
    internal = set()
    for path in sorted((root / "lib").rglob("*.dart")):
        if path.name.endswith((".g.dart", ".freezed.dart")):
            continue
        relative = path.relative_to(root)
        source = relative.as_posix()
        page = source.startswith("lib/presentation/pages/") and source.endswith("_page.dart")
        adapter = source.startswith("lib/infrastructure/actions/") and source.endswith("_action_adapter.dart")
        if page or adapter:
            if source not in index.owners:
                index.errors.append(f"{source}: add a direct link in the Start in column")
        elif DIRECTORY_NAMES.intersection(relative.parts) or source.endswith("_service.dart"):
            internal.add(source)

    read_internal(root, index, internal)
    for source in sorted(internal - index.owners.keys()):
        index.errors.append(f"{source}: add a Start in link or map the file to a task in {INTERNAL}")
    return index


def main(arguments: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--find", metavar="FILE", help="Look up a file name or relative path")
    args = parser.parse_args(arguments)
    try:
        index = inspect_index(ROOT)
    except (OSError, UnicodeError, json.JSONDecodeError) as error:
        parser.error(str(error))
    for error in index.errors:
        print(error, file=sys.stderr)
    if args.find is not None:
        query = args.find.replace("\\", "/")
        matches = [p for p in index.owners if p == query or p.endswith("/" + query)]
        if not matches:
            parser.error(f"No indexed file named {query}")
        for path in sorted(matches):
            print(path)
            if path.startswith("lib/") and path.endswith(".dart"):
                test = "test/" + path[4:-5] + "_test.dart"
                if (ROOT / test).is_file():
                    print(f"Matching test: {test}")
            for key in sorted(index.owners[path]):
                print(index.tasks[key])
    elif not index.errors:
        print(f"Implementation index OK: {len(index.tasks)} tasks, {len(index.owners)} source files")
    return int(bool(index.errors))


if __name__ == "__main__":
    sys.exit(main())
