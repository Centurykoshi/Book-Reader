"""Synthetic archive test for asset verifier; not a claim of an actual APK/EXE."""
import importlib.util, json, tempfile, unittest, zipfile
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
ASSETS=(ROOT/'../../assets/pdf_conversion_v6').resolve()
spec=importlib.util.spec_from_file_location('verify_v6',ROOT/'verify_bundle.py')
m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m)
RECEIPT=json.loads((ROOT/'expected-assets.json').read_text())
class PackageAssets(unittest.TestCase):
    def package(self, path, apk=False, mode='ok'):
        prefix=('assets/flutter_assets/' if apk else 'data/flutter_assets/')+'assets/pdf_conversion_v6/'
        with zipfile.ZipFile(path,'w',zipfile.ZIP_DEFLATED,compresslevel=6) as z:
            for name in RECEIPT['assets']:
                raw=(ASSETS/name).read_bytes()
                if name=='ocr-v1/eng.traineddata.gz':
                    if mode=='missing':continue
                    if mode=='tampered':raw=bytes([raw[0]^1])+raw[1:]
                z.writestr(prefix+name,raw)
            if mode=='duplicate':z.writestr(prefix+'NOTICE.txt',(ASSETS/'NOTICE.txt').read_bytes())
            if mode=='extra':z.writestr(prefix+'unapproved.js',b'bad')
        return path
    def test_good_zip_and_apk(self):
        with tempfile.TemporaryDirectory() as d:
            d=Path(d);out={}
            for apk in (False,True):
                target=self.package(d/('proof.apk' if apk else 'proof.zip'),apk=apk)
                result=m.verify(target,apk)
                self.assertEqual(result['rawBytes'],RECEIPT['rawBytes'])
                self.assertEqual(result['count'],len(RECEIPT['assets']))
                out['apk_layout' if apk else 'windows_layout']=result
            (ROOT/'tests'/'package-size-proof.json').write_text(json.dumps({'kind':'synthetic archive layout, not native APK or EXE','results':out},indent=2)+'\n')
    def test_mutation_rejected(self):
        with tempfile.TemporaryDirectory() as d:
            d=Path(d)
            for mode in ('missing','tampered','duplicate','extra'):
                for apk in (False,True):
                    with self.subTest(mode=mode,apk=apk):
                        target=self.package(d/(mode+('.apk' if apk else '.zip')),apk,mode)
                        with self.assertRaises(ValueError):m.verify(target,apk)
if __name__=='__main__':unittest.main(verbosity=2)
