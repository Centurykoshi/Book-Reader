"""Verify actual packaged converter/EPUB asset bytes on both targets."""
import argparse,hashlib,zipfile
from pathlib import Path
EXPECTED={
 'assets/pdf_conversion/converter.html':'7c36430209e3fbd74c76f16a3f8ada2134b88a04f0fb6d0395c8d4af4911744b',
 'assets/epub/reader.html':'cf8c961c738dd54ad01ce8defd83c3f3030a482c6a355db20bdfdbf89943370a',
}
if __name__=='__main__':
 parser=argparse.ArgumentParser();parser.add_argument('package',type=Path);parser.add_argument('--android',action='store_true');args=parser.parse_args()
 prefix='assets/flutter_assets/' if args.android else 'data/flutter_assets/'
 with zipfile.ZipFile(args.package) as z:
  for path,digest in EXPECTED.items():
   data=z.read(prefix+path)
   if hashlib.sha256(data).hexdigest()!=digest:raise ValueError('Wrong packaged reader asset '+path)
   print('Exact packaged '+path+' '+digest)
