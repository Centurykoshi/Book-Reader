"""Fixture-only tests of verifier. They do not claim a native conversion occurred."""
from pathlib import Path
import hashlib, json,struct,tempfile,time,unittest,zipfile
from verify_conversion_smoke import verify,RAW,REV
class Verification(unittest.TestCase):
    def prepare(self,root):
        f=Path(__file__).resolve().parents[2]/'test/fixtures/reflow/prose.pdf'
        book=root/'books'/f'{RAW}.pdf';book.parent.mkdir()
        book.write_bytes(f.read_bytes())
        cache=root/'guest-conversion/derived-pdf-v1';cache.mkdir(parents=True)
        stem=f'{RAW}-{REV}'
        epub=cache/f'{stem}.epub'
        with zipfile.ZipFile(epub,'w') as z:
            z.writestr('mimetype',b'application/epub+zip',compress_type=zipfile.ZIP_STORED)
            z.writestr('META-INF/container.xml','<container><rootfiles><rootfile full-path="EPUB/content.opf"/></rootfiles></container>')
            z.writestr('EPUB/content.opf','<package><spine><itemref idref="s"/></spine></package>')
            z.writestr('EPUB/chapter.xhtml','<html><body>The small luminous window faces the garden. The painter opens a notebook.</body></html>')
        web='pdf-epub-v1:'+hashlib.sha256(struct.pack('>Q',book.stat().st_size)+hashlib.sha256(book.read_bytes()).digest()).hexdigest()
        meta={'sourceId':RAW,'webId':web,'revision':REV,'pages':1,'fixed':0,'bytes':epub.stat().st_size,
              'sha256':hashlib.sha256(epub.read_bytes()).hexdigest()}
        receipt=cache/f'{stem}.json';receipt.write_text(json.dumps(meta))
        return f,book,epub,receipt,meta
    def test_validate_unit_fixture_and_tampered_epub(self):
        with tempfile.TemporaryDirectory() as d:
            root=Path(d);start=int(time.time()*1000)
            f,book,epub,r,m=self.prepare(root)
            self.assertTrue(verify(root,f,start)['verifiedFixtureText'])
            epub.write_bytes(epub.read_bytes()+b'changed')
            with self.assertRaisesRegex(ValueError,'bytes or actual SHA'):verify(root,f,start)
    def test_wrong_recipe_id_or_old_receipt_rejected(self):
        with tempfile.TemporaryDirectory() as d:
            root=Path(d);start=int(time.time()*1000)
            f,book,epub,r,m=self.prepare(root)
            with self.assertRaisesRegex(ValueError,'not written by fresh'):verify(root,f,start+60000)
            m['webId']='wrong';r.write_text(json.dumps(m))
            with self.assertRaisesRegex(ValueError,'identity/web recipe/revision'):verify(root,f,start)
    def test_wrong_raw_hash_rejected(self):
        with tempfile.TemporaryDirectory() as d:
            root=Path(d);start=int(time.time()*1000)
            f,book,epub,r,m=self.prepare(root)
            book.write_bytes(b'not the original')
            with self.assertRaisesRegex(ValueError,'Saved raw PDF differs'):verify(root,f,start)
if __name__=='__main__':unittest.main()
