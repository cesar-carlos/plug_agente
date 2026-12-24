import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from tool.ci.check_implementation_index import inspect_index
from tool.ci.check_documentation_impact import Base, check_changes, tokens
from tool.ci.related_checks import Analysis


class ImpactTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name).resolve()
        self.git("init", "-q")
        self.source = "lib/application/services/limit.dart"
        self.write(self.source, "int limit() => 10;\n")
        self.table = "docs/implemente/index/sql.md"
        self.row = ("| limit — sql.limit | [Code](../../../" + self.source + ") "
                    "| [Check](../../../test/limit.dart) | [Guide](../../guide.md#limits) |\n")
        self.write(self.table, self.row)
        self.write("test/limit.dart", "void main() {}")
        self.write("docs/communication/openrpc.json", '{"methods":[{"name":"sql.limit"}]}')
        self.write("docs/implemente/internal.tsv", "source\ttask\n")
        self.guide = "docs/guide.md"
        self.write(self.guide, "## Limits\n10 requests.\n\n## Other\nNext.\n")
        self.snapshot()

    def git(self, *args):
        return subprocess.check_output(["git", *args], cwd=self.root, text=True).strip()

    def snapshot(self):
        self.git("add", ".")
        self.base = self.git("write-tree")

    def write(self, name, text):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")

    def errors(self):
        index = inspect_index(self.root)
        check_changes(self.root, Base(self.root, self.base), index)
        return "\n".join(index.errors)

    def test_limit_change_requires_its_guide_section_even_if_staged(self):
        self.write(self.source, "int limit() => 11;")
        self.git("add", self.source)
        self.write(self.guide, "## Limits\n10 requests.\n\n## Other\nUpdated.\n")
        self.assertIn(self.source, self.errors())
        self.write(self.guide, "## Limits\n11 requests.\n\n## Other\nUpdated.\n")
        self.assertEqual(self.errors(), "")

    def test_new_untracked_file_outside_conventions_needs_ownership(self):
        path = "lib/custom/new_rule.dart"
        self.write(path, "const value = 1;")
        self.assertIn(path, self.errors())
        self.write("docs/implemente/internal.tsv", f"source\ttask\n{path}\tlimit\n")
        self.write(self.guide, "## Limits\nIncludes a custom rule.\n")
        self.assertEqual(self.errors(), "")

    def test_review_is_scoped_to_its_task_and_must_change_since_base(self):
        note = "> Reviewed `limit` — The helper was renamed without changing the public limit.\n"
        self.write(self.table, self.row + "\n" + note)
        self.snapshot()
        self.write(self.source, "int count() => 10;")
        self.assertIn(self.source, self.errors())
        self.write(self.table, self.row + "\n" + note.replace("helper", "private function"))
        self.assertEqual(self.errors(), "")

    def test_unrelated_task_or_example_cannot_clear_an_alert(self):
        self.write(self.source, "int limit() => 12;")
        note = "> Reviewed `limit` — Internal cleanup without a contract change.\n"
        self.write(self.table, self.row + "\n```md\n" + note + "```\n")
        self.assertIn(self.source, self.errors())
        self.write(self.table, self.row + "\n" + note.replace("`limit`", "`unknown`"))
        self.assertIn(self.source, self.errors())

    def test_comments_and_formatting_do_not_mask_literal_or_operator_changes(self):
        self.write(self.source, "// limit\nint limit( ) => /* default */ 10 ;\n")
        self.assertEqual(self.errors(), "")
        for left, right in [
            ("a >= b", "a > b"), ("'a  b'", "'a b'"), ("'https://a'", "'https://b'"),
            ("true", "false"), ("1 + +2", "1 ++ 2"),
        ]:
            with self.subTest(left=left):
                self.assertNotEqual(tokens(self.source, left), tokens(self.source, right))

    def test_python_structure_ignores_reformatting_but_keeps_types_and_execution_order(self):
        self.assertEqual(tokens("run.py", "limit = 10\n"), tokens("run.py", "limit = (\n  10\n)\n"))
        for before, after in [("x = 1", "x = True"), ("x = 1", "x = '1'"),
                              ("a()\nb()", "b()\na()"), ("a > b", "a >= b")]:
            with self.subTest(before=before):
                self.assertNotEqual(tokens("run.py", before), tokens("run.py", after))

    def test_parser_exempts_only_cosmetic_edits_and_keeps_new_files_under_review(self):
        self.write(self.source, "int limit(int x) => x;")
        self.snapshot()
        self.write(self.source, "int limit(int x,) =>\n  x;")
        extra = "lib/custom/added.dart"
        self.write(extra, "// new file")
        parsed = {"base:" + self.source: {"tokens": [["x", 1, "result"]]},
                  self.source: {"tokens": [["x", 2, "result"]]},
                  "base:" + extra: {"tokens": []}, extra: {"tokens": []}}
        index = inspect_index(self.root)
        analysis = Analysis()
        with patch("tool.ci.related_checks.parse_dart", return_value=parsed):
            check_changes(self.root, Base(self.root, self.base), index, analysis)
        self.assertEqual(set(analysis.sources), {extra})
        self.assertIn(extra, "\n".join(index.errors))

    def test_repeated_blocks_follow_git_lines_including_closing_braces(self):
        before = "void f() {\n  if (ready) {\n    return;\n  }\n\n  done();\n}\n"
        after = before.replace("  done();", "  if (busy) {\n    return;\n  }\n  done();")
        self.write(self.source, before)
        self.snapshot()
        self.write(self.source, after)

        def parsed(text):
            return {"tokens": [[line.strip(), n, "body"] for n, line in enumerate(text.splitlines(), 1)
                               if line.strip()]}

        result = {"base:" + self.source: parsed(before), self.source: parsed(after)}
        analysis = Analysis()
        with patch("tool.ci.related_checks.parse_dart", return_value=result):
            analysis.compare(self.root, Base(self.root, self.base), {self.source})
        self.assertEqual(analysis.edits[self.source].lines, {6, 7, 8})

    def test_comma_becoming_mandatory_does_not_charge_a_preexisting_argument(self):
        self.write(self.source, "void f() => call(\n  first,\n);\n")
        self.snapshot()
        self.write(self.source, "void f() => call(\n  first,\n  second,\n);\n")
        first = ["first", 2, "body"]
        parsed = {"base:" + self.source: {"tokens": [first]},
                  self.source: {"tokens": [first, [",", 2, "body"], ["second", 3, "body"]]}}
        analysis = Analysis()
        with patch("tool.ci.related_checks.parse_dart", return_value=parsed):
            analysis.compare(self.root, Base(self.root, self.base), {self.source})
        self.assertEqual(analysis.edits[self.source].lines, {3})

    def test_renamed_helper_and_deleted_owner_are_checked_against_the_base(self):
        old = "lib/custom/legacy.dart"
        new = "lib/custom/other.dart"
        self.write(old, "int size() => 1;")
        self.write("docs/implemente/internal.tsv", f"source\ttask\n{old}\tlimit\n")
        self.snapshot()
        self.write("docs/implemente/internal.tsv", "source\ttask\n")
        self.assertIn(old, self.errors())
        (self.root / old).rename(self.root / new)
        self.assertIn(old, self.errors())
        self.assertIn(new, self.errors())
        self.write("docs/implemente/internal.tsv", f"source\ttask\n{new}\tlimit\n")
        self.write(self.guide, "## Limits\nThe new helper handles limits.")
        self.assertEqual(self.errors(), "")

    def test_deleting_a_legacy_source_without_an_owner_requires_a_specific_explanation(self):
        path = "lib/old_feature.dart"
        self.write(path, "bool old = true;")
        self.snapshot()
        (self.root / path).unlink()
        self.assertIn(path, self.errors())
        self.write(self.table, self.row + f"\n> Removed `{path}` — Unused draft, never shipped.\n")
        self.assertEqual(self.errors(), "")

    def test_unknown_base_does_not_skip_the_comparison(self):
        with self.assertRaises(ValueError):
            Base(self.root, "missing-base")

    def test_python_and_native_sources_outside_lib_are_checked_but_not_tests(self):
        self.write("tool/tests/test_limit.py", "assert True")
        self.write("lib/data/limit.g.dart", "generated")
        self.assertEqual(self.errors(), "")
        self.write("native/runtime.cpp", "int n = 10;")
        self.write("scripts/run.py", "n = 10")
        errors = self.errors()
        self.assertIn("native/runtime.cpp", errors)
        self.assertIn("scripts/run.py", errors)
        self.assertEqual(tokens("run.py", "n=10\n"), tokens("run.py", "n = 10 # note\n"))
