import sys
import tempfile
import unittest
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1]/'Scripts'))
from swiftpm_export import collect


class Packages(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name).resolve()
        self.dep = self.root/'.build/checkouts/base'
        self.dep.mkdir(parents=True)
        (self.root/'Package.swift').write_text('// manifest')
        self.graph = dict(path=str(self.root), dependencies=[dict(path=str(self.dep))]*2)
        self.desc = {}
        for path, name in [(self.root, 'Client'), (self.dep, 'Base')]:
            (path/'A.swift').write_text('public let answer=42')
            self.desc[path] = dict(targets=[dict(type='library', module_type='SwiftTarget',
                                                name=name, path='.', sources=['A.swift'])])

    def test_shared_dependency(self):
        self.assertEqual(set(collect(self.root,self.graph,self.desc.get)),
                         {'Package.swift','Sources/Base/A.swift','Sources/Client/A.swift'})

    def test_collision(self):
        self.desc[self.dep]['targets'][0]['name']='client'
        with self.assertRaises(ValueError):
            collect(self.root,self.graph,self.desc.get)

    def test_unsupported(self):
        self.desc[self.dep]['targets'][0]['resources']=['logo.png']
        with self.assertRaises(ValueError):
            collect(self.root,self.graph,self.desc.get)

    def test_localization(self):
        file=self.dep/'en.lproj'/'Localizable.strings'
        file.parent.mkdir()
        file.write_bytes(b'hello')
        self.desc[self.dep]['targets'][0]['resources']=[dict(path=str(file))]
        result=collect(self.root,self.graph,self.desc.get)
        self.assertEqual(result['Sources/Base/en.lproj/Localizable.strings'],b'hello')

    def test_escape(self):
        self.desc[self.dep]['targets'][0]['sources']=['../../../A.swift']
        with self.assertRaises(ValueError):
            collect(self.root,self.graph,self.desc.get)

class NativeSwiftPM(unittest.TestCase):
    def test_actual_swiftpm(self):
        import shutil
        import subprocess
        import zipfile
        if not shutil.which('swift'):
            self.skipTest('Requires SwiftPM')
        with tempfile.TemporaryDirectory() as temp:
            root=Path(temp)
            (root/'Package.swift').write_text(
                '// swift-tools-version: 5.9\nimport PackageDescription\n'
                'let package = Package(name: "Example", products: [.library(name: "Client", targets: ["Client"])],'
                'targets: [.target(name: "Base"),.target(name: "Client", dependencies: ["Base"])])')
            for name,code in [('Base','public let x=1'),('Client','import Base\npublic let y=x')]:
                folder=root/'Sources'/name
                folder.mkdir(parents=True)
                (folder/'A.swift').write_text(code)
            script=Path(__file__).resolve().parents[1]/'Scripts/swiftpm_export.py'
            subprocess.run([sys.executable,script,root],cwd=root,check=True)
            with zipfile.ZipFile(root/'ipmlxd-package.zip') as z:
                self.assertEqual(set(z.namelist()), {'Package.swift','Sources/Base/A.swift','Sources/Client/A.swift'})
