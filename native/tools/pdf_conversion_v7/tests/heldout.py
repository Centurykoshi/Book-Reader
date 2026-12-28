from pathlib import Path
source=Path(__file__).with_name('generate.py').read_text()
exec(source[:source.index('manifest=[]')])
D=Path(__file__).parent/'holdout';D.mkdir(exist_ok=True)
truth=[
 ["The library opened shortly before sunrise, and Nora counted every chair.", "The old catalogue described a painting in room 4, beside the eastern door.", "“The date is wrong,” she said. “We should read the second receipt.”", "The envelope contained a sketch of a narrow bridge and an empty courtyard."],
 ["A little later, the caretaker returned with three handwritten lists.", "Two entries were crossed out, but the remaining words were perfectly clear.", "It was 11:43 a.m. when they set the papers in chronological order.", "They agreed to preserve the details, even when the conclusion was uncertain."]
]
# Use 9 lines with naturally varying wide gaps as stress against gutter veto.
def justified():
 im=Image.new('L',(W,H),248);d=ImageDraw.Draw(im);f=font('DejaVuSerif.ttf',25);y=140
 for group in truth:
  for line in group:
   words=line.split()
   widths=[d.textlength(w,font=f) for w in words]
   gap=(1040-sum(widths))/(len(words)-1);x=80
   for w,width in zip(words,widths):d.text((int(x),y),w,font=f,fill=20);x+=width+gap
   y+=44
  y+=26
 return im
manifest=[]
def add(name,im,para,eligible):
 f=D/(name+'.png');im.save(f);processed,guard,angle,gain,ms=prep(im)
 processed.save(D/(name+'.prep.png'));guard.save(D/(name+'.guard.png'))
 manifest.append({'name':name,'truth':'\n\n'.join(' '.join(p) if isinstance(p,list) else p for p in para),'eligible':eligible,'expectedParagraphs':len(para),'deskewDegrees':angle,'projectionGain':round(gain,3),'prepMs':round(ms,1)})
add('hold-justified',justified(),truth,True)
add('hold-clean',prose(truth,size=24),truth,True)
add('hold-skew',noise(skew(prose(truth,size=24,ink=38,paper=240),5),7),truth,True)
add('hold-faded',uneven(prose(truth,size=24,ink=145,paper=220),43),truth,True)
im,col=columns();add('hold-columns-skew',skew(im,-2.8),col,False)
im=prose(truth,size=24).convert('RGB');d=ImageDraw.Draw(im)
# Entire pale image is a diagram, not meaningful prose; original must survive.
for k in range(7):
 d.rectangle((175+k*22,735+k*20,1020-k*25,1450-k*21),outline=(145+k*8,155+k*8,160+k*8),width=4)
d.ellipse((400,920,850,1250),fill=(197,202,205))
add('hold-diagram',im,truth,False)
im=Image.new('L',(W,H),247);d=ImageDraw.Draw(im);f=font('DejaVuSans.ttf',25)
for row in range(7):
 for col in range(3):
  x=95+col*365;y=150+row*68
  d.rectangle((x-9,y-8,x+350,y+52),outline=80,width=2);d.text((x+6,y+8),['Notebook number','Recorded date','Witness account'][col]+str(row),font=f,fill=29)
add('hold-table',im,[],False)
(D/'manifest.json').write_text(json.dumps(manifest,indent=2,ensure_ascii=False)+'\n')
print('holdouts',len(manifest))
