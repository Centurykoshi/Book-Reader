import test from 'node:test';
import assert from 'node:assert/strict';
import {setupFontPicker} from '../src/appearance-font-picker.ts';
class Element {
 constructor(){this.attributes=new Map();this.events=new Map();this.children=[];this.hidden=false;this.style={};this.value='';this.id='';}
 setAttribute(k,v){this.attributes.set(k,v)} getAttribute(k){return this.attributes.get(k)??null}
 removeAttribute(k){this.attributes.delete(k)} hasAttribute(k){return this.attributes.has(k)}
 toggleAttribute(k,on){if(on)this.setAttribute(k,'');else this.removeAttribute(k)}
 addEventListener(k,fn){this.events.set(k,[...(this.events.get(k)??[]),fn])}
 dispatch(k,extra={}){const event={prevented:false,stopped:false,preventDefault(){this.prevented=true},stopPropagation(){this.stopped=true},...extra};for(const f of this.events.get(k)??[])f(event);return event;}
 append(...children){this.children.push(...children)}replaceChildren(){this.children=[]}
 closest(){return this.root}contains(node){return node===this||this.children.some(child=>child.contains(node))}
 focus(){this.dispatch('focus')}scrollIntoView(){this.scrolled=true}
}
test('actual combobox event wiring, ARIA state, search, confirm, Escape/Tab and custom choice',()=>{
 const previous=globalThis.document,root=new Element(),input=new Element(),list=new Element(),toggle=new Element();
 list.id='font-list';input.root=root;root.append(input,list,toggle);
 const doc=new Element();doc.createElement=()=>new Element();globalThis.document=doc;
 try{
  let paints=0;const picker=setupFontPicker(input,list,toggle,['Arial','Arial Nova','Georgia'],()=>paints++);
  assert.equal(input.getAttribute('aria-expanded'),'false');assert(list.hidden);
  input.dispatch('focus');assert(!list.hidden);assert.equal(list.children.length,3);
  input.value='Arial';input.dispatch('input');assert.equal(list.children.length,2);assert.equal(paints,1);
  assert.equal(list.children[0].getAttribute('aria-selected'),'true');
  input.dispatch('keydown',{key:'ArrowDown'});assert.equal(input.getAttribute('aria-activedescendant'),'font-list-0');
  input.dispatch('keydown',{key:'ArrowDown'});assert.equal(input.value,'Arial');assert.equal(input.getAttribute('aria-activedescendant'),'font-list-1');
  const enter=input.dispatch('keydown',{key:'Enter'});assert(enter.prevented&&enter.stopped);assert.equal(input.value,'Arial Nova');assert(list.hidden);assert.equal(paints,2);
  input.dispatch('click');const esc=input.dispatch('keydown',{key:'Escape'});assert(esc.prevented&&esc.stopped&&list.hidden);
  input.value='My Own Font';input.dispatch('input');assert.equal(list.children.length,1);assert(list.children[0].hasAttribute('data-custom-font'));list.children[0].dispatch('click');assert.equal(input.value,'My Own Font');assert(list.hidden);
  input.dispatch('focus');input.dispatch('keydown',{key:'Tab'});assert(list.hidden);
  toggle.dispatch('click');assert(!list.hidden);toggle.dispatch('click');assert(list.hidden);
  input.dispatch('focus');doc.dispatch('pointerdown',{composedPath:()=>[new Element()]});assert(list.hidden);
  input.dispatch('focus');picker.close();assert(list.hidden);assert.equal(input.getAttribute('aria-activedescendant'),null);
 }finally{globalThis.document=previous}
});
