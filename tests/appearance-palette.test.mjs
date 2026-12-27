import test from 'node:test';
import assert from 'node:assert/strict';
import {customChrome,chromeRoles,colorContrast,applyChrome} from '../src/appearance-palette.mjs';
const probes=['#000000','#ffffff','#757575','#777777','#64748b','#5a3030','#ffdddd','#0000ff','#00ff00','#00b0a0','#ff0000','#8f5ec2','#a39780'];
const pseudo=Array.from({length:80},(_,i)=>'#'+((i*1664525+1013904223)&0xffffff).toString(16).padStart(6,'0'));
test('exact paper and coherent accessible UI roles for arbitrary valid colors',()=>{
 for(const p of [...probes,...pseudo])for(const text of [p,'#202020','#ffffff','#c080ef']){
  const {scheme,tokens}=customChrome(p,text);
  assert.equal(tokens['--page'],p);
  assert.equal(scheme,colorContrast(p,'#ffffff')>colorContrast(p,'#000000')?'dark':'light');
  assert.deepEqual(Object.keys(tokens).sort(),[...chromeRoles].sort());
  for(const [fg,bgs,required] of [
   ['--ink',['--page','--work','--footer','--chip'],4.5],['--dim',['--page','--work','--footer','--chip'],4.5],
   ['--shell-ink',['--shell','--shell-input','--shell-hover','--shell-active','--shell-badge'],4.5],
   ['--muted',['--shell','--shell-input','--shell-hover','--shell-active','--shell-badge'],4.5],
   ['--focus',['--page','--work','--footer','--chip','--shell','--shell-input','--shell-hover','--shell-active','--shell-badge'],3],
   ['--accent',['--shell'],3],['--brand-ink',['--accent'],4.5],['--link',['--page'],4.5]
  ])for(const bg of bgs)assert(colorContrast(tokens[fg],tokens[bg])>=required,[p,text,fg,bg,tokens[fg],tokens[bg]].join(' '));
 }
});
test('custom roles are fully cleared on built-in reset, unrelated state intact',()=>{
 const values=new Map([['--other','unchanged']]);const el={style:{setProperty:(k,v)=>values.set(k,v),removeProperty:k=>values.delete(k)}};
 const c=customChrome('#5a3030','#f5e5e0');
 applyChrome(el,c);
 for(const k of chromeRoles)assert.equal(values.get(k),c.tokens[k]);
 assert.equal(el.style.colorScheme,'dark');
 applyChrome(el,null);
 for(const k of chromeRoles)assert(!values.has(k));assert.equal(values.get('--other'),'unchanged');
});
