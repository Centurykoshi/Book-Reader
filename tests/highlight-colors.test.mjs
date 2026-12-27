import test from 'node:test';
import assert from 'node:assert/strict';
import {appearanceProfile,contrast} from '../src/appearance-model.ts';
import {DEFAULT_HIGHLIGHT,HIGHLIGHT_SWATCHES,validHighlightColor,markHighlightColor,highlightKey,highlightPaint,pdfHighlightPaint} from '../src/highlight-colors.mjs';
test('optional synced highlight preferences preserve old account profile, reject raw CSS, custom remains saved',()=>{
 const old={version:1,selected:'light',presets:[]};assert.deepEqual(appearanceProfile.parse(old),old);
 const p={...old,highlightColor:'#f5b8ce',customHighlightColor:'#535b99'};
 assert.deepEqual(appearanceProfile.parse(p),p);assert(!appearanceProfile.safeParse({...p,highlightColor:'red;background:url(x)'}).success);
 assert.equal(HIGHLIGHT_SWATCHES.length,9);assert.equal(new Set(HIGHLIGHT_SWATCHES.map(x=>x.color)).size,9);
 assert.equal(validHighlightColor('#AABBCC'),'#aabbcc');assert.equal(validHighlightColor('url(x)'),undefined);
});
test('new marks use selected color, previous highlights and notes retain their own legacy/actual colors',()=>{
 assert.equal(markHighlightColor(undefined,true,'#f5b8ce'),'#f5b8ce');
 assert.equal(markHighlightColor(undefined,true,'invalid'),DEFAULT_HIGHLIGHT);
 assert.equal(markHighlightColor({highlight:true},undefined,'#f5b8ce'),undefined);
 assert.equal(markHighlightColor({highlight:true,highlightColor:'#cbb9ee'},undefined,'#f5b8ce'),'#cbb9ee');
 assert.equal(markHighlightColor({highlight:true,highlightColor:'#cbb9ee'},false,'#f5b8ce'),'#cbb9ee');
 assert.equal(markHighlightColor({highlight:false,highlightColor:'#cbb9ee'},true,'#f5b8ce'),'#f5b8ce');
 assert.equal(highlightKey('#AABBCC'),'luma-reader-highlight-aabbcc');
});
test('readable and visible highlight paint in light, dark and near threshold paper',()=>{
 for(const {color} of HIGHLIGHT_SWATCHES)for(const [paper,ink] of [['#fffef9','#202927'],['#20282e','#eaf2ef'],['#5a3030','#f5e5e0'],['#777777','#000000'],['#757575','#ffffff']]){
  const p=highlightPaint(color,paper,ink),alpha=parseInt(p.background.slice(7,9),16)/255;
  assert(alpha>=64/255);
  const rgb=s=>[1,3,5].map(i=>parseInt(s.slice(i,i+2),16));
  const c='#'+rgb(paper).map((v,i)=>Math.round(v+(rgb(color)[i]-v)*alpha).toString(16).padStart(2,'0')).join('');
  assert(contrast(c,p.color??ink)>=4.45,JSON.stringify({color,paper,ink,p,c}));
 }
 assert(highlightPaint('#ffffff','#ffffff','#202020').edge,'white on white still has a visible mark edge');
});

test('new fixed-PDF marks use original chosen tint plus contrasting two-tone edge; legacy untouched',()=>{
 for(const {color} of HIGHLIGHT_SWATCHES){
  const p=pdfHighlightPaint(color);
  assert.equal(p.background,color+'4f');assert.equal(p.edgeLight,'#ffffff88');assert.equal(p.edgeDark,'#00000066');
 }
 assert.deepEqual(pdfHighlightPaint('#202020'),{background:'#2020204f',edgeLight:'#ffffff88',edgeDark:'#00000066'});
 assert.equal(pdfHighlightPaint(undefined),undefined);assert.equal(pdfHighlightPaint('unsafe'),undefined);
});
