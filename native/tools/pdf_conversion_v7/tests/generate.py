"""Synthetic, independently authored OCR quality set; no private/copyright books."""
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont, ImageFilter, ImageOps
import numpy as np, json, hashlib, time
D=Path(__file__).parent/'fixtures';D.mkdir(parents=True,exist_ok=True)
W,H=1200,1600
F=Path('/usr/share/fonts/truetype/dejavu')
def font(name,n):return ImageFont.truetype(str(F/name),n)
paras=[
 ["In the quiet workshop, Mara marked the first page with blue ink.",
  "The clock read 7:35, but her notes listed three different times.",
  "“Keep the original,” she said, “and compare every detail.”",
  "A faint line, scarcely visible, crossed the lower left margin.",
 ],
 ["The numbered boxes held 12 brass keys, two receipts, and a map.",
  "No one could explain why the smallest key bore the letter Q.",
  "She wrote a careful conclusion: the evidence was incomplete.",
  "After lunch, the two readers returned to their separate desks."]
]
alt=[
 ["The garden gate opened at dawn; rain softened the dusty stones.",
  "At 8:17 a.m., Leon counted 46 seeds and numbered each envelope.",
  "“We won’t hurry,” he said. “A small error can change everything.”",
  "His handwritten list included a blue scarf and a copper coin."],
 ["When the afternoon light shifted, the old paper looked yellow.",
  "The photograph did not explain where the missing frame belonged.",
  "He saved the measurements, checked the date, and wrote a question.",
  "The final note read: return tomorrow, before the shop closes."]
]
rng=np.random.default_rng(61228)
def prose(content=paras,style='serif',size=32, ink=26, paper=246):
 im=Image.new('L',(W,H),paper);d=ImageDraw.Draw(im)
 y=150
 for k,paragraph in enumerate(content):
  for j,line in enumerate(paragraph):
   fam='DejaVuSerif.ttf' if style=='serif' else 'DejaVuSans.ttf'
   if style=='mixed':fam=['DejaVuSerif.ttf','DejaVuSans.ttf','DejaVuSerif-Italic.ttf','DejaVuSerif-Bold.ttf'][j%4]
   d.text((110+(24 if k and j==0 else 0),y),line,font=font(fam,size),fill=ink)
   y+=int(size*1.55)
  y+=int(size*0.8)
 return im
def noise(im,sigma=9):
 a=np.asarray(im,dtype=np.float32);return Image.fromarray(np.clip(a+rng.normal(0,sigma,a.shape),0,255).astype('uint8'))
def uneven(im,strength=72):
 a=np.asarray(im,dtype=np.float32);xx=np.linspace(-1,1,W)[None,:];yy=np.linspace(-1,1,H)[:,None]
 shadow=strength*(.5+.4*xx+.1*np.sin(yy*3))
 return Image.fromarray(np.clip(a-shadow,0,255).astype('uint8'))
def skew(im,ang):return im.rotate(ang,resample=Image.Resampling.BICUBIC,fillcolor=245)
def lowres(im,f):return im.resize((int(W*f),int(H*f)),Image.Resampling.BILINEAR).resize((W,H),Image.Resampling.BILINEAR)
def jpeg(im,q):import io;f=io.BytesIO();im.save(f,format='JPEG',quality=q);return Image.open(f).convert('L')
def columns():
 im=Image.new('L',(W,H),248);d=ImageDraw.Draw(im);f=font('DejaVuSerif.ttf',22)
 c1=['The first column describes the route.','A small bridge led past the river.','Three people waited at the station.','They carried notes and folded maps.','No report listed the exact address.','The river rose before the evening.']
 c2=['The second column describes the facts.','A sealed box lay beside the lamp.','The records were not in agreement.','A witness remembered the rain.','The notebook was carefully dated.','The room remained quiet all day.']
 for k,lines in enumerate([c1,c2]):
  for j,line in enumerate(lines):d.text((70+k*570,130+j*42),line,font=f,fill=20)
 return im,[' '.join(c1),' '.join(c2)]
def artwork(im):
 im=im.convert('RGB');d=ImageDraw.Draw(im)
 d.rectangle((190,780,1000,1410),fill=(36,72,110));d.ellipse((390,900,840,1310),fill=(223,177,66))
 return im
