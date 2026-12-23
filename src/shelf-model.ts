import {z} from 'zod';
export const maxShelfBody=8192;
export const shelfKey=z.string().regex(/^(?:file|pdf):[0-9a-f]{64}$/);
const name=z.string().min(1).max(200).refine(s=>![...s].some(c=>c.charCodeAt(0)<32||c.charCodeAt(0)===127||c==='/'||c==='\\'));
export const shelfPosition=z.object({
  at:z.number().int().positive().max(Number.MAX_SAFE_INTEGER),
  variant:z.string().regex(/^[a-z0-9-]{1,60}$/),
  page:z.number().int().min(1).max(1000000).optional(),
  fraction:z.number().min(0).max(1).optional(),
  cfi:z.string().min(8).max(1800).regex(/^epubcfi\([^\r\n]+\)$/).optional(),
}).strict().refine(p=>p.cfi!==undefined||p.page!==undefined||p.fraction!==undefined);
export const shelfRecord=z.object({
  key:shelfKey,
  name,
  ext:z.enum(['epub','pdf']),
  size:z.number().int().positive().max(150*1024*1024),
  progress:shelfPosition.nullable(),
}).strict().refine(r=>r.key.startsWith(r.ext==='pdf'?'pdf:':'file:'));
export type ShelfRecord=z.infer<typeof shelfRecord>;
export type ShelfProgress=z.infer<typeof shelfPosition>;
export type ShelfSource=Omit<ShelfRecord,'progress'>;
export function safeShelfName(s:string,ext:string){
  const last=s.split(/[\\/]/u).pop()??'';
  const clean=[...last].filter(c=>c.charCodeAt(0)>=32&&c.charCodeAt(0)!==127).join('').trim();
  const stem=clean.replace(new RegExp('\\.'+ext+'$','i'),'').slice(0,194).trim();
  return (stem||'Untitled book')+'.'+ext;
}
