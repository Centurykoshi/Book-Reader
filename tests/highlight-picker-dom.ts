// @ts-nocheck
import assert from 'node:assert/strict';
import {setupHighlightPicker} from '../src/highlight-picker';
const events=[];
class Element{
 constructor(){this.attributes=new Map();this.handlers=new Map();this.children=[];this.dataset={};this.style={map:new Map(),setProperty(k,v){this.map.set(k,v)}};this.value='';this.hidden=false;this.open=false;this.disabled=false;}
 setAttribute(k,v){this.attributes.set(k,v)}getAttribute(k){return this.attributes.get(k)??null}removeAttribute(k){this.attributes.delete(k)}
 addEventListener(k,f){this.handlers.set(k,[...(this.handlers.get(k)??[]),f])}
 dispatch(k,extra={}){const e={prevented:false,stopped:false,preventDefault(){this.prevented=true},stopPropagation(){this.stopped=true},...extra};for(const f of this.handlers.get(k)??[])f(e);return e}
 append(...xs){this.children.push(...xs)}click(){if(!this.disabled)this.dispatch('click')}focus(){doc.activeElement=this}select(){}
}
const ids=['highlight-picker','highlight-toggle','highlight-swatches','highlight-custom-toggle','highlight-custom-form','highlight-custom-color','highlight-custom-hex','highlight-custom-apply','highlight-custom-swatch','highlight-current'];
const elements=Object.fromEntries(ids.map(id=>[id,new Element()]));
const doc=new Element();doc.getElementById=id=>elements[id];doc.createElement=()=>new Element();globalThis.document=doc;
elements['highlight-custom-form'].hidden=true;
const ui=setupHighlightPicker((color,custom)=>events.push({color,custom}));
const picker=elements['highlight-picker'],grid=elements['highlight-swatches'],toggle=elements['highlight-toggle'];
assert.equal(grid.children.length,9);assert.equal(grid.children[5].getAttribute('aria-pressed'),'true');
picker.open=true;grid.children[0].click();assert.deepEqual(events.at(-1),{color:'#f5b8ce',custom:undefined});assert(!picker.open);assert.equal(toggle.getAttribute('aria-label'),'Highlight color: Pink');
picker.open=true;grid.children[0].focus();grid.dispatch('keydown',{key:'ArrowDown'});assert.equal(doc.activeElement,grid.children[3]);
const custom=elements['highlight-custom-toggle'],field=elements['highlight-custom-hex'],apply=elements['highlight-custom-apply'];
custom.click();assert(!elements['highlight-custom-form'].hidden);field.value='bad!';field.dispatch('input');assert(apply.disabled);field.value='#abcd12';field.dispatch('input');assert(!apply.disabled);field.dispatch('keydown',{key:'Enter'});
assert.deepEqual(events.at(-1),{color:'#abcd12',custom:'#abcd12'});assert.equal(toggle.getAttribute('aria-label'),'Highlight color: Custom');
ui.apply('#add7f3','#abcd12');assert.equal(grid.children[2].getAttribute('aria-pressed'),'true');picker.open=true;custom.click();assert.equal(field.value,'#abcd12');
const esc=picker.dispatch('keydown',{key:'Escape'});assert(!picker.open&&esc.prevented&&esc.stopped);
console.log('PASS actual H picker event wiring, 9 presets, keyboard movement, invalid custom rejection and custom reuse, exact color-only callback, selected state, Escape.');