def faint_art(im):
 im=im.convert('RGB');d=ImageDraw.Draw(im)
 d.rectangle((200,905,980,1380),fill=(195,205,208))
 d.line((210,920,965,1360),fill=(105,133,150),width=18);d.ellipse((500,1000,740,1260),outline=(120,145,170),width=14)
 return im
def prep(im):
 # Try bounded whole-page deskew & contrast enhancement. Never crop.
 t=time.perf_counter();orig=im.convert('L')
 sample=orig.resize((600,800),Image.Resampling.BILINEAR)
 arr=np.asarray(sample)
 threshold=max(40,min(190,np.percentile(arr,92)-45))
 mask=Image.fromarray((arr<threshold).astype('uint8')*255)
 def score(angle):
  a=np.asarray(mask.rotate(angle,resample=Image.Resampling.NEAREST,fillcolor=0),dtype=np.float32)/255
  proj=a.sum(1);return float(np.sum(np.diff(proj)**2))
 base=score(0);candidates=[i*.5 for i in range(-12,13)]
 best=max(candidates,key=score);gain=score(best)/(base+1e-6)
 if abs(best)<.75 or gain<1.18:best=0
 deskewed=orig.rotate(best,resample=Image.Resampling.BICUBIC,fillcolor=int(np.percentile(np.asarray(orig),90))) if best else orig
 # Reduce uneven illumination via slowly varying blurred background. Keep
 # original deskewed raster as an independent coverage guard.
 arr=np.asarray(deskewed,dtype=np.float32)
 background=np.asarray(deskewed.filter(ImageFilter.GaussianBlur(radius=40)),dtype=np.float32)
 normalized=np.clip(arr*238/np.maximum(background,35),0,255).astype('uint8')
 processed=ImageOps.autocontrast(Image.fromarray(normalized),cutoff=(0.4,0.5)).filter(ImageFilter.UnsharpMask(radius=1.0,percent=110,threshold=3))
 return processed,deskewed,best,gain,(time.perf_counter()-t)*1000
manifest=[]
def add(name,im,truth,eligible,desc):
 path=D/(name+'.png');im.save(path)
 processed,guard,angle,gain,ms=prep(im)
 processed.save(D/(name+'.prep.png'));guard.save(D/(name+'.guard.png'))
 manifest.append({'name':name,'truth':'\n\n'.join(' '.join(p) if isinstance(p,list) else p for p in truth),'eligible':eligible,'expectedParagraphs':len(truth),'description':desc,'fixtureSha256':hashlib.sha256(path.read_bytes()).hexdigest(),'deskewDegrees':angle,'projectionGain':round(gain,3),'prepMs':round(ms,1)})
add('clean-serif',prose(paras),paras,True,'clean book serif')
add('clean-sans',prose(alt,style='sans'),alt,True,'clean sans text with punctuation')
add('mixed-fonts',prose(paras,style='mixed',size=30),paras,True,'serif/sans/italic/bold lines')
add('small-text',prose(alt,size=21),alt,True,'small printed type')
add('skew-3',skew(prose(paras),3.2),paras,True,'3.2 degree scan rotation')
add('skew-noise',noise(skew(prose(alt,size=27),-4.0),12),alt,True,'-4 degree scan with grayscale noise')
add('faint-ink',uneven(prose(paras,ink=141,paper=224),58),paras,True,'faded text and uneven illumination')
add('blur-compression',jpeg(lowres(prose(alt,size=25),.42).filter(ImageFilter.GaussianBlur(.75)),36),alt,True,'low resolution blur and JPEG artifacts')
add('heavy-grain',noise(prose(paras,size=30,ink=48,paper=218),22),paras,True,'heavy gray noise')
im,col=columns();add('columns',im,col,False,'two columns must stay original if layout unsupported')
add('text-art',artwork(prose(alt)),alt,False,'large color illustration plus prose')
add('faint-art',faint_art(prose(paras)),paras,False,'pale illustration plus prose')
add('art-only',artwork(Image.new('L',(W,H),248)),[],False,'art without readable text')
(D/'manifest.json').write_text(json.dumps(manifest,indent=2,ensure_ascii=False)+'\n')
print('generated',len(manifest),'synthetic pages with raw/preprocessed/guard images')
