import {z} from 'zod';
const text=(max:number)=>z.string().trim().min(1).max(max);
const words=z.array(text(200)).max(30);
export const vocabularyKey=z.string().regex(/^[0-9a-f]{64}$/);
const at=z.number().int().positive().max(Number.MAX_SAFE_INTEGER);
export const vocabularyMeaning=z.object({term:text(200),sense:z.object({pos:z.string().trim().max(100),definition:text(2500),synonyms:words,hi:words,source:z.enum(['Wiktionary','WordNet 3.0'])}).strict(),separateHindi:words}).strict();
export const vocabularyRecord=z.discriminatedUnion('deleted',[
 vocabularyMeaning.extend({key:vocabularyKey,at,deleted:z.literal(false)}).strict(),
 z.object({key:vocabularyKey,at,deleted:z.literal(true)}).strict()
]);
export type VocabularyMeaning=z.infer<typeof vocabularyMeaning>;
export type VocabularyRecord=z.infer<typeof vocabularyRecord>;
export type ActiveVocabulary=Extract<VocabularyRecord,{deleted:false}>;
export const vocabularyIdentity=(v:VocabularyMeaning)=>JSON.stringify([v.term.normalize('NFKC').trim().toLowerCase(),v.sense.pos.normalize('NFKC').trim().toLowerCase(),v.sense.definition.normalize('NFKC').trim()]);
export async function vocabularyDigest(v:VocabularyMeaning){
 const hash=await crypto.subtle.digest('SHA-256',new TextEncoder().encode(vocabularyIdentity(v)));
 return Array.from(new Uint8Array(hash),b=>b.toString(16).padStart(2,'0')).join('');
}
export const maxVocabularyBody=24_000;
export function newerVocabulary(a:VocabularyRecord|undefined,b:VocabularyRecord){return !a||b.at>a.at||(b.at===a.at&&b.deleted&&!a.deleted);}
