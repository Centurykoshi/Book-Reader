import {fontChoices,nextFontIndex} from './appearance-font-options.mjs';

/** A real, palette-inheriting ARIA combobox. The input remains the persisted
 * font-family value. Navigation never mutates that value until confirmed. */
export function setupFontPicker(input:HTMLInputElement,list:HTMLElement,toggle:HTMLButtonElement,families:readonly string[],onValue:()=>void){
 const root=input.closest<HTMLElement>('.appearance-font-picker')!;
 let opened=false,active=-1,rows:ReturnType<typeof fontChoices>=[],options:HTMLElement[]=[];
 const syncExpanded=()=>{
   input.setAttribute('aria-expanded',String(opened));
   toggle.setAttribute('aria-expanded',String(opened));
   toggle.setAttribute('aria-label',opened?'Hide font families':'Show font families');
   list.hidden=!opened;
 };
 function close(){
   opened=false;active=-1;input.removeAttribute('aria-activedescendant');syncExpanded();
 }
 function selectIndex(index:number){
   active=index;
   options.forEach((option,i)=>option.toggleAttribute('data-active',i===active));
   if(options[active]){
      input.setAttribute('aria-activedescendant',options[active].id);
      options[active].scrollIntoView({block:'nearest',inline:'nearest'});
   }else input.removeAttribute('aria-activedescendant');
 }
 function choose(index:number){
   const row=rows[index];if(!row)return;
   input.value=row.value;
   // Focus remains on the combobox; closing first would trigger focus-open.
   input.focus({preventScroll:true});
   close();onValue();
 }
 function render(query:string){
   rows=fontChoices([...families],query);active=-1;input.removeAttribute('aria-activedescendant');
   list.replaceChildren();options=[];
   if(!rows.length){
      const empty=document.createElement('div');empty.className='appearance-font-empty';empty.textContent='No matching fonts. Enter a valid font name.';empty.setAttribute('role','presentation');list.append(empty);
   }
   for(const [index,row] of rows.entries()){
     const option=document.createElement('div');option.id=list.id+'-'+index;
     option.className='appearance-font-option';option.setAttribute('role','option');
     option.setAttribute('aria-selected',String(row.value.toLocaleLowerCase()===input.value.trim().toLocaleLowerCase()));
     const label=document.createElement('span');label.className='appearance-font-option-name';label.textContent=row.custom?'Use “'+row.value+'”':row.value;
     if(!row.custom)label.style.fontFamily='"'+row.value+'", system-ui, sans-serif';
     const indicator=document.createElement('span');indicator.className='appearance-font-option-mark';indicator.setAttribute('aria-hidden','true');indicator.textContent=row.custom?'Custom':'✓';
     option.toggleAttribute('data-custom-font',row.custom);
     option.append(label,indicator);
     // Mouse selection keeps input focus. Do not prevent touch scrolling.
     option.addEventListener('mousedown',e=>e.preventDefault());
     option.addEventListener('click',()=>choose(index));
     list.append(option);options.push(option);
   }
 }
 function open(query=''){
   opened=true;syncExpanded();render(query);
 }
 input.addEventListener('focus',()=>{if(!opened)open();});
 input.addEventListener('click',()=>{if(!opened)open();});
 input.addEventListener('input',()=>{open(input.value);onValue();});
 input.addEventListener('keydown',event=>{
   if(event.isComposing)return;
   if(event.key==='Escape'&&opened){event.preventDefault();event.stopPropagation();close();return;}
   if(event.key==='Tab'){close();return;}
   if(event.key==='ArrowDown'||event.key==='ArrowUp'||(opened&&active>=0&&(event.key==='Home'||event.key==='End'))){
      event.preventDefault();if(!opened)open();selectIndex(nextFontIndex(active,event.key,rows.length));return;
   }
   if(event.key==='Enter'&&opened){
     event.preventDefault();event.stopPropagation();
     if(active>=0)choose(active);else if(!input.hasAttribute('aria-invalid'))close();
   }
 });
 toggle.addEventListener('click',()=>{if(opened)close();else{input.focus({preventScroll:true});if(!opened)open();}});
 root.addEventListener('focusout',event=>{
   const next=event.relatedTarget as Node|null;
   if(next&&!root.contains(next))close();
 });
 document.addEventListener('pointerdown',event=>{
   if(opened&&!event.composedPath().includes(root))close();
 });
 syncExpanded();
 return {close};
}
