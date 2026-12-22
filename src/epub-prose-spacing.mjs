// Some pan-Unicode fonts draw curly apostrophes one full em wide, even in
// English. Let the selected face supply its proportional forms (OpenType
// 'pwid'); do not replace the font, edit characters, or wrap text nodes.
export const proseWidthCSS = ':where([data-luma-latin-widths]){font-variant-east-asian:proportional-width}';

const eligible = 'p,li,dt,dd,figcaption,h1,h2,h3,h4,h5,h6';
const protectedContent = 'pre,code,kbd,samp,math,svg,ruby,[contenteditable="true"]';
const eastAsian = /[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Hangul}\p{Script=Bopomofo}]/u;
const latinQuote = /(?:[\p{Script=Latin}\p{M}][’‘“”]|[’‘“”][\p{Script=Latin}])/u;

/** @param {Document} doc Reflowable book section; never a fixed-layout page. */
export function markLatinProse(doc) {
  for (const block of doc.querySelectorAll(eligible)) {
    // Respect publisher settings for East Asian and mixed-script paragraphs,
    // code listings and ruby. Leave nested prose blocks to their own test.
    if (block.closest(protectedContent) || block.matches(':lang(ja),:lang(ko),:lang(zh)') ||
        block.querySelector(protectedContent + ',' + eligible + ',[lang]:is(:lang(ja),:lang(ko),:lang(zh))')) continue;
    const text = block.textContent || '';
    if (latinQuote.test(text) && !eastAsian.test(text)) block.setAttribute('data-luma-latin-widths', '');
  }
}
