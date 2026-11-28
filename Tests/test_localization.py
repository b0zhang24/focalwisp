import ast
import json
from pathlib import Path
import re
import subprocess
import unittest

ROOT = Path(__file__).resolve().parents[1]


def catalogue(language):
    path = ROOT / "Resources" / (language + ".lproj") / "Localizable.strings"
    result = subprocess.run(
        ["plutil", "-convert", "json", "-o", "-", str(path)],
        capture_output=True,
        text=True,
        check=True,
    )
    return json.loads(result.stdout)


class LocalizationTests(unittest.TestCase):
    def test_ui_keys_are_present_and_format_arguments_match(self):
        chinese, english = catalogue("zh-Hans"), catalogue("en")
        self.assertEqual(set(chinese), set(english))
        for file in (ROOT / "Sources").glob("*.swift"):
            for key in re.findall(r'L10n\.(?:text|format)\("([^"]*)"', file.read_text()):
                self.assertIn(key, english, file.name + " / " + key)
        for key in english:
            self.assertEqual(
                re.findall(r"%[d@]", chinese[key]), re.findall(r"%[d@]", english[key]), key
            )
            self.assertFalse(re.search(r"[\u4e00-\u9fff]", english[key]), key)

    def test_generated_collector_messages_have_translations(self):
        english = catalogue("en")
        for file in ("bridge.py", "discovery.py"):
            tree = ast.parse((ROOT / "Resources" / file).read_text())
            for node in ast.walk(tree):
                if isinstance(node, ast.Constant) and isinstance(node.value, str):
                    value = node.value
                    if re.search(r"[\u4e00-\u9fff]", value) and value != "拒绝":
                        self.assertIn(value, english, file + " / " + value)

    def test_permission_descriptions_are_localized(self):
        for language in ("en", "zh-Hans"):
            path = ROOT / "Resources" / (language + ".lproj") / "InfoPlist.strings"
            result = subprocess.run(
                ["plutil", "-convert", "json", "-o", "-", str(path)],
                capture_output=True,
                text=True,
                check=True,
            )
            self.assertTrue(json.loads(result.stdout)["NSAppleEventsUsageDescription"])


if __name__ == "__main__":
    unittest.main()
