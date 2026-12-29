import {chapterCSS} from './chapter-layout.mjs';
import {appearanceFamily,type AppearancePreset} from './appearance-model';
import {apostropheFallbackCSS} from './epub-apostrophe-fallback.mjs';
import {proseWidthCSS} from './epub-prose-spacing.mjs';
import {technicalTheme} from './epub-technical-style';
// Layer colors are shared by CSS, the iframe stylesheet, and PDF.js.
// The only CSS inserted in an ebook comes from these hard-coded values.
export const themes = {
  light:{label:'Light', page:'#fffef9', ink:'#202927', link:'#235c47', scheme:'light'},
  dark:{label:'Dark', page:'#20282e', ink:'#eaf2ef', link:'#9fd9c5', scheme:'dark'},
  sepia:{label:'Sepia', page:'#f3e5c8', ink:'#38291d', link:'#704527', scheme:'light'},
  rose:{label:'Rose', page:'#faeaf0', ink:'#3c2833', link:'#7c3158', scheme:'light'},
  slate:{label:'Slate', page:'#e3edf5', ink:'#203547', link:'#275f81', scheme:'light'},
} as const;
export type ThemeName=keyof typeof themes;
export type Theme={
  label:string;page:string;ink:string;link:string;scheme:'light'|'dark';
  layout?:Pick<AppearancePreset,'font'|'size'|'spacing'|'measure'|'fontFamily'|'margin'|'letterSpacing'|'wordSpacing'|'paragraphSpacing'|'alignment'>;
};
export const isTheme=(s:string|null):s is ThemeName=>s!==null&&Object.hasOwn(themes,s);

export function ebookTheme(t:Theme) {
  const l=t.layout;
  const family=l?appearanceFamily(l):'';
  const textStyle=l?`
    html { font-size:${l.size}px !important; }
    body { font-size:${l.size}px !important; line-height:${l.spacing} !important; }
    body :where(p,li,blockquote) { max-inline-size:${l.measure}ch; font-size:1rem; line-height:inherit; }
    ${l.margin!==undefined?`body { padding-inline:${l.margin}px !important; box-sizing:border-box; }`:''}
    ${l.letterSpacing!==undefined?`body :where(p,li,blockquote){letter-spacing:${l.letterSpacing}em !important;}`:''}
    ${l.wordSpacing!==undefined?`body :where(p,li,blockquote){word-spacing:${l.wordSpacing}em !important;}`:''}
    ${l.paragraphSpacing!==undefined?`body :where(p,blockquote){margin-block-end:${l.paragraphSpacing}em !important;}`:''}
    ${l.alignment?`body :where(p,li,blockquote){text-align:${l.alignment} !important;}`:''}
    ${family?`body :where(p,li,span,div,blockquote,h1,h2,h3,h4,h5,h6,em,strong){font-family:${family} !important;}`:''}
  `:'';
  return `
    html { color-scheme:${t.scheme}; background-color:${t.page} !important; color:${t.ink} !important; }
    body { margin:0; line-height:1.65; color:${t.ink} !important; background-color:transparent !important; }
    :is(html, #_luma_theme_scope) body :where(article,section,main,aside,div,p,span,blockquote,figcaption,pre,code,li,dt,dd,td,th,b,i,em,strong,small,sup,sub,h1,h2,h3,h4,h5,h6) { color:${t.ink} !important; background-color:transparent !important; }
    :is(html, #_luma_theme_scope) body :is(a,a span,a em,a strong) {color:${t.link} !important; text-decoration-color:${t.link};}
    :where(p,li,span,a,blockquote)::selection { background:#416eaa; color:#fff; }
  `+textStyle+chapterCSS+proseWidthCSS+apostropheFallbackCSS+technicalTheme(t.scheme==='dark',t.page,t.ink,t.link);
}
