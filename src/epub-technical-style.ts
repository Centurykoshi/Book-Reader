const bright={keyword:'#ead0ff',string:'#9febbf',number:'#ffcc98',comment:'#b4c6bd',operator:'#c8dfff'};
const light={keyword:'#6e2b84',string:'#1e613f',number:'#8b4517',comment:'#505d57',operator:'#244b73'};
const rules=(scope:string,p:typeof light,important='')=>[
  ['.keyword,.tag,.boolean',p.keyword],['.string,.attr-value,.char',p.string],
  ['.number,.constant,.property',p.number],['.comment,.prolog',p.comment],
  ['.operator,.function,.method,.header-name',p.operator],
].map(([sel,color])=>scope+' .token:is('+sel+'){color:'+color+important+'}').join('');
const base='span.luma-speech{font-style:italic}blockquote.luma-quote p{margin:.4em 0;text-indent:0}pre.luma-code{box-sizing:border-box;max-inline-size:100%;overflow-x:auto;overscroll-behavior-inline:contain;touch-action:pan-x pinch-zoom;white-space:pre;tab-size:4;font-size:.88em;line-height:1.45;padding:.75em .85em;margin:1em 0;border-radius:.4em;break-inside:avoid}pre.luma-code code{font-family:ui-monospace,monospace;white-space:pre}blockquote.luma-quote{padding:.35em 1em;margin:1.15em 0;line-height:1.6;border-inline-start:3px solid;border-radius:0 .3em .3em 0}';
export const standaloneTechnicalStyle=base+'pre.luma-code{background:#edf0ee}blockquote.luma-quote{background:#f0f3ef;border-color:#809287}'+rules('.luma-code',light)+'@media(prefers-color-scheme:dark){pre.luma-code{background:#343f48;color:#f0f3f0}blockquote.luma-quote{background:#313c43;border-color:#859b91}'+rules('.luma-code',bright)+'}';
export function technicalTheme(dark:boolean,page:string,ink:string,link:string){
 const scope=':is(html,#_luma_theme_scope) body';
 return rules(scope+' .luma-code',dark?bright:light,' !important')+
   scope+' pre.luma-code,'+scope+' blockquote.luma-quote{background-color:color-mix(in srgb,'+page+' 91%,'+ink+' 9%) !important}'+
   scope+' span.luma-speech,'+scope+' span.luma-speech :is(em,strong){color:color-mix(in srgb,'+link+' 78%,'+ink+' 22%) !important}'+
   scope+' blockquote.luma-quote{border-color:color-mix(in srgb,'+link+' 70%,'+page+' 30%) !important}';
}
