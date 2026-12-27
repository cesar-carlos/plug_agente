import hashlib
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

from installer import build_local
from tool.release.check_changelog import check


class LocalInstallerTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.pubspec = self.root / "pubspec.yaml"
        self.pubspec.write_text("version: 1.9.5+1\n")
        (self.root / "CHANGELOG.md").write_text(
            "## Unreleased\n\n## 1.9.5 - 2025-01-01\nBuild: 1.9.5+1\nStatus: tagged\n- Old\n"
        )

    def test_missing_windows_plugins_block_packaging(self):
        builder = build_local.build_installer
        plugins = ("cnativeapi.dll", "flutter_local_notifications_windows.dll",
                   "WinSparkle.dll", "auto_updater_winsparkle_plugin.dll")
        with patch.object(builder, "BUILD_DIR", self.root):
            for name in builder.REQUIRED_VC_RUNTIME_DLLS + plugins:
                (self.root / name).write_bytes(b"fixture")
            builder.verify_bundled_windows_runtime()
            for name in plugins:
                with self.subTest(name=name):
                    path = self.root / name
                    path.unlink()
                    with self.assertRaisesRegex(SystemExit, name):
                        builder.verify_bundled_windows_runtime()
                    path.write_bytes(b"")
                    with self.assertRaisesRegex(SystemExit, name):
                        builder.verify_bundled_windows_runtime()
                    path.write_bytes(b"fixture")

    def test_only_head_is_packaged_and_rebuild_preserves_previous_installer(self):
        def git(*args):
            return subprocess.check_output(["git", *args], cwd=self.root)

        git("init", "-q")
        git("add", "pubspec.yaml", "CHANGELOG.md")
        git("-c", "user.name=Test", "-c", "user.email=test@example.org",
            "-c", "commit.gpgsign=false", "commit", "-qm", "Fixture")
        self.pubspec.write_text("version: 9.9.9+1\n")
        (self.root / ".env").write_text("LOCAL_ONLY=1")
        status = ("status", "--porcelain", "--", "pubspec.yaml", "CHANGELOG.md", ".env")
        original = git(*status)
        payloads = iter((b"first", b"second"))

        def compile_fixture(source, full, keys):
            self.assertEqual(full, "1.9.6+1")
            self.assertFalse((source / ".env").exists())
            self.assertIn("Status: local", check(source, full))
            exe = source / "PlugAgente-Setup-1.9.6.exe"
            exe.write_bytes(next(payloads))
            exe.with_suffix(".keys.json").write_text("{}")
            return exe

        with (patch.object(build_local, "ROOT", self.root),
              patch.object(build_local.build_installer, "configure_native_feed_keys", return_value="fixture"),
              patch.object(build_local, "build", side_effect=compile_fixture),
              patch("sys.argv", ["build_local.py"])):
            build_local.main()
            with patch("sys.argv", ["build_local.py", "--trust-checkout"]):
                build_local.main()
        self.assertNotIn(b"safe.directory", git("config", "--local", "--list"))
        self.assertEqual(self.pubspec.read_text(), "version: 9.9.9+1\n")
        self.assertEqual(git(*status), original)
        files = list(self.root.glob("installer/dist/teste-local-*/*.exe"))
        self.assertCountEqual([file.read_bytes() for file in files], [b"first", b"second"])
        for file in files:
            checksum = hashlib.sha256(file.read_bytes()).hexdigest()
            self.assertEqual(file.with_suffix(".exe.sha256").read_text().split()[0], checksum)

    def test_explicit_version_preserves_pending_notes_in_local_entry(self):
        path = self.root / "CHANGELOG.md"
        path.write_text(path.read_text().replace("## Unreleased", "## [Unreleased]\n- Pending"))
        full = build_local.prepare_version(self.root, "1.10.0+8")
        self.assertEqual(self.pubspec.read_text(), "version: 1.10.0+8\n")
        self.assertIn("- Pending", check(self.root, full))
        with self.assertRaisesRegex(ValueError, "prepared"):
            check(self.root, full, release=True)

    def test_rejects_invalid_or_non_increasing_versions(self):
        for value in ("1.9.6", "1.9.6+0", "1.9.5+2", "1.8.9+1", "../1.9.6+1"):
            with self.subTest(value=value), self.assertRaises(ValueError):
                build_local.prepare_version(self.root, value)
        self.assertEqual(self.pubspec.read_text(), "version: 1.9.5+1\n")

    def test_missing_evidence_leaves_no_partial_output(self):
        exe = self.root / "setup.exe"
        exe.write_bytes(b"fixture")
        dist = self.root / "dist"
        with self.assertRaises(FileNotFoundError):
            build_local.save(exe, dist, "1.9.6+1", "01234567")
        self.assertEqual(list(dist.iterdir()), [])

    def test_local_build_propagates_failed_installer_check_without_remote_steps(self):
        installer = self.root / "installer"
        release = self.root / "tool" / "release"
        installer.mkdir()
        release.mkdir(parents=True)
        (installer / "update_version.py").write_text("")
        (installer / "build_installer.py").write_text(
            "from pathlib import Path\nPath('built').touch()\n"
        )
        (release / "release_preflight.py").write_text(
            "import sys\nfrom pathlib import Path\n"
            "assert '--allow-existing-tag' in sys.argv\n"
            "assert '--check-pages' not in sys.argv\n"
            "if Path('built').exists():\n"
            "    assert '--check-installer' in sys.argv\n"
            "    assert sys.argv[sys.argv.index('--feed-public-key') + 1] == 'fixture'\n"
            "    sys.exit(17)\n"
        )
        with self.assertRaises(subprocess.CalledProcessError) as failure:
            build_local.build(self.root, "1.9.6+1", "fixture")
        self.assertEqual(failure.exception.returncode, 17)
