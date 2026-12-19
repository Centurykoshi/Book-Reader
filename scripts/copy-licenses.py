import json,pathlib,re,shutil,sys
source=pathlib.Path(sys.argv[1])
output=pathlib.Path(sys.argv[2])
lock=json.loads((source/'package-lock.json').read_text())
rows=['Book Reader third-party notices','See each linked file for full, unmodified license and notice text.', 'Includes upstream format parsers and their npm dependencies; some are build-only or not used at runtime.','']
miss=[]
for rel,meta in sorted(lock['packages'].items()):
 if not rel.startswith('node_modules/'):continue
 folder=source/rel
 if not folder.is_dir() or not (folder/'package.json').is_file():continue
 pkg=json.loads((folder/'package.json').read_text())
 name=pkg.get('name',folder.name); license=pkg.get('license','See license file')
 slug=rel.replace('node_modules/','').replace('/','_').replace('@','')
 files=[p for p in folder.iterdir() if p.is_file() and re.match(r'^(license|copying|notice|thirdpartynotices|third_party_notices)',p.name,re.I)]
 if name=='pdfjs-dist':
  files.extend(p for d in ('cmaps','iccs','standard_fonts','wasm') for p in (folder/d).glob('LICENSE*') if p.is_file())
 if not files and name=='@esbuild/linux-x64': files=[source/'node_modules/esbuild/LICENSE.md']
 if not files and name=='@napi-rs/canvas-linux-x64-gnu': files=[source/'node_modules/@napi-rs/canvas/LICENSE']
 if not files and name=='isarray': files=[folder/'README.md']
 if not files:
  miss.append((name,license)); continue
 target=output/'licenses'/slug
 target.mkdir(parents=True,exist_ok=True)
 rows.append(name+' '+str(pkg.get('version',''))+' ('+str(license)+')')
 for p in files:
  safe=re.sub(r'[^A-Za-z0-9_.-]','_',str(p.relative_to(folder) if p.is_relative_to(folder) else p.name))
  shutil.copyfile(p,target/safe)
  rows.append('  licenses/'+slug+'/'+safe)
if miss:
 raise SystemExit('Missing original license texts: '+repr(miss))
rows.extend(['','Foliate.js binaries also incorporate zip.js and fflate; their upstream notices are included above.'])
(output/'THIRD-PARTY-NOTICES.txt').write_text('\n'.join(rows)+'\n', encoding='utf-8')
print('License inventory:',len(rows),'lines')
