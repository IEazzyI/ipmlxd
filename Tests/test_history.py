from pathlib import Path
import plistlib
import unittest

ROOT = Path(__file__).resolve().parents[1]

class VersionHistory(unittest.TestCase):
    def test_history(self):
        info = plistlib.loads((ROOT/'Sources/Info.plist').read_bytes())
        rows = (ROOT/'Sources/History.txt').read_text(encoding='utf-8').splitlines()
        entries = [row.split('|') for row in rows]
        self.assertEqual(entries[0][:2], [info['CFBundleVersion'],info['CFBundleShortVersionString']])
        self.assertEqual([int(row[0]) for row in entries],list(range(int(info['CFBundleVersion']),0,-1)))
        for build, version, ru, en in entries:
            self.assertRegex(version,r'^\d+\.\d+\.\d+$')
            self.assertTrue(ru.strip() and en.strip(),build)
        self.assertIn('cp Sources/History.txt "$APP/History.txt"',(ROOT/'Scripts/build.sh').read_text())
