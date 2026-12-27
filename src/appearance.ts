import {
  appearanceFonts,appearanceFamily,availableFontFamilies,appearancePreset,appearanceProfile,bestText,cleanColor,contrast,
  type AppearancePreset,type AppearanceProfile,type FontName
} from './appearance-model';
import {scoped,shelf} from './shelf';
import {themes,isTheme,type Theme,type ThemeName} from './themes';
import {customChrome,applyChrome} from './appearance-palette.mjs';
import {setupFontPicker} from './appearance-font-picker';

const endpoint='/api/appearance';
const key=scoped('luma-reader-appearance-v1');
const same=(a:AppearanceProfile,b:AppearanceProfile)=>JSON.stringify(a)===JSON.stringify(b);
const draftFrom=(base:ThemeName)=>({
  base,paper:themes[base].page,text:themes[base].ink,
  font:'default' as FontName,size:18,spacing:1.65,measure:68
});

function customTheme(p:AppearancePreset):Theme{
  const chrome=customChrome(p.paper,p.text);
  const link=chrome.tokens['--link'];
  return {
    label:p.name,page:p.paper,ink:p.text,link,
    scheme:chrome.scheme,
    layout:{font:p.font,size:p.size,spacing:p.spacing,measure:p.measure,fontFamily:p.fontFamily,margin:p.margin,letterSpacing:p.letterSpacing,wordSpacing:p.wordSpacing,paragraphSpacing:p.paragraphSpacing,alignment:p.alignment}
  };
}
function initial(){
  try{
    const raw=JSON.parse(localStorage.getItem(key)??'null');
    const parsed=appearanceProfile.safeParse(raw?.profile);
    if(parsed.success)return {profile:parsed.data,dirty:raw.dirty===true};
  }catch{}
  let selected:ThemeName='light';
  if(!shelf.user)try{
    const legacy=localStorage.getItem('book-reader-theme');if(isTheme(legacy))selected=legacy;
  }catch{}
  return {profile:{version:1,selected,presets:[]} as AppearanceProfile,dirty:false};
}
function storeProfile(report:(message:string)=>void,refresh:()=>void){
  const loaded=initial();
  let value=loaded.profile,dirty=loaded.dirty,revision=0,writing=false,again=false;
  function cache(){
    try{localStorage.setItem(key,JSON.stringify({profile:value,dirty}));return true;}
    catch{report(shelf.user?'Device cache unavailable. Trying your account.':'Browser storage is unavailable. Changes last for this session.');return false;}
  }
  async function upload(){
    if(!shelf.user||!dirty)return;
    if(writing){again=true;return;}
    writing=true;
    const sending=value;
    try{
      const res=await fetch(endpoint,{method:'POST',headers:{'Content-Type':'application/json'},
        cache:'no-store',body:JSON.stringify(sending),signal:AbortSignal.timeout(8000)});
      if(!res.ok)throw Error('Appearance not synced');
      if(same(value,sending)){dirty=false;cache();report('Saved to your account');}
    }catch{report('Saved on this device. Account sync will retry when you reconnect.');}
    finally{writing=false;if(again){again=false;void upload();}}
  }
  async function restore(){
    if(!shelf.user)return;
    if(dirty){await upload();return;}
    const started=revision;
    try{
      const res=await fetch(endpoint,{cache:'no-store',signal:AbortSignal.timeout(8000)});
      if(!res.ok)throw Error('Appearance unavailable');
      const data=await res.json();
      if(revision!==started||dirty||data.profile===null)return;
      const remote=appearanceProfile.parse(data.profile);
      if(!same(value,remote)){value=remote;cache();refresh();}
    }catch{report('Using this device. Account appearance is unavailable right now.');}
  }
  window.addEventListener('online',()=>void restore());
  return {
    read:()=>value,
    set:(next:AppearanceProfile)=>{
      value=next;dirty=!!shelf.user;revision++;const cached=cache();refresh();
      if(shelf.user)report('Saving to your account…');
      else if(cached)report('Saved on this device');
      void upload();
    },
    restore
  };
}

