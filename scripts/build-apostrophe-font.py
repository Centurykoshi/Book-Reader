from fontTools.fontBuilder import FontBuilder
from fontTools.pens.ttGlyphPen import TTGlyphPen
import base64,io,json
def make(ital):
 f=FontBuilder(1000,isTTF=True)
 f.setupGlyphOrder(['.notdef','quoteright'])
 f.setupCharacterMap({0x2019:'quoteright'})
 def glyph(pts=None):
  p=TTGlyphPen(None)
  d=lambda x,y:(x+ (round((y-535)*.18) if ital else 0),y)
  if pts:
   p.moveTo(d(89,535))
   p.qCurveTo(d(154,566),d(161,622))
   p.qCurveTo(d(143,612),d(129,613))
   p.qCurveTo(d(63,614),d(60,676))
   p.qCurveTo(d(58,740),d(121,747))
   p.qCurveTo(d(195,754),d(207,675))
   p.qCurveTo(d(216,581),d(105,510))
   p.closePath()
  return p.glyph()
 f.setupGlyf({'.notdef':glyph(),'quoteright':glyph(True)})
 f.setupHorizontalMetrics({'.notdef':(0,0),'quoteright':(266,59)})
 f.setupHorizontalHeader(ascent=950,descent=-250)
 f.setupNameTable({'familyName':'Luma Narrow Apostrophe','styleName':'Italic' if ital else 'Regular','fullName':'Luma Narrow Apostrophe '+('Italic' if ital else 'Regular'),'psName':'LumaNarrowApostrophe-'+('Italic' if ital else 'Regular')})
 f.setupOS2(sTypoAscender=800,sTypoDescender=-200,usWinAscent=1000,usWinDescent=250,fsSelection=1 if ital else 64)
 f.setupPost(italicAngle=-11 if ital else 0)
 f.font.flavor='woff'
 stream=io.BytesIO();f.save(stream)
 return base64.b64encode(stream.getvalue()).decode()
print(json.dumps({'normal':make(False),'italic':make(True)}))
