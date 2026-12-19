"""Generate versioned gzip prefix shards from the original unmodified datasets.
Requirements: Princeton WordNet-3.0.tar.gz and FreeDict eng-hin 1.6 original TEI + GPL copy."""
import collections,gzip,json,pathlib,re,sys,tarfile,xml.etree.ElementTree as ET
src=pathlib.Path(sys.argv[1]);out=pathlib.Path(sys.argv[2])
out.mkdir(parents=True,exist_ok=True)
meta={"version":"wn30-fd16-r1","packs":{}}
norm=lambda s:s.strip().lower().replace('_',' ')
def front(s): return s[0] if s and re.fullmatch('[a-z]',s[0]) else '_'
def produce(name, groups):
 p=out/name;p.mkdir(exist_ok=True);listings={}
 for key,data in sorted(groups.items()):
  raw=json.dumps(data,ensure_ascii=False,separators=(',',':')).encode()
  path=p/(key+'.json.gz');path.write_bytes(gzip.compress(raw,mtime=0))
  listings[key]={'url':'/dictionary/'+name+'/'+path.name,'bytes':path.stat().st_size}
 meta["packs"][name]=listings
def wordnet():
 archive=tarfile.open(src/'WordNet-3.0.tar.gz','r:gz')
 members={pathlib.PurePosixPath(x.name).name:x for x in archive if x.isfile() and '/dict/' in x.name}
 license_member=next((x for x in archive.getmembers() if x.name.endswith('/LICENSE') and x.name.count('/')==1),None)
 if license_member:
  (out/'WordNet-3.0-LICENSE.txt').write_bytes(archive.extractfile(license_member).read())
 else:
  raw=archive.extractfile(members['data.noun']).read().decode('ascii',errors='replace')
  text='\n'.join(re.sub(r'^ +\d+ ?', '',x).rstrip() for x in raw.splitlines()[:29])+'\n'
  (out/'WordNet-3.0-LICENSE.txt').write_text(text)
 groups={}
 lemmas=set()
 def group(key):
  return groups.setdefault(front(key),{'e':{},'x':{},'s':[]})
 for pos in ('noun','verb','adj','adv'):
  synsets={}
  for raw in archive.extractfile(members['data.'+pos]):
   if not (raw[:1].isdigit() and b' | ' in raw):continue
   rec,gloss=raw.decode('ascii',errors='replace').split(' | ',1)
   v=rec.split(); gloss=gloss.strip()
   count=int(v[3],16); words=list(dict.fromkeys(w.replace('_',' ') for w in v[4:4+2*count:2]))
   first=gloss.split('; "',1)[0].strip()
   if first: synsets[v[0]]=[pos,first,words]
  seen=collections.defaultdict(dict)
  for raw in archive.extractfile(members['index.'+pos]):
   if raw[:1]==b' ':continue
   v=raw.decode('ascii',errors='replace').split()
   if len(v)<6:continue
   key=norm(v[0]); k=front(key); g=group(key)
   for offset in v[6+int(v[3]):]:
    if offset not in synsets:continue
    if offset not in seen[k]:
     seen[k][offset]=len(g['s'])
     g['s'].append(synsets[offset])
    g['e'].setdefault(key,[]).append(seen[k][offset])
    lemmas.add(key)
  if (pos+'.exc') in members:
   for raw in archive.extractfile(members[pos+'.exc']):
    v=raw.decode('ascii',errors='replace').split()
    if len(v)>1:
     key=norm(v[0]); d=group(key)['x'].setdefault(key,[])
     d.extend(norm(x) for x in v[1:] if norm(x) not in d)
 produce('english',groups);return len(lemmas)
def freedict():
 p=src/'eng-hin.tei'
 tree=ET.parse(p); ns={'t':'http://www.tei-c.org/ns/1.0'}
 entries={};by=collections.defaultdict(dict)
 for entry in tree.findall('.//t:entry',ns):
  fo=entry.find('t:form/t:orth',ns)
  if fo is None or not fo.text:continue
  word=norm(fo.text)
  if not re.fullmatch("[a-z][a-z' -]{0,39}",word):continue
  meanings=entries.setdefault(word,[])
  for q in entry.findall(".//t:cit[@type='trans']/t:quote",ns):
   # Retain Hindi characters and reject noisy uncertain, Romanized or broken rows.
   value=' '.join(''.join(q.itertext()).split())
   if not re.search('[अ-ह]',value) or not re.fullmatch(r'[\u0900-\u0963\u0966-\u097f ,;/।–—-]{2,72}',value):continue
   for v in re.split('[,;/।]',value):
    v=v.strip()
    if v and v not in meanings and len(meanings)<8:meanings.append(v)
 for word,meaning in entries.items():
  if meaning:by[front(word)][word]=meaning
 produce('hindi',by)
 shutil=__import__('shutil')
 shutil.copyfile(src/'freedict-COPYING',out/'FreeDict-en-hi-GPL-2.0-or-later.txt')
 (out/'FreeDict-en-hi-source.tei.gz').write_bytes(gzip.compress(p.read_bytes(),mtime=0))
 return sum(map(len,by.values())),{w:entries.get(w) for w in ('bank','read','run','luminous','river','liberty','posterity')}
en=wordnet();hi,sample=freedict()
meta['englishEntries']=en;meta['hindiEntries']=hi
(out/'manifest.json').write_text(json.dumps(meta,separators=(',',':')))
print('English headwords:',en,'Hindi verified-format rows:',hi,'Sample Hindi:',sample)
print('Download bytes:',{key:sum(x['bytes'] for x in listing.values()) for key,listing in meta['packs'].items()})