export function setupAppearance(onApply:(theme:Theme,base:ThemeName,custom:boolean)=>void,onHighlight?:(color?:string,custom?:string)=>void){
  const by=<T extends HTMLElement=HTMLElement>(id:string)=>document.getElementById(id) as T;
  const dialog=by<HTMLDialogElement>('appearance-custom');
  const menu=by<HTMLDetailsElement>('appearance');
  const fonts=by('appearance-fonts'),presets=by('appearance-presets');
  const quick=by('theme-options'),active=by('appearance-active'),notice=by('appearance-sync'),saved=by<HTMLDetailsElement>('appearance-saved');
  const customTile=by<HTMLButtonElement>('appearance-open'),customSwatch=by('appearance-custom-swatch');
  const base=by<HTMLSelectElement>('appearance-base');
  const name=by<HTMLInputElement>('appearance-name'),preview=by('appearance-preview');
  const size=by<HTMLInputElement>('appearance-size'),spacing=by<HTMLInputElement>('appearance-spacing'),measure=by<HTMLInputElement>('appearance-measure');
  const family=by<HTMLInputElement>('appearance-font-family');
  const fontPicker=setupFontPicker(family,by('appearance-font-list'),by<HTMLButtonElement>('appearance-font-toggle'),availableFontFamilies,paint);
  const margin=by<HTMLInputElement>('appearance-margin'),letter=by<HTMLInputElement>('appearance-letter'),word=by<HTMLInputElement>('appearance-word'),paragraph=by<HTMLInputElement>('appearance-paragraph'),alignment=by<HTMLSelectElement>('appearance-alignment');
  const extra=[['margin',margin,0,'px'],['letterSpacing',letter,0,'em'],['wordSpacing',word,0,'em'],['paragraphSpacing',paragraph,.65,'em']] as const;
  const touched=new Set<string>();
  const paper=by<HTMLInputElement>('appearance-paper'),ink=by<HTMLInputElement>('appearance-ink');
  const paperHex=by<HTMLInputElement>('appearance-paper-hex'),inkHex=by<HTMLInputElement>('appearance-ink-hex');
  const quality=by('appearance-contrast'),improve=by<HTMLButtonElement>('appearance-contrast-fix'),error=by('appearance-error');
  let editing:string|undefined,focusBack:HTMLElement|undefined,appliedTheme:string|undefined;
  const store=storeProfile(message=>{notice.textContent=message;},refresh);
  for(const [id,preset] of Object.entries(themes)){
    const choice=document.createElement('option');choice.value=id;choice.textContent=preset.label;base.append(choice);
    const label=document.createElement('label');label.className='theme-option';
    const radio=document.createElement('input');radio.type='radio';radio.name='reader-theme';radio.value=id;
    const sample=document.createElement('span');sample.textContent='Aa';sample.className='theme-sample';sample.setAttribute('aria-hidden','true');
    sample.style.setProperty('--sample-page',preset.page);sample.style.setProperty('--sample-ink',preset.ink);
    const title=document.createElement('span');title.textContent=preset.label;
    label.append(radio,sample,title);quick.append(label);
    radio.addEventListener('change',()=>{if(radio.checked)store.set({...store.read(),selected:id});});
  }
  quick.append(customTile);
  for(const [id,font] of Object.entries(appearanceFonts)){
    const row=document.createElement('label');
    const radio=document.createElement('input');radio.type='radio';radio.name='appearance-font';radio.value=id;radio.setAttribute('aria-label',font.label);
    const text=document.createElement('span');text.textContent=font.label;text.style.fontFamily=font.preview;
    const mark=document.createElement('span');mark.textContent='✓';mark.setAttribute('aria-hidden','true');
    row.append(radio,text,mark);fonts.append(row);
  }
  function refresh(){
    const state=store.read(),custom=state.presets.find(p=>p.id===state.selected);
    const builtIn=custom?.base??(isTheme(state.selected)?state.selected:'light');
    const current=custom?customTheme(custom):themes[builtIn];
    active.textContent=custom?custom.name+' · Custom theme':current.label;
    quick.querySelectorAll<HTMLInputElement>('input').forEach(radio=>{radio.checked=!custom&&radio.value===builtIn;});
    customTile.dataset.active=String(!!custom);
    customTile.setAttribute('aria-label',custom?'Custom: '+custom.name+' (active). Open editor':'Custom appearance');
    customSwatch.style.setProperty('--sample-page',current.page);
    customSwatch.style.setProperty('--sample-ink',contrast(current.page,current.ink)>=4.5?current.ink:bestText(current.page));
    presets.replaceChildren();
    saved.hidden=state.presets.length===0;
    by('appearance-saved-count').textContent=String(state.presets.length);
    for(const item of state.presets){
      const row=document.createElement('div'),apply=document.createElement('button'),edit=document.createElement('button');
      row.className='appearance-saved-row';
      apply.type=edit.type='button';
      apply.textContent=item.name;apply.title='Apply '+item.name;
      apply.setAttribute('aria-pressed',String(item.id===state.selected));
      apply.onclick=()=>store.set({...store.read(),selected:item.id});
      edit.textContent='Edit';edit.setAttribute('aria-label','Edit '+item.name);
      edit.onclick=()=>open(item);
      row.append(apply,edit);presets.append(row);
    }
    const themeKey=JSON.stringify([state.selected,current]);
    if(themeKey!==appliedTheme){appliedTheme=themeKey;onApply(current,builtIn,!!custom);}
    onHighlight?.(state.highlightColor,state.customHighlightColor);
  }
  function setFields(item:ReturnType<typeof draftFrom>&Partial<AppearancePreset>){
    base.value=item.base;paper.value=paperHex.value=item.paper;ink.value=inkHex.value=item.text;
    paperHex.removeAttribute('aria-invalid');inkHex.removeAttribute('aria-invalid');
    size.value=String(item.size);spacing.value=String(item.spacing);measure.value=String(item.measure);
    family.value=item.fontFamily??'';fontPicker.close();family.removeAttribute('aria-invalid');touched.clear();
    for(const [key,input,fallback] of extra){input.value=String(item[key]??fallback);if(item[key]!==undefined)touched.add(key);}
    alignment.value=item.alignment??'';
    const selected=fonts.querySelector<HTMLInputElement>('input[value="'+item.font+'"]');
    if(selected)selected.checked=true;
    paint();
  }
  function open(item?:AppearancePreset){
    const selected=store.read().selected;
    const activePreset=store.read().presets.find(p=>p.id===selected);
    const activeBase=activePreset?.base??(isTheme(selected)?selected:'light');
    const original=item??activePreset??draftFrom(activeBase);
    editing=item?.id;focusBack=by('theme');
    dialog.scrollTop=0;
    name.value=item?.name??(activePreset?activePreset.name+' copy':themes[activeBase].label+' copy').slice(0,40);
    error.textContent='';
    setFields(original);
    by('appearance-delete').hidden=!editing;
    menu.open=false;
    dialog.showModal();
    name.focus({preventScroll:true});
    name.select();
    dialog.scrollTop=0;
  }
  function readDraft(){
    const selected=fonts.querySelector<HTMLInputElement>('input:checked')?.value;
    const font:FontName=selected==='georgia'||selected==='sans'||selected==='mono'?selected:'default';
    return {name:name.value,base:isTheme(base.value)?base.value:'light',paper:paper.value,text:ink.value,
      font,size:Number(size.value),spacing:Number(spacing.value),measure:Number(measure.value),
      ...(family.value.trim()?{fontFamily:family.value.trim()}:{}),
      ...Object.fromEntries(extra.filter(([key])=>touched.has(key)).map(([key,input])=>[key,Number(input.value)])),
      ...(alignment.value?{alignment:alignment.value as NonNullable<AppearancePreset['alignment']>}:{}),
    } as Omit<AppearancePreset,'id'>;
  }
  function paint(){
    const theme=readDraft();
    const palette=customChrome(theme.paper,theme.text);
    applyChrome(dialog,palette);
    dialog.style.setProperty('--editor-paper',palette.tokens['--footer']);
    dialog.style.setProperty('--editor-ink',palette.tokens['--ink']);
    dialog.style.setProperty('--editor-dim',palette.tokens['--dim']);
    dialog.style.setProperty('--editor-line',palette.tokens['--line']);
    dialog.style.setProperty('--editor-field',palette.tokens['--work']);
    dialog.style.setProperty('--editor-highlight',palette.tokens['--chip']);
    preview.style.setProperty('--sample-paper',theme.paper);
    preview.style.setProperty('--sample-text',theme.text);
    preview.style.setProperty('--sample-font',appearanceFamily(theme,true));
    preview.style.setProperty('--sample-size',theme.size+'px');
    preview.style.setProperty('--sample-spacing',String(theme.spacing));
    preview.style.setProperty('--sample-measure',theme.measure+'ch');
    by('appearance-size-value').textContent=theme.size+' px';
    by('appearance-spacing-value').textContent=theme.spacing.toFixed(2)+'×';
    by('appearance-measure-value').textContent=theme.measure+' characters';
    for(const [key,input,fallback,unit] of extra){
      const val=theme[key];const suffix=key==='margin'?'margin':key==='letterSpacing'?'letter':key==='wordSpacing'?'word':'paragraph';
      by('appearance-'+suffix+'-value').textContent=val===undefined?'Book default':String(Number(input.value))+unit;
      preview.style.setProperty('--sample-'+suffix,String(val??fallback)+unit);
    }
    preview.style.setProperty('--sample-alignment',theme.alignment??'start');
    if(family.value&&!/^[\p{L}\p{M}\p{N} ._-]{1,80}$/u.test(family.value.trim()))family.setAttribute('aria-invalid','true');else family.removeAttribute('aria-invalid');
    const value=contrast(theme.paper,theme.text),pass=value>=4.5;
    quality.textContent=pass?'':value.toFixed(2)+':1 · Low contrast';quality.hidden=pass;
    quality.dataset.contrast=pass?'good':'low';improve.hidden=pass;
  }
  function bindColor(picker:HTMLInputElement,hex:HTMLInputElement){
    picker.addEventListener('input',()=>{hex.value=picker.value;hex.removeAttribute('aria-invalid');paint();});
    hex.addEventListener('input',()=>{
      const value=cleanColor(hex.value);
      if(value){picker.value=value;hex.removeAttribute('aria-invalid');paint();}
      else hex.setAttribute('aria-invalid','true');
    });
    hex.addEventListener('blur',()=>{const value=cleanColor(hex.value);if(value)hex.value=value;});
  }
  bindColor(paper,paperHex);bindColor(ink,inkHex);
  [size,spacing,measure,alignment].forEach(input=>input.addEventListener('input',paint));
  fonts.addEventListener('input',()=>{family.value='';fontPicker.close();paint();});
  for(const [key,input] of extra)input.addEventListener('input',()=>{touched.add(key);paint();});
  base.addEventListener('change',()=>{
    if(!isTheme(base.value))return;
    const {paper,text}=draftFrom(base.value);
    setFields({...readDraft(),base:base.value,paper,text});
  });
  improve.onclick=()=>{ink.value=inkHex.value=bestText(paper.value);inkHex.removeAttribute('aria-invalid');paint();};
  by<HTMLButtonElement>('appearance-reset').onclick=()=>{error.textContent='';setFields(draftFrom(isTheme(base.value)?base.value:'light'));};
  customTile.onclick=()=>{const state=store.read();open(state.presets.find(p=>p.id===state.selected));};
  [by<HTMLButtonElement>('appearance-cancel'),by<HTMLButtonElement>('appearance-close')].forEach(b=>b.onclick=()=>dialog.close());
  dialog.addEventListener('close',()=>{fontPicker.close();focusBack?.focus();});
  by<HTMLButtonElement>('appearance-delete').onclick=()=>{
    const id=editing;
    if(!id||!window.confirm('Remove this saved appearance theme?'))return;
    const state=store.read();
    store.set({...state,selected:state.selected===id?(isTheme(base.value)?base.value:'light'):state.selected,presets:state.presets.filter(p=>p.id!==id)});
    dialog.close();
  };
  by<HTMLFormElement>('appearance-form').addEventListener('submit',e=>{
    e.preventDefault();
    if(!cleanColor(paperHex.value)||!cleanColor(inkHex.value)){
      error.textContent='Enter a valid three- or six-digit hex color.';return;
    }
    if(family.hasAttribute('aria-invalid')){error.textContent='Enter a valid font family name.';return;}
    const state=store.read();
    if(!editing&&state.presets.length>=16){error.textContent='Remove a saved theme before adding another.';return;}
    const candidate=appearancePreset.safeParse({...readDraft(),id:editing??'custom-'+crypto.randomUUID()});
    if(!candidate.success){error.textContent='Give this theme a name and check its settings.';return;}
    const item=candidate.data;
    if(state.presets.some(p=>p.id!==item.id&&p.name.toLocaleLowerCase()===item.name.toLocaleLowerCase())){
      error.textContent='You already have a saved theme with that name.';return;
    }
    const next=state.presets.some(p=>p.id===item.id)?state.presets.map(p=>p.id===item.id?item:p):[...state.presets,item];
    store.set({...state,selected:item.id,presets:next});dialog.close();
  });
  refresh();void store.restore();
  return {
    setHighlight:(value:string,custom?:string)=>{
      const highlight=cleanColor(value),remember=custom===undefined?undefined:cleanColor(custom);
      if(!highlight||(custom!==undefined&&!remember))return;
      const state=store.read();
      if(highlight===state.highlightColor&&(remember===undefined||remember===state.customHighlightColor))return;
      store.set({...state,highlightColor:highlight,...(remember?{customHighlightColor:remember}:{})});
    },
    theme:()=>{const state=store.read(),custom=state.presets.find(p=>p.id===state.selected);
      return custom?customTheme(custom):themes[isTheme(state.selected)?state.selected:'light'];}
  };
}

