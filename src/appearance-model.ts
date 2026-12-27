import {z} from 'zod';

export const builtInThemeNames=['light','dark','sepia','rose','slate'] as const;
export const appearanceFonts={
  default:{label:'Default',preview:'Georgia, "Times New Roman", serif',family:''},
  georgia:{label:'Georgia',preview:'Georgia, "Times New Roman", serif',family:'Georgia, "Times New Roman", serif'},
  sans:{label:'Sans',preview:'system-ui, sans-serif',family:'system-ui, sans-serif'},
  mono:{label:'Mono',preview:'ui-monospace, Consolas, monospace',family:'ui-monospace, Consolas, monospace'},
} as const;

const color=z.string().regex(/^#[a-f0-9]{6}$/);
const presetId=z.string().regex(/^custom-[a-f0-9-]{10,36}$/);
export const appearancePreset=z.object({
  id:presetId,name:z.string().trim().min(1).max(40),base:z.enum(builtInThemeNames),
  paper:color,text:color,font:z.enum(['default','georgia','sans','mono']),
  size:z.number().int().min(14).max(32),
  spacing:z.number().min(1.3).max(2.4),
  measure:z.number().int().min(38).max(90),
  // Optional v1 extensions: old profiles parse byte-for-byte as before.
  fontFamily:z.string().trim().min(1).max(80).regex(/^[\p{L}\p{M}\p{N} ._-]+$/u).optional(),
  margin:z.number().int().min(0).max(48).optional(),
  letterSpacing:z.number().min(-.03).max(.16).optional(),
  wordSpacing:z.number().min(0).max(.4).optional(),
  paragraphSpacing:z.number().min(0).max(2).optional(),
  alignment:z.enum(['start','center','justify']).optional()
});
export const appearanceProfile=z.object({
  version:z.literal(1),
  selected:z.union([z.enum(builtInThemeNames),presetId]),
  presets:z.array(appearancePreset).max(16),
  highlightColor:color.optional(),
  customHighlightColor:color.optional()
}).refine(profile=>{
  const ids=new Set(profile.presets.map(p=>p.id));
  return ids.size===profile.presets.length&&
    (profile.selected.startsWith('custom-')?ids.has(profile.selected):true);
});
export type AppearancePreset=z.infer<typeof appearancePreset>;
export type AppearanceProfile=z.infer<typeof appearanceProfile>;
export type FontName=AppearancePreset['font'];
export const maxAppearanceBytes=14_000;
export function appearanceFamily(layout:Pick<AppearancePreset,'font'|'fontFamily'>,preview=false){
  const named=layout.fontFamily;
  if(named&&/^[\p{L}\p{M}\p{N} ._-]{1,80}$/u.test(named))return '"'+named+'", '+(appearanceFonts[layout.font].family||appearanceFonts.default.preview);
  return preview?appearanceFonts[layout.font].preview:appearanceFonts[layout.font].family;
}
export const availableFontFamilies=[
  'Arial','Arial Nova','Arial Rounded MT Bold','Aptos','Aptos Display','Aptos Narrow','Bahnschrift','Baskerville','Book Antiqua','Bookman Old Style','Calibri','Cambria','Candara','Century Gothic','Charter','Comic Sans MS','Consolas','Constantia','Corbel','Courier New','DejaVu Sans','DejaVu Serif','Didot','Franklin Gothic Medium','Garamond','Geneva','Georgia','Gill Sans','Helvetica','Helvetica Neue','Hoefler Text','IBM Plex Mono','IBM Plex Serif','Inter','Lucida Bright','Lucida Console','Lucida Grande','Lucida Sans Unicode','Menlo','Microsoft Sans Serif','Nirmala UI','Noto Sans','Noto Serif','Palatino','Palatino Linotype','Roboto','Roboto Slab','Segoe UI','Sitka Text','Tahoma','Times New Roman','Trebuchet MS','Verdana'
] as const;

export function cleanColor(input:string){
  const value=input.trim().toLowerCase().replace(/^#/,'');
  if(/^[a-f0-9]{6}$/.test(value))return '#'+value;
  if(/^[a-f0-9]{3}$/.test(value))return '#'+[...value].map(v=>v+v).join('');
}
function luminance(hex:string){
  const channels=[1,3,5].map(i=>parseInt(hex.slice(i,i+2),16)/255)
    .map(channel=>channel<=.04045?channel/12.92:((channel+.055)/1.055)**2.4);
  return channels[0]*.2126+channels[1]*.7152+channels[2]*.0722;
}
export function contrast(paper:string,text:string){
  const light=luminance(paper),dark=luminance(text);
  return (Math.max(light,dark)+.05)/(Math.min(light,dark)+.05);
}
export const bestText=(paper:string)=>contrast(paper,'#000000')>=contrast(paper,'#ffffff')?'#000000':'#ffffff';
