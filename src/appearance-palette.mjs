// Pure derived chrome. Custom paper and text remain exactly the user's choices.
// Saved profile v1 (including base) is unchanged; only UI colors are derived.
const hex=/^#[0-9a-f]{6}$/i;
const rgb=c=>[1,3,5].map(i=>parseInt(c.slice(i,i+2),16));
const format=c=>'#'+c.map(x=>Math.round(x).toString(16).padStart(2,'0')).join('');
export const mix=(a,b,t)=>format(rgb(a).map((v,i)=>v+(rgb(b)[i]-v)*t));
export function colorContrast(a,b){
 const lum=c=>rgb(c).map(x=>x/255).map(x=>x<=.04045?x/12.92:((x+.055)/1.055)**2.4).reduce((sum,x,i)=>sum+x*[.2126,.7152,.0722][i],0);
 const x=lum(a),y=lum(b);return (Math.max(x,y)+.05)/(Math.min(x,y)+.05);
}
const black='#000000',white='#ffffff';
const best=(c)=>colorContrast(c,black)>=colorContrast(c,white)?black:white;
// Ensure a shared role works against its assigned background(s).
const readable=(candidate,backgrounds,target=4.5)=>{
 const ratio=c=>Math.min(...backgrounds.map(b=>colorContrast(c,b)));
 if(ratio(candidate)>=target)return candidate;
 const end=ratio(black)>=ratio(white)?black:white;
 for(let i=1;i<=100;i++){const c=mix(candidate,end,i/100);if(ratio(c)>=target)return c}
 return end;
};
export const chromeRoles=['--page','--ink','--work','--footer','--line','--chip','--dim','--shell','--shell-ink','--muted','--shell-input','--shell-hover','--shell-active','--shell-line','--shell-badge','--shell-badge-ink','--accent','--brand-ink','--focus','--link','--fold'];
export function customChrome(paper,text){
 if(!hex.test(paper)||!hex.test(text))throw new TypeError('Expected six-digit hex colors');
 const dark=best(paper)===white,extreme=dark?white:black,shade=dark?black:white;
 // Small tonal shifts keep the same hue family, including custom saturated
 // colors. Near WCAG's mid-luminance threshold, avoid ambiguous chrome shades.
 const tone=(amount)=>{
  const candidate=dark?mix(paper,white,amount*.45):mix(paper,black,amount);
  const fallback=mix(paper,shade,amount);
  return colorContrast(candidate,extreme)>=4.65?candidate:fallback;
 };
 const work=tone(dark?.11:.07),footer=dark?tone(.18):mix(paper,white,.08);
 const shell=tone(dark?.07:.13),input=tone(dark?.19:.045);
 const hover=tone(dark?.20:.025),active=tone(dark?.24:.055);
 const chip=tone(dark?.24:.11),badge=tone(dark?.14:.08);
 const chromeBg=[paper,work,footer,chip],shellBg=[shell,input,hover,active,badge];
 const ink=readable(text,chromeBg),shellInk=readable(text,shellBg);
 const dim=readable(mix(ink,footer,.28),chromeBg);
 const muted=readable(mix(shellInk,shell,.24),shellBg);
 const focus=readable(mix(text,extreme,.28),[...chromeBg,...shellBg],3);
 const accent=readable(mix(paper,extreme,.72),[shell],3);
 const brand=best(accent);
 const link=readable(mix(text,extreme,.28),[paper]);
 /** @type {'dark'|'light'} */
 const scheme=dark?'dark':'light';
 return {scheme,tokens:{
  '--page':paper,'--ink':ink,'--work':work,'--footer':footer,'--line':mix(footer,ink,.22),'--chip':chip,
  '--dim':dim,'--shell':shell,'--shell-ink':shellInk,'--muted':muted,'--shell-input':input,
  '--shell-hover':hover,'--shell-active':active,'--shell-line':mix(shell,shellInk,.26),'--shell-badge':badge,
  '--shell-badge-ink':readable(shellInk,[badge]),'--accent':accent,'--brand-ink':brand,
  '--focus':focus,'--link':link,'--fold':mix(paper,black,.62)
 }};
}
export function applyChrome(el,palette){
 for(const role of chromeRoles){
   if(palette)el.style.setProperty(role,palette.tokens[role]);else el.style.removeProperty(role);
 }
 if(palette)el.style.colorScheme=palette.scheme;else el.style.removeProperty('color-scheme');
}
