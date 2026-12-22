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
  measure:z.number().int().min(38).max(90)
});
export const appearanceProfile=z.object({
  version:z.literal(1),
  selected:z.union([z.enum(builtInThemeNames),presetId]),
  presets:z.array(appearancePreset).max(16)
}).refine(profile=>{
  const ids=new Set(profile.presets.map(p=>p.id));
  return ids.size===profile.presets.length&&
    (profile.selected.startsWith('custom-')?ids.has(profile.selected):true);
});
export type AppearancePreset=z.infer<typeof appearancePreset>;
export type AppearanceProfile=z.infer<typeof appearanceProfile>;
export type FontName=AppearancePreset['font'];
export const maxAppearanceBytes=14_000;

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
