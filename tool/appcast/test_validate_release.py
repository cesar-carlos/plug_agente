from __future__ import annotations

import argparse
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from tool.appcast import appcast_manager
from tool.appcast import validate_release


class ValidateReleaseTests(unittest.TestCase):
    def test_signed_feed_matches_github_manifest_and_requires_both_signatures(self) -> None:
        from tool.appcast.appcast_signing import generate_keypair

        installer = self.build_release().asset
        manifest_name = "PlugAgente-Manifest-1.6.6.json"
        manifest_url = installer.url.replace(installer.name, manifest_name)
        manifest = {"name": manifest_name, "browser_download_url": manifest_url, "digest": "sha256:" + "a" * 64}
        assets = [manifest, {"name": installer.name, "browser_download_url": installer.url,
                             "size": int(installer.size), "digest": "sha256:" + installer.digest}]
        private, public = generate_keypair()
        context = appcast_manager.AppcastContext(
            version_short="1.6.6", full_version="1.6.6+1", asset_url=installer.url,
            asset_size=installer.size, asset_sha256=installer.digest,
            manifest_url=manifest_url, manifest_sha256="a" * 64, rollout_percentage=5,
        )
        tree = appcast_manager.update_appcast_tree(
            appcast_manager.et.ElementTree(appcast_manager._base_rss_root()),
            context, signing_private_key_b64=private,
        )
        args = validate_release.build_parser().parse_args([
            "--tag", "v1.6.6", "--feed-url", "https://example.com/feed",
            "--rollout-percentage", "5", "--public-keys", public,
        ])
        with patch.object(validate_release, "github_request_json", return_value={"assets": assets}), \
                patch.object(appcast_manager, "fetch_feed_root", return_value=tree.getroot()):
            release = validate_release.load_release("owner/repo", args.tag)
            self.assertEqual(validate_release.validate_appcast(args, release), "1.6.6+1")
            with tempfile.TemporaryDirectory() as directory:
                path = Path(directory) / "appcast.xml"
                appcast_manager.write_appcast_tree(tree, path)
                local = validate_release.build_parser().parse_args([
                    "--tag", args.tag, "--appcast", str(path), "--rollout-percentage", "5",
                    "--public-keys", public,
                ])
                self.assertEqual(validate_release.validate_appcast(local, release), "1.6.6+1")
            args.public_keys = ""
            with self.assertRaisesRegex(ValueError, "public-keys"):
                validate_release.validate_appcast(args, release)
            args.public_keys = public
            enclosure = tree.find("channel/item/enclosure")
            for name in ("edSignature", "manifestSignature"):
                key = appcast_manager._plug_attr(name)
                original = enclosure.attrib.pop(key)
                with self.subTest(name=name), self.assertRaisesRegex(ValueError, "signature"):
                    validate_release.validate_appcast(args, release)
                enclosure.set(key, ("A" if original[0] != "A" else "B") + original[1:])
                with self.subTest(tampered=name), self.assertRaisesRegex(ValueError, "signature"):
                    validate_release.validate_appcast(args, release)
                enclosure.set(key, original)
            with patch.dict(manifest, browser_download_url=manifest_url + ".other"):
                with self.assertRaisesRegex(ValueError, "manifest identity"):
                    validate_release.validate_appcast(args, validate_release.load_release("owner/repo", args.tag))
            for digest in ("sha256:" + "b" * 64, "", "invalid"):
                manifest["digest"] = digest
                with self.subTest(digest=digest), self.assertRaises(ValueError):
                    validate_release.validate_appcast(args, validate_release.load_release("owner/repo", args.tag))
            assets.remove(manifest)
            with self.assertRaisesRegex(ValueError, "manifest identity"):
                validate_release.validate_appcast(args, validate_release.load_release("owner/repo", args.tag))

    def build_release(self) -> validate_release.ReleaseInfo:
        return validate_release.ReleaseInfo(
            tag="v1.6.6",
            name="Version 1.6.6",
            body="Release notes",
            asset=validate_release.ReleaseAsset(
                name="PlugAgente-Setup-1.6.6.exe",
                url="https://github.com/cesar-carlos/plug_agente/releases/download/v1.6.6/PlugAgente-Setup-1.6.6.exe",
                size="12345",
                digest="0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef",
            ),
        )

    def test_validate_appcast_accepts_release_context(self) -> None:
        release = self.build_release()
        context = appcast_manager.AppcastContext(
            version_short="1.6.6",
            full_version="1.6.6+1",
            asset_url=release.asset.url,
            asset_size=release.asset.size,
            asset_sha256=release.asset.digest,
            asset_name=release.asset.name,
            release_body=release.body,
        )
        tree = appcast_manager.update_appcast_tree(
            appcast_manager.et.ElementTree(appcast_manager._base_rss_root()),
            context,
        )

        with tempfile.TemporaryDirectory() as tmpdir:
            appcast_path = Path(tmpdir) / "appcast.xml"
            appcast_manager.write_appcast_tree(tree, appcast_path)
            args = argparse.Namespace(
                appcast=appcast_path,
                feed_url=None,
                no_cache_bust=False,
                full_version=None,
                channel=appcast_manager.DEFAULT_CHANNEL,
                rollout_percentage=appcast_manager.DEFAULT_ROLLOUT_PERCENTAGE,
                max_items=10,
            )

            full_version = validate_release.validate_appcast(args, release)

        self.assertEqual(full_version, "1.6.6+1")

    def test_validate_appcast_rejects_stale_latest_version(self) -> None:
        release = self.build_release()
        stale_context = appcast_manager.AppcastContext(
            version_short="1.6.5",
            full_version="1.6.5+1",
            asset_url=release.asset.url.replace("v1.6.6", "v1.6.5").replace("1.6.6.exe", "1.6.5.exe"),
            asset_size=release.asset.size,
            asset_sha256=release.asset.digest,
            asset_name="PlugAgente-Setup-1.6.5.exe",
            release_body=release.body,
        )
        tree = appcast_manager.update_appcast_tree(
            appcast_manager.et.ElementTree(appcast_manager._base_rss_root()),
            stale_context,
        )

        with tempfile.TemporaryDirectory() as tmpdir:
            appcast_path = Path(tmpdir) / "appcast.xml"
            appcast_manager.write_appcast_tree(tree, appcast_path)
            args = argparse.Namespace(
                appcast=appcast_path,
                feed_url=None,
                no_cache_bust=False,
                full_version=None,
                channel=appcast_manager.DEFAULT_CHANNEL,
                rollout_percentage=appcast_manager.DEFAULT_ROLLOUT_PERCENTAGE,
                max_items=10,
            )

            with self.assertRaisesRegex(ValueError, "does not match release version"):
                validate_release.validate_appcast(args, release)

    def test_load_release_requires_asset_digest(self) -> None:
        original_request = validate_release.github_request_json
        validate_release.github_request_json = lambda _: {
            "tag_name": "v1.6.6",
            "name": "Version 1.6.6",
            "body": "Release notes",
            "assets": [
                {
                    "name": "PlugAgente-Setup-1.6.6.exe",
                    "browser_download_url": "https://example.com/PlugAgente-Setup-1.6.6.exe",
                    "size": 12345,
                }
            ],
        }
        try:
            with self.assertRaisesRegex(ValueError, "missing GitHub digest"):
                validate_release.load_release("owner/repo", "v1.6.6")
        finally:
            validate_release.github_request_json = original_request


if __name__ == "__main__":
    unittest.main()
