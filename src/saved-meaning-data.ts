import {z} from 'zod';

const string=(max:number)=>z.string().max(max);
const size=(max:number)=>string(max).min(1);
const terms=z.array(string(120)).max(30);
const unit=z.number().min(0).max(1);
const rect=z.object({x:unit,y:unit,w:unit.positive(),h:unit.positive()}).strict();
export const savedMeaning=z.object({
  book:size(512),id:size(256),word:size(240),term:size(240),passage:string(1600),
  place:z.object({page:z.number().int().positive().optional(),
    cfi:string(5000).startsWith('epubcfi(').optional(),fraction:unit.optional(),
    pdfRects:z.array(rect).max(8).optional()}).strict(),
  sense:z.object({pos:string(80),definition:size(1600),synonyms:terms,
    hi:terms,source:z.enum(['Wiktionary','WordNet 3.0'])}).strict(),
  stored:z.number().int().min(0).max(9_999_999_999_999),separateHindi:terms,
}).strict();
export type SavedMeaning=z.infer<typeof savedMeaning>;
// Same identity as the preexisting local list's duplicate test.
export const identity=(m:SavedMeaning)=>JSON.stringify([m.id,m.word,m.sense.definition,m.passage]);
export const meaningLimit=500;
export const importBatch=12;
export const recordByteLimit=7_000;
const boundedRecord=savedMeaning.refine(item=>new TextEncoder().encode(JSON.stringify(item)).length<=recordByteLimit,'Meaning too large');
export const meaningOp=z.discriminatedUnion('op',[
  z.object({op:z.literal('save'),data:boundedRecord}).strict(),
  z.object({op:z.literal('import'),data:z.array(boundedRecord).min(1).max(importBatch)}).strict(),
  z.object({op:z.literal('remove'),key:z.string().regex(/^[0-9a-f]{64}$/)}).strict(),
]);
