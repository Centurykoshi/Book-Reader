import {z} from 'zod';
import {createHash} from 'node:crypto';
import {vocabularyRecord,vocabularyIdentity,vocabularyKey} from '../src/vocabulary-model.js';
import {shelfRecord,shelfKey} from '../src/shelf-model.js';
import {appearancePreset,appearanceProfile,builtInThemeNames,type AppearanceProfile} from '../src/appearance-model.js';
const color=z.string().regex(/^#[a-f0-9]{6}$/);
const custom=z.string().regex(/^custom-[a-f0-9-]{10,36}$/);
const theme=z.union([z.enum(builtInThemeNames),custom]);
const time=z.number().int().positive().max(Number.MAX_SAFE_INTEGER);
export const appearancePatch=z.object({
 at:time,selected:theme,preset:appearancePreset.strict().optional(),highlightColor:color.optional(),customHighlightColor:color.optional()
}).strict().refine(x=>!x.preset||x.selected===x.preset.id);
export type AppearancePatch=z.infer<typeof appearancePatch>;
export const nativeSyncKind=z.enum(['vocabulary','shelf','appearance']);
export type NativeSyncKind=z.infer<typeof nativeSyncKind>;
export const nativeSyncRecord=z.discriminatedUnion('kind',[
 z.object({kind:z.literal('vocabulary'),record:vocabularyRecord}).strict(),
 z.object({kind:z.literal('shelf'),record:shelfRecord}).strict(),
 z.object({kind:z.literal('appearance'),record:appearancePatch}).strict(),
]);
export type NativeSyncRecord=z.infer<typeof nativeSyncRecord>;
export const validNativeSyncRecord=(x:NativeSyncRecord)=>x.kind!=='vocabulary'||x.record.deleted===true
 || createHash('sha256').update(vocabularyIdentity(x.record)).digest('hex')===x.record.key;
export function validCursor(kind:NativeSyncKind,cursor:string){
 return !cursor||(kind==='vocabulary'?vocabularyKey.safeParse(cursor).success:kind==='shelf'?shelfKey.safeParse(cursor).success:false);
}
export const defaultAppearance:AppearanceProfile={version:1,selected:'light',presets:[]};
export class NativeSyncConflict extends Error{}
/** Keep every existing custom preset and unknown legacy fields. Native can
 * update only selection, one explicit preset, and highlight preferences. */
export function mergeAppearance(raw:unknown,patch:AppearancePatch):unknown{
 const parsed=appearanceProfile.safeParse(raw);
 if(!parsed.success)throw Error('Existing appearance invalid');
 const prior=raw as Record<string,unknown>;
 const originals=[...prior.presets as Record<string,unknown>[]];
 if(patch.preset){
   const index=parsed.data.presets.findIndex(p=>p.id===patch.preset!.id);
   if(index<0){
     if(originals.length>=16)throw new NativeSyncConflict('Appearance preset capacity');
     originals.push(patch.preset);
   }else{
     const known=new Set(Object.keys(appearancePreset.shape));
     const extras=Object.fromEntries(Object.entries(originals[index]).filter(([key])=>!known.has(key)));
     originals[index]={...extras,...patch.preset};
   }
 }
 const updated={...prior,version:1,selected:patch.selected,presets:originals,
  ...(patch.highlightColor===undefined?{}:{highlightColor:patch.highlightColor}),
  ...(patch.customHighlightColor===undefined?{}:{customHighlightColor:patch.customHighlightColor})};
 if(!appearanceProfile.safeParse(updated).success)throw new NativeSyncConflict('Invalid selected appearance');
 return updated;
}
/** Native receives the selected preset only, not unrelated web presets. */
export function appearanceProjection(raw:unknown,at:number):AppearancePatch{
 const p=appearanceProfile.parse(raw);
 const preset=p.presets.find(x=>x.id===p.selected);
 return appearancePatch.parse({at:Math.max(1,at),selected:p.selected,...(preset?{preset}:{}),
   ...(p.highlightColor?{highlightColor:p.highlightColor}:{}),...(p.customHighlightColor?{customHighlightColor:p.customHighlightColor}:{})});
}
