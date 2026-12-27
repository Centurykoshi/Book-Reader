import test from 'node:test';
import assert from 'node:assert/strict';
import {fontChoices,nextFontIndex} from '../src/appearance-font-options.mjs';
import {availableFontFamilies} from '../src/appearance-model.ts';
test('all fonts, case-insensitive search, prefix first, exact choices not duplicated and safe custom name',()=>{
 assert.equal(fontChoices(availableFontFamilies,'').length,availableFontFamilies.length);
 assert.deepEqual(fontChoices(availableFontFamilies,'aRiAl').map(x=>x.value),['Arial','Arial Nova','Arial Rounded MT Bold']);
 assert.equal(fontChoices(availableFontFamilies,'serif')[0].value,'DejaVu Serif');
 assert.deepEqual(fontChoices(availableFontFamilies,'My Custom Font'),[{value:'My Custom Font',custom:true}]);
 assert.deepEqual(fontChoices(availableFontFamilies,'bad";color:red'),[]);
});
test('keyboard navigation wraps and handles empty lists, Home and End',()=>{
 assert.equal(nextFontIndex(-1,'ArrowDown',3),0);assert.equal(nextFontIndex(2,'ArrowDown',3),0);
 assert.equal(nextFontIndex(-1,'ArrowUp',3),2);assert.equal(nextFontIndex(0,'ArrowUp',3),2);
 assert.equal(nextFontIndex(1,'Home',3),0);assert.equal(nextFontIndex(1,'End',3),2);
 assert.equal(nextFontIndex(0,'ArrowDown',0),-1);
});
