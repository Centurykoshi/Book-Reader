import assert from 'node:assert/strict';
import {PositionIntent} from '../scripts/position-intent.mjs';
const loc=(n)=>({cfi:'epubcfi(/6/'+n+')',fraction:n/10});
const t=new PositionIntent();
assert.equal(t.relocate(loc(1),'navigation',5),false);
t.start(loc(1));
assert.equal(t.relocate(loc(2),'anchor',6),false); // initial/resize
assert.equal(t.relocate(loc(3),'navigation',7),false); // no user intent
t.beginCommand();assert.equal(t.relocate(loc(4),'navigation',8),true);
assert.equal(t.relocate(loc(4),'page',9),false); // duplicate/no movement
assert.equal(t.relocate(loc(5),'anchor',10),false); // layout while command
t.endCommand();assert.equal(t.relocate(loc(6),'page',11),false);
t.gesture(100);assert.equal(t.relocate(loc(7),'snap',110),true);
assert.equal(t.relocate(loc(8),'selection',111),false);
assert.equal(t.relocate(loc(9),'anchor',112),false);
t.clearGesture();assert.equal(t.relocate(loc(8),'scroll',113),false);
t.gesture(120);assert.equal(t.relocate(loc(7),'navigation',6000),false); // expired
const fixed=new PositionIntent();fixed.start({page:1,fraction:.1});
fixed.beginCommand();assert.equal(fixed.relocate({page:2,fraction:.2},'page',50),true);
fixed.endCommand();
assert.equal(fixed.relocate({page:2,fraction:.3},'anchor',55),false);
console.log('PASS 13 position-intent assertions: true movement after explicit navigation/trusted gesture; no restore, resize, selection, duplicate or expired gesture persistence.');
