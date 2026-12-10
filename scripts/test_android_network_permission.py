#!/usr/bin/env python3
"""Positive/negative controls for the actual CI permission checker."""
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ET

from check_android_network_permission import check_manifest, declares_internet

PREFIX = '<manifest xmlns:android="http://schemas.android.com/apk/res/android">'


class OfflineManifestGateTests(unittest.TestCase):
    def test_comment_only_mention_passes(self):
        root = ET.fromstring(PREFIX + '<!-- android.permission.INTERNET is absent --><application /></manifest>')
        self.assertFalse(declares_internet(root))

    def test_real_permission_fails_for_every_supported_tag(self):
        for tag in ("uses-permission", "uses-permission-sdk-23", "uses-permission-sdk-m"):
            with self.subTest(tag=tag):
                root = ET.fromstring(PREFIX + f'<{tag} android:name="android.permission.INTERNET" /></manifest>')
                self.assertTrue(declares_internet(root))

    def test_namespace_alias_cannot_bypass_gate(self):
        root = ET.fromstring('<manifest xmlns:a="http://schemas.android.com/apk/res/android"><uses-permission a:name="android.permission.INTERNET" /></manifest>')
        self.assertTrue(declares_internet(root))

    def test_other_permissions_and_application_text_pass(self):
        root = ET.fromstring(PREFIX + '<uses-permission android:name="android.permission.CAMERA" /><application android:label="android.permission.INTERNET" /></manifest>')
        self.assertFalse(declares_internet(root))

    def test_actual_cli_rejects_real_permission_and_accepts_comment(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "AndroidManifest.xml"
            for body, expected in [('<!-- android.permission.INTERNET -->', 0), ('<uses-permission android:name="android.permission.INTERNET" />', 1)]:
                path.write_text(PREFIX + body + '</manifest>')
                result = subprocess.run([sys.executable, str(Path(__file__).with_name('check_android_network_permission.py')), str(path)], capture_output=True)
                self.assertEqual(expected, result.returncode, result.stderr)

    def test_invalid_xml_and_non_manifest_fail_closed(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "AndroidManifest.xml"
            path.write_text('<manifest>')
            with self.assertRaises(ET.ParseError):
                check_manifest(path)
            path.write_text('<application />')
            with self.assertRaises(ValueError):
                check_manifest(path)


if __name__ == "__main__":
    unittest.main()
