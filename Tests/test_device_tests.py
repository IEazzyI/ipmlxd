"""Host checks for the exact test inputs shipped in the phone runner."""
import json
import pathlib
import re
import subprocess
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
CODE = (ROOT/'Sources/DeviceTests.h').read_text()
STRING = r'@("(?:[^"\\]|\\.)*")'

class DeviceFixtures(unittest.TestCase):
    def test_step_coverage(self):
        groups = re.findall(r'@\[@"([0-9.]+)",@\[([^\]]+)\]\]', CODE)
        steps = [name for _,items in groups for name in re.findall(r'@"([^"]+)"',items)]
        self.assertEqual(len(steps),31)
        self.assertEqual(len(set(steps)),len(steps))
        for step in steps:
            self.assertIn('[name isEqual:@"'+step+'"]',CODE)
        self.assertEqual(steps[steps.index('Signing')-1],'UIKit IPA')
        self.assertEqual([v for v,_ in groups[:5]],['0','0.1.0','0.2.0','0.3.0','0.4.0'])
        early = [name for _,items in groups[:5] for name in re.findall(r'@"([^"]+)"',items)]
        self.assertEqual(len(early),25)
        self.assertEqual(early[-14:],['Swift','SwiftUI compile','Swift cycle','Swift modules','Swift resources','Swift mixed','Swift main.swift','Swift versions','Swift lockfile','Static XCFramework','Swift macro and plugin','Swift large package','Dynamic XCFramework','Binary checksum'])
        self.assertFalse(set(early) & {'Signing','UIKit IPA','SwiftUI IPA','UIKit','SwiftUI','Project ZIP'})
        self.assertIn('if(!self.fullSuite && [group[0] isEqual:@"0.4.0"])break;',CODE)

    def test_report_allowlist(self):
        export = CODE.split('static NSURL *DTArchive(void)')[1].split('@interface')[0]
        self.assertEqual(set(re.findall(r'items\[@"([^"]+)"\]', export)), {'report.json','summary.txt'})
        self.assertIn('for(NSString *name in DTImages())',export)
        self.assertNotIn('SigningData',export)
        self.assertNotIn('password',export)
        self.assertNotIn('enumeratorAtURL',export)
        self.assertIn('return @[@"UIKit.png",@"SwiftUI.png"]', CODE)

    def test_language_inputs(self):
        inputs = re.findall(r'CompileSource\('+STRING+r',dir,(\d),@"(\w+)"', CODE)
        self.assertEqual(len(inputs),4)
        for literal,mode,stem in inputs:
            compiler = 'cc' if mode=='1' else 'c++'
            std = {'1':'c17','2':'c++17','3':'c++20'}[mode]
            proc = subprocess.run([compiler,'-x','c' if mode=='1' else 'c++','-std='+std,
                                   '-fsyntax-only','-'],input=json.loads(literal),text=True,capture_output=True)
            if stem=='invalid':
                self.assertNotEqual(proc.returncode,0)
                self.assertIn('missing_symbol',proc.stderr)
            else:
                self.assertEqual(proc.returncode,0,proc.stderr)

    def test_link_fixture(self):
        sources=re.search(r'GenerateLinked\('+STRING+','+STRING+',dir',CODE).groups()
        with tempfile.TemporaryDirectory() as tmp:
            root=pathlib.Path(tmp)
            files=[root/'main.c',root/'value.c']
            for path,source in zip(files,sources):
                path.write_text(json.loads(source))
            subprocess.run(['cc',*files,'-o',root/'sample'],check=True)
            self.assertEqual(subprocess.run([root/'sample']).returncode,42)

if __name__=='__main__':
    unittest.main()
