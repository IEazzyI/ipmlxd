import sys
import tempfile
import unittest
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/'Scripts'))
from swiftpm_native import inside, spec, stage_app


class NativeBuild(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root=Path(tmp.name)

    def test_project(self):
        cfg=stage_app(ROOT/'Tests/Fixtures/Phone',self.root/'App')
        project=spec(ROOT/'Tests/Fixtures/Library','LocalExample',cfg,False)
        app=project['targets']['Demo']
        self.assertEqual(app['dependencies'],[{'package':'Library','product':'LocalExample'}])
        self.assertTrue((self.root/'App/App.swift').exists())

    def test_zip(self):
        archive=self.root/'app.zip'
        with zipfile.ZipFile(archive,'w') as z:
            z.writestr('App.swift','import SwiftUI')
            z.writestr('Bridging.h','int f(void);')
            z.writestr('project.json','{"resources":{"note.txt":"SGk="},"identifier":"dev.test.app"}')
        cfg=stage_app(archive,self.root/'App')
        self.assertEqual((self.root/'App/note.txt').read_bytes(),b'Hi')
        opts=spec(self.root,'Foo',cfg,True)['targets']['Demo']['settings']['base']
        self.assertEqual(opts['SWIFT_OBJC_BRIDGING_HEADER'],'App/Bridging.h')
        self.assertEqual(opts['PRODUCT_BUNDLE_IDENTIFIER'],'dev.test.app')

    def test_zip_escape(self):
        archive=self.root/'bad.zip'
        with zipfile.ZipFile(archive,'w') as z:
            z.writestr('../File.swift','')
        with self.assertRaises(ValueError):
            stage_app(archive,self.root/'App')
        self.assertFalse((self.root/'File.swift').exists())

    def test_bad_input(self):
        with self.assertRaises(ValueError):
            inside(self.root,'..')
        with self.assertRaises(ValueError):
            spec(self.root,'Foo',{'identifier':'../x'},False)
