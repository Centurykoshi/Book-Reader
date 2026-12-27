"""Verify actual packaged converter/EPUB asset bytes on both targets."""
import argparse,hashlib,zipfile
from pathlib import Path
EXPECTED={
 'assets/pdf_conversion/converter.html':'397f6c9b7fe46ef24f81c7697ef25d69b8d0dec74d33145dfb2462cd167e93e3',
 'assets/epub/reader.html':'7fbed626717e95de5e39bf0b557fc2867e5d2f089f0f9272d9f74f5bb6af121e',
}
if __name__=='__main__':
 parser=argparse.ArgumentParser();parser.add_argument('package',type=Path);parser.add_argument('--android',action='store_true');args=parser.parse_args()
 prefix='assets/flutter_assets/' if args.android else 'data/flutter_assets/'
 with zipfile.ZipFile(args.package) as z:
  for path,digest in EXPECTED.items():
   data=z.read(prefix+path)
   if hashlib.sha256(data).hexdigest()!=digest:raise ValueError('Wrong packaged reader asset '+path)
   print('Exact packaged '+path+' '+digest)
