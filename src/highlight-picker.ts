import {DEFAULT_HIGHLIGHT,HIGHLIGHT_SWATCHES,validHighlightColor} from './highlight-colors.mjs';
import {cleanColor} from './appearance-model';
/** Real in-reader color preference. No book data enters account settings. */
export function setupHighlightPicker(onPick:(color:string,custom?:string)=>void,onDismiss?:()=>void){
 const root=document.getElementById('highlight-picker') as HTMLDetailsElement;
 const summary=document.getElementById('highlight-toggle')!;
 const grid=document.getElementById('highlight-swatches')!;
 const customButton=document.getElementById('highlight-custom-toggle') as HTMLButtonElement;
 const customForm=document.getElementById('highlight-custom-form')!;
 const color=document.getElementById('highlight-custom-color') as HTMLInputElement;
 const hex=document.getElementById('highlight-custom-hex') as HTMLInputElement;
 const applyButton=document.getElementById('highlight-custom-apply') as HTMLButtonElement;
 const customSwatch=document.getElementById('highlight-custom-swatch')!;
 const choiceLabel=document.getElementById('highlight-current')!;
 const buttons:HTMLButtonElement[]=[];
 let active=DEFAULT_HIGHLIGHT,custom:string|undefined;
 function close(focus=false){root.open=false;customForm.hidden=true;customButton.setAttribute('aria-expanded','false');if(focus)summary.focus({preventScroll:true});}
 function render(){
  root.style.setProperty('--highlight-current',active);
  const activeName=HIGHLIGHT_SWATCHES.find(x=>x.color===active)?.name??'Custom';
  choiceLabel.textContent=activeName;
  summary.setAttribute('aria-label','Highlight color: '+activeName);
  buttons.forEach(b=>b.setAttribute('aria-pressed',String(b.dataset.color===active)));
  const selectedCustom=!!custom&&active===custom&&!HIGHLIGHT_SWATCHES.some(x=>x.color===active);
  customButton.dataset.active=String(selectedCustom);
  customSwatch.style.setProperty('--highlight-swatch',custom??active);
 }
 function pick(value:string,remember?:string){
  const valid=validHighlightColor(value);if(!valid)return;
  active=valid;if(remember)custom=validHighlightColor(remember);
  render();onPick(active,remember);close(true);
 }
 for(const swatch of HIGHLIGHT_SWATCHES){
  const b=document.createElement('button');b.type='button';b.className='highlight-swatch';b.dataset.color=swatch.color;b.title=swatch.name;
  b.setAttribute('aria-label',swatch.name+' highlight');b.setAttribute('aria-pressed','false');
  const dot=document.createElement('span');dot.className='highlight-color-dot';dot.setAttribute('aria-hidden','true');dot.style.setProperty('--highlight-swatch',swatch.color);
  const label=document.createElement('span');label.textContent=swatch.name;b.append(dot,label);grid.append(b);buttons.push(b);
  b.addEventListener('click',()=>pick(swatch.color));
 }
 // Keep regular Tab behavior and directional navigation in the swatch grid.
 grid.addEventListener('keydown',e=>{
  const i=buttons.indexOf(document.activeElement as HTMLButtonElement);
  if(i<0)return;
  const delta=e.key==='ArrowRight'?1:e.key==='ArrowLeft'?-1:e.key==='ArrowDown'?3:e.key==='ArrowUp'?-3:0;
  if(!delta)return;e.preventDefault();buttons[(i+delta+buttons.length)%buttons.length].focus();
 });
 function updateCustom(value:string){color.value=value;hex.value=value;hex.removeAttribute('aria-invalid');applyButton.disabled=false;}
 customButton.addEventListener('click',()=>{
  const show=customForm.hidden;customForm.hidden=!show;customButton.setAttribute('aria-expanded',String(show));
  if(show){updateCustom(custom??active);hex.focus({preventScroll:true});hex.select();}
 });
 color.addEventListener('input',()=>updateCustom(color.value));
 hex.addEventListener('input',()=>{const v=cleanColor(hex.value);if(v){color.value=v;hex.removeAttribute('aria-invalid');applyButton.disabled=false;}else{hex.setAttribute('aria-invalid','true');applyButton.disabled=true;}});
 hex.addEventListener('keydown',e=>{if(e.key==='Enter'){e.preventDefault();if(!applyButton.disabled)applyButton.click();}});
 applyButton.addEventListener('click',()=>{const v=cleanColor(hex.value);if(v)pick(v,v);});
 root.addEventListener('keydown',e=>{if(e.key==='Escape'&&root.open){e.preventDefault();e.stopPropagation();close(true);}});
 root.addEventListener('toggle',()=>{if(!root.open){customForm.hidden=true;customButton.setAttribute('aria-expanded','false');}});
 document.addEventListener('pointerdown',e=>{if(root.open&&!e.composedPath().includes(root)){onDismiss?.();close();}});
 root.addEventListener('focusout',e=>{const next=e.relatedTarget as Node|null;if(root.open&&next&&!root.contains(next))close();});
 render();
 return {isOpen:()=>root.open,close,apply(value?:string,remember?:string){active=validHighlightColor(value)??DEFAULT_HIGHLIGHT;custom=validHighlightColor(remember);render();}};
}
