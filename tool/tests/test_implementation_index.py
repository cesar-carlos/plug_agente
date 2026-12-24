import io
import json
import tempfile
import unittest
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path
from unittest.mock import patch

from tool.ci import check_implementation_index as checker
from tool.ci.check_implementation_index import inspect_index


class ImplementationIndexTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.source = "lib/application/services/session.dart"
        self.extra = "lib/infrastructure/external_services/transport/retry.dart"
        self.write(self.source)
        self.write(self.extra)
        self.write("test/session_test.dart")
        self.write("docs/guide.md")
        self.write("docs/communication/openrpc.json", json.dumps({
            "methods": [{"name": "agent.read"}],
        }))
        self.table = self.write("docs/implemente/index/session.md", (
            f"| session — agent.read | [Source](../../../{self.source}) "
            "| [Test](../../../test/session_test.dart) | [Guide](../../guide.md) |\n"
        ))
        self.aliases = self.write("docs/implemente/internal.tsv", f"source\ttask\n{self.extra}\tsession\n")

    def write(self, name, text=""):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")
        return path

    def errors(self):
        return "\n".join(inspect_index(self.root).errors)

    def test_direct_and_nested_implementations_share_one_task(self):
        index = inspect_index(self.root)
        self.assertEqual(index.errors, [])
        self.assertEqual(index.owners[self.source], {"session"})
        self.assertEqual(index.owners[self.extra], {"session"})

    def test_lookup_shows_the_exact_test_and_task_for_a_windows_path(self):
        self.write("test/infrastructure/external_services/transport/retry_test.dart")
        output = io.StringIO()
        with patch.object(checker, "ROOT", self.root), redirect_stdout(output):
            code = checker.main(["--find", r"transport\retry.dart"])
        self.assertEqual(code, 0)
        self.assertIn(self.extra, output.getvalue())
        self.assertIn("transport/retry_test.dart", output.getvalue())
        self.assertIn("| session —", output.getvalue())

    def test_missing_rpc_or_ambiguous_task_cannot_pass(self):
        row = self.table.read_text(encoding="utf-8")
        self.write("docs/implemente/index/rpc.md", row.replace("session —", "other —"))
        self.assertIn("agent.read", self.errors())
        self.write("docs/communication/openrpc.json", '{"methods":[{}]}')
        self.assertIn("missing method name", self.errors())

    def test_new_files_need_explicit_coverage_even_under_an_indexed_directory(self):
        for path in ("lib/domain/services/new.dart", "lib/core/other_service.dart",
                     "lib/application/use_cases/new.dart", "lib/application/rpc/sub/new.dart",
                     "lib/presentation/pages/nested/new_page.dart",
                     "lib/infrastructure/actions/nested/new_action_adapter.dart"):
            with self.subTest(path=path):
                self.write(path)
                self.assertIn(path, self.errors())
                (self.root / path).unlink()

    def test_ci_fails_for_a_new_service_until_the_task_is_recorded(self):
        source = "lib/application/services/renew.dart"
        self.write(source)
        errors = io.StringIO()
        with patch.object(checker, "ROOT", self.root), redirect_stderr(errors), redirect_stdout(io.StringIO()):
            self.assertEqual(checker.main([]), 1)
            self.assertIn(source, errors.getvalue())
            with self.aliases.open("a", encoding="utf-8") as stream:
                stream.write(f"{source}\tsession\n")
            self.assertEqual(checker.main([]), 0)

    def test_guide_mentions_and_directory_links_do_not_count_as_sources(self):
        row = self.table.read_text(encoding="utf-8").replace("session.dart", "")
        self.table.write_text(row.replace("../../guide.md", "../../../" + self.source), encoding="utf-8")
        self.assertIn(self.source, self.errors())

    def test_duplicate_keys_and_exact_rpc_method_boundaries(self):
        row = self.table.read_text(encoding="utf-8")
        self.write("docs/implemente/index/other.md", row)
        self.assertIn("duplicate key", self.errors())
        self.table.write_text(row.replace("session — agent.read", "next — agent.readMore"), encoding="utf-8")
        self.assertEqual(self.errors(), "")
        (self.root / "docs/implemente/index/other.md").unlink()
        self.assertIn("agent.read", self.errors())

    def test_stale_duplicate_and_unknown_mappings_are_rejected(self):
        self.aliases.write_text(
            f"source\ttask\n{self.extra}\tsession\n{self.extra}\tsession\n"
            f"{self.source}\tsession\nlib/missing.dart\tsession\n", encoding="utf-8")
        errors = self.errors()
        for path in (self.extra, self.source, "lib/missing.dart"):
            self.assertIn(path, errors)
        self.aliases.write_text(f"source\ttask\n{self.extra}\tghost\n", encoding="utf-8")
        self.assertIn("ghost", self.errors())

    def test_missing_check_and_invalid_table_row_are_actionable(self):
        (self.root / "test/session_test.dart").unlink()
        self.write("docs/implemente/index/other.md", "| broken — agent.read | no links |\n")
        errors = self.errors()
        self.assertIn("session_test.dart", errors)
        self.assertIn("other.md:1", errors)

    def test_guide_anchor_must_still_resolve_outside_code_examples(self):
        row = self.table.read_text(encoding="utf-8").replace("guide.md", "guide.md#token-policy")
        self.table.write_text(row, encoding="utf-8")
        self.write("docs/guide.md", "## Token policy\nRules\n")
        self.assertEqual(self.errors(), "")
        self.write("docs/guide.md", "## Access\n```md\n## Token policy\n```\n")
        self.assertIn("guide.md#token-policy", self.errors())

    def test_generated_files_are_excluded_and_empty_catalog_fails(self):
        self.write("lib/core/services/client.g.dart")
        self.assertEqual(self.errors(), "")
        self.write("docs/communication/openrpc.json", '{"methods":[]}')
        self.assertIn("openrpc.json", self.errors())

    def test_pagination_models_and_use_cases_are_not_desktop_pages(self):
        self.write("lib/domain/entities/token_page.dart")
        source = "lib/application/use_cases/list_token_page.dart"
        self.write(source)
        self.aliases.write_text(f"source\ttask\n{self.extra}\tsession\n{source}\tsession\n",
                                encoding="utf-8")
        self.assertEqual(self.errors(), "")


if __name__ == "__main__":
    unittest.main()
