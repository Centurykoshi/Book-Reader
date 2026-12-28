import io, json, hashlib, argparse
from pathlib import Path
import fitz
from PIL import Image, ImageDraw, __version__ as pillow_version
parser=argparse.ArgumentParser(description='Generate only self-authored deterministic hybrid proof fixtures.')
parser.add_argument('output', type=Path)
args=parser.parse_args()
root=args.output.resolve()
root.mkdir(parents=True,exist_ok=True)
if fitz.VersionBind!='1.26.6' or fitz.VersionFitz!='1.26.11' or pillow_version!='13.0.0':
 raise RuntimeError('Use pinned PyMuPDF 1.26.6 (MuPDF 1.26.11) and Pillow 13.0.0')

# Entirely self-authored type specimen plus decorative, non-encoded mark.
art=Image.new('RGB',(180,180),'white');dr=ImageDraw.Draw(art)
for y in range(17):
 for x in range(17):
  if (x*13+y*7+x*y*3)%7<3:dr.rectangle((5+x*10,5+y*10,14+x*10,14+y*10),fill='#222222')
for x,y in [(5,5),(115,5),(5,115)]:
 dr.rectangle((x,y,x+60,y+60),fill='black');dr.rectangle((x+10,y+10,x+50,y+50),fill='white');dr.rectangle((x+20,y+20,x+40,y+40),fill='black')
b=io.BytesIO();art.save(b,format='PNG');decor=b.getvalue()
def prose(page,footer=False):
 page.insert_text((71,72),'Chapter One: A quiet garden',fontname='tibo',fontsize=22)
 lines=[
 'The gardener opens the small notebook before the morning light.',
 'A wooden bench waits beside the quiet path and the stone wall.',
 'The weather changes slowly, but each morning reveals a detail.',
 'Leaves cast different shadows as the sun moves over the garden.',
 'The sketch records ordinary objects and the colors around them.',
 'The painter notices how the light falls across the open window.',
 'A second paragraph records the shape and color of familiar trees.',
 'The book will preserve these small observations for another day.',
 'Small changes can reveal a quiet story when the reader looks closely.',
 'The final line is a reminder to leave some time for observation.']
 for i,s in enumerate(lines):
  page.insert_text((72+(14 if i in (0,6) else 0),116+i*19+(14 if i>=6 else 0)),s,fontname='tiro',fontsize=12)
 if footer:
  page.insert_image(fitz.Rect(481,682,533,734),stream=decor)
  page.insert_text((72,729),'Field notebook — source mark',fontname='tibo',fontsize=9)
def contents(page):
 page.insert_text((72,72),'Contents',fontname='tibo',fontsize=22)
 for i,(title,n) in enumerate([('Chapter One: A quiet garden','1'),('Chapter Two: A different morning','12'),('Chapter Three: The stone wall','24'),('Chapter Four: A return to the path','37')]):
  page.insert_text((72,118+i*25),title+' ........................................ '+n,fontname='tiro',fontsize=13)
 page.insert_image(fitz.Rect(481,682,533,734),stream=decor)
doc=fitz.open()
for footer in [False,True]:prose(doc.new_page(width=612,height=792),footer)
contents(doc.new_page(width=612,height=792))
for i in [0,1]:
 image=doc[i].get_pixmap(matrix=fitz.Matrix(2,2),alpha=False)
 page=doc.new_page(width=612,height=792);page.insert_image(page.rect,stream=image.tobytes('png'))
out=root/'authored-readable-and-footer.pdf';doc.save(out,garbage=4,deflate=True,no_new_id=True)
data=out.read_bytes(); print(json.dumps({'fixture':out.name,'bytes':len(data),'sha256':hashlib.sha256(data).hexdigest(),'pages':['digital prose control','digital prose+small decorative raster footer','digital contents+small footer','raster-only scan control','raster scan prose+footer'],'rights':'self-authored'}))

if len(data)!=161869 or hashlib.sha256(data).hexdigest()!='b6ff3605fac0fcf4888a723f482aacf8e381cb5726c12084d796527835d83df4':
 raise RuntimeError('Unexpected 5-page fixture bytes; do not use unknown synthetic source in gated host proof.')
source=fitz.open(out)
many=fitz.open()
for i in range(31):
 n=2 if i%10==9 else 1
 many.insert_pdf(source,from_page=n,to_page=n)
out31=root/'authored-hybrid31.pdf'
many.save(out31,garbage=4,deflate=True,no_new_id=True)
raw31=out31.read_bytes()
if len(raw31)!=14747 or hashlib.sha256(raw31).hexdigest()!='aa5bd524b40d4ad7e1e7ead5b9352f81b765f316f9b2c48bfa2ba41990187800':
 raise RuntimeError('Unexpected 31-page fixture bytes; do not use unknown synthetic source in gated host proof.')
print(json.dumps({'fixture':out31.name,'bytes':len(raw31),'sha256':hashlib.sha256(raw31).hexdigest(),'pages':31,'rights':'self-authored'}))
