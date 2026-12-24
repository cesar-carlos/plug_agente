from __future__ import annotations

import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from tool.release import release_preflight


class ReleasePreflightTests(unittest.TestCase):
    def test_installer_and_preflight_locate_inno_7_outside_path(self):
        from installer import build_installer

        compiler = r"C:\Program Files\Inno Setup 7\ISCC.exe"
        with (patch("shutil.which", return_value=None),
              patch.object(Path, "exists", autospec=True, side_effect=lambda p: str(p) == compiler)):
            self.assertEqual(release_preflight.find_iscc(), compiler)
            self.assertEqual(build_installer.find_iscc(), compiler)

    def test_full_suite_covers_architecture_without_second_invocation(self):
        args = release_preflight.build_parser().parse_args(['--tests-ci', '--architecture'])
        with (patch.object(release_preflight, 'run', return_value=subprocess.CompletedProcess([], 0, stdout='OK')) as run,
              patch('tool.odbc.prepare_package_native.prepare_native_library', return_value=Path('native.dll'))):
            release_preflight.run_optional_checks(args)
        tests = [call.args[0] for call in run.call_args_list if call.args[0][:2] == ['flutter', 'test']]
        self.assertEqual(tests, [['flutter', 'test', '--exclude-tags', 'live || slow || perf']])

    def test_standalone_architecture_check_is_preserved(self):
        args = release_preflight.build_parser().parse_args(['--architecture'])
        with patch.object(release_preflight, 'run', return_value=subprocess.CompletedProcess([], 0, stdout='OK')) as run:
            release_preflight.run_optional_checks(args)
        self.assertEqual(run.call_args.args[0], ['flutter', 'test', 'test/architecture/layer_boundaries_test.dart'])

    def test_appcast_signing_runs_once_and_rejects_skips(self):
        args = release_preflight.build_parser().parse_args(['--appcast-tooling'])
        with patch.object(release_preflight, 'run', return_value=subprocess.CompletedProcess([], 0, stdout='OK (skipped=1)', stderr='')) as run:
            with self.assertRaisesRegex(RuntimeError, 'skipped tests'):
                release_preflight.run_optional_checks(args)
        calls = [call for call in run.call_args_list if 'tool.appcast.test_appcast_signing' in call.args[0]]
        self.assertEqual(len(calls), 1)

    def test_signpath_preflight_requires_its_token_instead_of_a_pfx(self):
        configured = {"SIGNPATH_API_TOKEN", "AUTO_UPDATE_FEED_PUBLIC_KEY", "APPCAST_SIGNING_PRIVATE_KEY"}
        with patch.object(release_preflight, "list_github_actions_secrets", return_value=configured):
            warnings = release_preflight.collect_publish_secret_warnings("owner/repo", "signpath")
        self.assertFalse(any("CERT_BASE64" in warning for warning in warnings))
        self.assertFalse(any("SIGNPATH_API_TOKEN is not configured" in warning for warning in warnings))

    def test_signpath_preflight_reports_a_missing_token(self):
        with patch.object(release_preflight, "list_github_actions_secrets", return_value=set()):
            warnings = release_preflight.collect_publish_secret_warnings("owner/repo", "signpath")
        self.assertTrue(any("SIGNPATH_API_TOKEN is not configured" in warning for warning in warnings))

    def setUp(self) -> None:
        self.temp_dir = tempfile.TemporaryDirectory()
        self.root = Path(self.temp_dir.name)
        self.pubspec = self.root / "pubspec.yaml"
        self.setup_iss = self.root / "installer" / "setup.iss"
        self.app_version = self.root / "lib" / "core" / "constants" / "app_version.g.dart"
        self.dist_dir = self.root / "installer" / "dist"
        self.setup_iss.parent.mkdir(parents=True)
        self.app_version.parent.mkdir(parents=True)
        self.dist_dir.mkdir(parents=True)
        self.write_version_files()
        (self.root / "CHANGELOG.md").write_text("## Unreleased\n\n## 1.6.6 - 2026-05-12\nStatus: local\nBuild: 1.6.6+1\n- Fixture release.\n", encoding="utf-8")

        patches = [
            patch.object(release_preflight, "PROJECT_ROOT", self.root),
            patch.object(release_preflight, "PUBSPEC", self.pubspec),
            patch.object(release_preflight, "SETUP_ISS", self.setup_iss),
            patch.object(release_preflight, "APP_VERSION_DART", self.app_version),
            patch.object(release_preflight, "DIST_DIR", self.dist_dir),
        ]
        self.patchers = patches
        for patcher in patches:
            patcher.start()

    def tearDown(self) -> None:
        for patcher in reversed(self.patchers):
            patcher.stop()
        self.temp_dir.cleanup()

    def write_version_files(
        self,
        *,
        full_version: str = "1.6.6+1",
        setup_version: str = "1.6.6",
        generated_version: str = "1.6.6+1",
    ) -> None:
        self.pubspec.write_text(f"name: plug_agente\nversion: {full_version}\n", encoding="utf-8")
        self.setup_iss.write_text(f'#define MyAppVersion "{setup_version}"\n', encoding="utf-8")
        self.app_version.write_text(f'const String appVersion = "{generated_version}";\n', encoding="utf-8")

    def test_load_version_state_reads_synced_files(self) -> None:
        state = release_preflight.load_version_state()

        self.assertEqual(state.full_version, "1.6.6+1")
        self.assertEqual(state.short_version, "1.6.6")
        self.assertEqual(state.setup_version, "1.6.6")
        self.assertEqual(state.generated_version, "1.6.6+1")

    def test_ensure_version_sync_rejects_setup_mismatch(self) -> None:
        self.write_version_files(setup_version="1.6.5")
        state = release_preflight.load_version_state()

        with self.assertRaisesRegex(RuntimeError, "setup.iss version"):
            release_preflight.ensure_version_sync(state, "1.6.6")

    def test_ensure_clean_worktree_rejects_dirty_status(self) -> None:
        def fake_run(_: list[str], *, check: bool = True) -> subprocess.CompletedProcess[str]:
            return subprocess.CompletedProcess(args=[], returncode=0, stdout=" M pubspec.yaml\n", stderr="")

        with patch.object(release_preflight, "run", side_effect=fake_run):
            with self.assertRaisesRegex(RuntimeError, "Working tree is not clean"):
                release_preflight.ensure_clean_worktree(allow_dirty=False)

    def test_ensure_tag_available_rejects_existing_remote_tag(self) -> None:
        def fake_run(cmd: list[str], *, check: bool = True) -> subprocess.CompletedProcess[str]:
            stdout = ""
            if cmd[:3] == ["git", "ls-remote", "--tags"]:
                stdout = "abc123\trefs/tags/v1.6.6\n"
            return subprocess.CompletedProcess(args=cmd, returncode=0, stdout=stdout, stderr="")

        with patch.object(release_preflight, "run", side_effect=fake_run):
            with self.assertRaisesRegex(RuntimeError, "Remote tag already exists"):
                release_preflight.ensure_tag_available("v1.6.6")

    def test_ensure_installer_exists_accepts_non_empty_asset(self) -> None:
        installer = self.dist_dir / "PlugAgente-Setup-1.6.6.exe"
        installer.write_bytes(b"installer")

        release_preflight.ensure_installer_exists("1.6.6")

    def test_ensure_feed_public_key_embedded_no_op_when_empty(self) -> None:
        # No key configured -> nothing to check, must return cleanly.
        release_preflight.ensure_feed_public_key_embedded("1.6.6", "")
        release_preflight.ensure_feed_public_key_embedded("1.6.6", "   ")

    def test_compressed_installer_uses_bound_payload_evidence(self):
        from tool.release.installer_key_evidence import inspect_payload, record
        key = "AgioCsHZr/MmqPmckUOzs5IKWwjkCRaEFgQGS3wwRNA="
        bundle = self.root / "build/windows/x64/runner/Release"
        for name in ("data/app.so", "updater/plug_update_client.exe"):
            path = bundle / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(b"payload-" + key.encode())
        installer = self.dist_dir / "PlugAgente-Setup-1.6.6.exe"
        installer.write_bytes(b"compressed installer without plaintext key")
        record(installer, bundle, key, inspect_payload(bundle, key))
        release_preflight.ensure_feed_public_key_embedded("1.6.6", key)
        installer.write_bytes(b"changed compressed installer")
        with self.assertRaisesRegex(RuntimeError, "evidence"):
            release_preflight.ensure_feed_public_key_embedded("1.6.6", key)

    def test_plaintext_key_without_packaging_evidence_is_not_proof(self):
        key = "AgioCsHZr/MmqPmckUOzs5IKWwjkCRaEFgQGS3wwRNA="
        (self.dist_dir / "PlugAgente-Setup-1.6.6.exe").write_bytes(key.encode())
        with self.assertRaisesRegex(RuntimeError, "evidence"):
            release_preflight.ensure_feed_public_key_embedded("1.6.6", key)

    def test_run_wraps_cmd_and_bat_files_for_windows_execution(self) -> None:
        with (
            patch.object(release_preflight.shutil, "which", return_value=r"C:\tools\flutter.bat"),
            patch.object(release_preflight.subprocess, "run") as subprocess_run,
        ):
            subprocess_run.return_value = subprocess.CompletedProcess(
                args=[],
                returncode=0,
                stdout="",
                stderr="",
            )

            release_preflight.run(["flutter", "analyze"])

        called_cmd = subprocess_run.call_args.args[0]
        called_kwargs = subprocess_run.call_args.kwargs
        self.assertEqual(
            called_cmd,
            ["cmd.exe", "/d", "/c", r"C:\tools\flutter.bat", "analyze"],
        )
        self.assertEqual(called_kwargs["encoding"], "utf-8")
        self.assertEqual(called_kwargs["errors"], "replace")

    def test_ensure_github_pages_workflow_ready_accepts_actions_pages(self) -> None:
        result = subprocess.CompletedProcess(
            args=[],
            returncode=0,
            stdout='{"build_type":"workflow"}',
            stderr="",
        )

        with patch.object(release_preflight, "run", return_value=result):
            release_preflight.ensure_github_pages_workflow_ready("owner/repo")

    def test_main_with_gate_invokes_ci_parity_checks(self) -> None:
        state = release_preflight.VersionState(
            full_version="1.6.6+1",
            short_version="1.6.6",
            setup_version="1.6.6",
            generated_version="1.6.6+1",
        )
        with (
            patch.object(release_preflight, "load_version_state", return_value=state),
            patch.object(release_preflight, "ensure_clean_worktree"),
            patch.object(release_preflight, "ensure_version_sync"),
            patch.object(release_preflight, "ensure_tools"),
            patch.object(release_preflight, "ensure_tag_available"),
            patch.object(release_preflight, "run_optional_checks") as optional_checks,
        ):
            code = release_preflight.main(
                ["--gate", "--version", "1.6.6", "--allow-dirty", "--allow-existing-tag"]
            )

        self.assertEqual(code, 0)
        args = optional_checks.call_args.args[0]
        self.assertTrue(args.analyze)
        self.assertTrue(args.tests_ci)
        self.assertTrue(args.architecture)
        self.assertTrue(args.appcast_tooling)

    def test_ensure_appcast_signing_tests_not_skipped_rejects_skipped_suite(self) -> None:
        result = subprocess.CompletedProcess(
            args=[],
            returncode=0,
            stdout="OK (skipped=1)",
            stderr="",
        )
        with patch.object(release_preflight, "run", return_value=result):
            with self.assertRaisesRegex(RuntimeError, "skipped tests"):
                release_preflight.ensure_appcast_signing_tests_not_skipped()

    def test_compile_iss_syntax_requires_iscc(self) -> None:
        with patch.object(release_preflight, "find_iscc", return_value=None):
            with self.assertRaisesRegex(RuntimeError, "ISCC is required"):
                release_preflight.compile_iss_syntax()

    def test_compile_iss_syntax_passes_compile_script_only_define(self) -> None:
        with (
            patch.object(release_preflight, "find_iscc", return_value="ISCC"),
            patch.object(release_preflight, "run") as run_mock,
        ):
            release_preflight.compile_iss_syntax()

        cmd = run_mock.call_args.args[0]
        self.assertEqual(cmd[0], "ISCC")
        self.assertIn("/DCOMPILE_SCRIPT_ONLY", cmd)
        self.assertTrue(any(str(part).startswith("/O") for part in cmd))
        self.assertEqual(run_mock.call_args.kwargs["cwd"], release_preflight.SETUP_ISS.parent)

    def test_main_compile_iss_skips_version_and_tag_checks(self) -> None:
        with (
            patch.object(release_preflight, "compile_iss_syntax") as compile_iss,
            patch.object(release_preflight, "load_version_state") as load_state,
            patch.object(release_preflight, "ensure_tag_available") as tag_check,
        ):
            code = release_preflight.main(["--compile-iss"])

        self.assertEqual(code, 0)
        compile_iss.assert_called_once()
        load_state.assert_not_called()
        tag_check.assert_not_called()

    def test_early_checks_validates_tag_without_version_sync(self) -> None:
        with (
            patch.object(release_preflight, "find_iscc", return_value=None),
            patch.object(release_preflight, "ensure_early_tools") as tool_check,
            patch.object(release_preflight, "ensure_tag_available") as tag_check,
        ):
            release_preflight.run_early_checks(
                release_preflight.build_parser().parse_args(
                    ["--early", "--version", "1.6.7", "--require-iscc"]
                ),
                "1.6.7",
            )
        tag_check.assert_called_once_with("v1.6.7")
        tool_check.assert_called_once_with(require_iscc=True)

    def test_early_tool_check_rejects_missing_required_iscc(self) -> None:
        with (
            patch.object(release_preflight, "command_exists", return_value=True),
            patch.object(release_preflight, "find_iscc", return_value=None),
        ):
            with self.assertRaisesRegex(RuntimeError, "Missing required command.*ISCC"):
                release_preflight.ensure_early_tools(require_iscc=True)
            release_preflight.ensure_early_tools(require_iscc=False)

    def test_collect_publish_secret_warnings_lists_missing_secrets(self) -> None:
        with patch.object(release_preflight, "list_github_actions_secrets", return_value=set()):
            warnings = release_preflight.collect_publish_secret_warnings("owner/repo")
        self.assertGreaterEqual(len(warnings), 2)
        joined = " ".join(warnings)
        self.assertNotIn("RELEASE_PUBLISH_TOKEN", joined)
        self.assertIn("APPCAST_SIGNING_PRIVATE_KEY", joined)
        self.assertNotIn("WINDOWS_CODE_SIGNING_CERT_BASE64", joined)

    def test_unavailable_github_cli_warns_without_claiming_missing_secrets(self):
        for outcome in (FileNotFoundError("gh"), subprocess.CompletedProcess([], 1, stdout="denied")):
            with self.subTest(outcome=outcome), patch.object(release_preflight, "run", side_effect=[outcome]):
                warnings = release_preflight.collect_publish_secret_warnings("owner/repo")
                self.assertEqual(len(warnings), 1)
                self.assertIn("could not verify", warnings[0])
                self.assertNotIn("is not configured", warnings[0])

    def test_list_github_actions_secrets_parses_names(self) -> None:
        result = subprocess.CompletedProcess(
            args=[],
            returncode=0,
            stdout="RELEASE_PUBLISH_TOKEN\t2026-01-01\nWINDOWS_CODE_SIGNING_CERT_BASE64\t2026-01-01\n",
            stderr="",
        )
        with patch.object(release_preflight, "run", return_value=result):
            names = release_preflight.list_github_actions_secrets("owner/repo")
        self.assertEqual(
            names,
            {"RELEASE_PUBLISH_TOKEN", "WINDOWS_CODE_SIGNING_CERT_BASE64"},
        )

    def test_ensure_github_pages_workflow_ready_rejects_missing_pages(self) -> None:
        result = subprocess.CompletedProcess(
            args=[],
            returncode=1,
            stdout="",
            stderr="Not Found",
        )

        with patch.object(release_preflight, "run", return_value=result):
            with self.assertRaisesRegex(RuntimeError, "GitHub Pages is not enabled"):
                release_preflight.ensure_github_pages_workflow_ready("owner/repo")


if __name__ == "__main__":
    unittest.main()
