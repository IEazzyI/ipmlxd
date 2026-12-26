import json, sys, tempfile, unittest, zipfile
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'Scripts'))
from simulator import stage, package_order

class Export(unittest.TestCase):
    def unpack(self, name='App.swift', **settings):
        with tempfile.TemporaryDirectory() as d:
            root=Path(d)
            with zipfile.ZipFile(root/'input.zip','w') as z:
                z.writestr('project.json',json.dumps(dict({'identifier':'dev.sample'},**settings)))
                z.writestr(name,'import SwiftUI')
            return stage(root/'input.zip',root)

    def test_export(self):
        for name in ['App.swift','main.m','Hello World.mm']:
            self.assertEqual(self.unpack(name)['identifier'],'dev.sample')

    def test_graph(self):
        deps={"A":{"A.swift":"import B"},"B":{"B.swift":"import UIKit"}}
        self.assertEqual(package_order(deps),["B","A"])
        deps["B"]["B.swift"]="import A"
        with self.assertRaises(ValueError):
            package_order(deps)

    def test_path(self):
        for name in ['../escape.m','a/b.m','-Xlinker.swift','run.sh']:
            with self.assertRaises(ValueError):
                self.unpack(name)

    def test_settings(self):
        for options in [dict(identifier='..'),dict(swiftPackages={'A':{}}),dict(resources=['file'])]:
            with self.assertRaises(ValueError):
                self.unpack(**options)

if __name__=='__main__':
    unittest.main()
