"""Fixture-only tests of verifier. They do not claim a native conversion occurred."""
from pathlib import Path
import hashlib, json,struct,tempfile,time,unittest,zipfile
from verify_conversion_smoke import verify,verify_reader_ready,RAW,REV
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
    def test_native_reader_ready_strict_fresh_identity_and_boolean(self):
        with tempfile.TemporaryDirectory() as d:
            root=Path(d);start=int(time.time()*1000)
            f,book,epub,r,m=self.prepare(root)
            meta=verify(root,f,start)
            marker=r.with_name(f'{RAW}-{REV}.reader-ready.json')
            with self.assertRaisesRegex(ValueError,'Missing'):verify_reader_ready(root,meta,start)
            rec={'schema':1,'sourceId':RAW,'revision':REV,'epubBytes':m['bytes'],'epubSha256':m['sha256'],
                 'firstPosition':True,'fixtureTextVisible':True,'createdAtMs':start}
            marker.write_text(json.dumps(rec))
            self.assertTrue(verify_reader_ready(root,meta,start)['verifiedSyntheticVisibleText'])
            for key,bad in [('epubSha256','bad'),('fixtureTextVisible',False),('firstPosition',1),('createdAtMs',start-60000)]:
                marker.write_text(json.dumps({**rec,key:bad}))
                with self.assertRaises(ValueError):verify_reader_ready(root,meta,start)
            marker.write_text(json.dumps({**rec,'unexpected':'text'}))
            with self.assertRaises(ValueError):verify_reader_ready(root,meta,start)
if __name__=='__main__':unittest.main()
