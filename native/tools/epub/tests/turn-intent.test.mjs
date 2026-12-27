import assert from 'node:assert/strict';
import {test} from 'node:test';
import {shouldTurn,turnMoved} from '../scripts/turn-intent.mjs';
const a={cfi:'epubcfi(/6/2)',fraction:.1},b={cfi:'epubcfi(/6/4)',fraction:.2};
test('actual user previous/next only, not restore/seek/theme/no-op',()=>{
 assert.equal(shouldTurn({ready:true,action:'next',before:a,after:b}),true);
 assert.equal(shouldTurn({ready:true,action:'prev',before:b,after:a}),true);
 for(const action of ['seek','cfi','theme','restore','selection'])assert.equal(shouldTurn({ready:true,action,before:a,after:b}),false);
 assert.equal(shouldTurn({ready:false,action:'next',before:a,after:b}),false);
 assert.equal(shouldTurn({ready:true,action:'next',before:a,after:{...a}}),false);
 assert.equal(shouldTurn({ready:true,action:'next',before:null,after:b}),false);
});
test('skip intermediate queued transitions, reduced motion, and hidden state',()=>{
 assert.equal(shouldTurn({ready:true,action:'next',before:a,after:b,remaining:1}),false);
 assert.equal(shouldTurn({ready:true,action:'next',before:a,after:b,disabled:true}),false);
 assert.equal(turnMoved({page:1,fraction:0},{page:2,fraction:0}),true);
 assert.equal(turnMoved({fraction:.3},{fraction:.3+1e-10}),false);
});
