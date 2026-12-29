import * as CFI from 'foliate-js/epubcfi.js';

// A layout-only repair for reflowable books, including older converted copies.
// Ignore inserted spans in both directions so saved offsets still address the
// original text, including a selection crossing the title/body boundary.
const wrappers = new WeakSet(), repaired = new WeakSet();
const filter = node => wrappers.has(node) ? 3 : 1;
export function preserveChapterOffsets(view) {
  const get = view.getCFI.bind(view), resolve = view.resolveCFI.bind(view);
  view.getCFI = (index, range) => range && repaired.has(range.startContainer.ownerDocument)
    ? CFI.joinIndir(get(index), CFI.fromRange(range, filter)) : get(index, range);
  view.resolveCFI = cfi => {
    const result = resolve(cfi);
    if (typeof result?.anchor !== 'function') return result;
    return {...result, anchor(doc) {
      if (!repaired.has(doc)) return result.anchor(doc);
      const parts = CFI.parse(cfi);
      (parts.parent ?? parts).shift();
      return CFI.toRange(doc, parts, filter);
    }};
  };
}

const label = /^\s*Chapter\s+(?:\d{1,4}|[IVXLCDM]+|(?:twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety)(?:[- ](?:one|two|three|four|five|six|seven|eight|nine))?|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen)\b[.:]?/iu;
const small = /^(?:a|an|and|as|at|by|for|from|in|into|of|on|or|the|to|with)$/;
const capital = /^[“"‘']?[\p{Lu}\d]/u;
function titleCase(words) {
  return words.length > 0 && words.length <= 14 && capital.test(words[0]) &&
    capital.test(words.at(-1)) && words.every(w => (capital.test(w) || small.test(w)) && !/[.!;,]$/.test(w));
}
function titleEnd(text) {
  // OCR often merges a two-line question and its parenthetical subtitle
  // with the opening sentence. Keep the entire subtitle before splitting.
  const question = text.slice(0,240).match(/^\s*[^.!?()“"]{1,125}[?!](?:\s*\([^()]{1,100}\))?(?=\s+[“"‘']?[\p{Lu}\d]|$)/u);
  if (question && capital.test(text.trimStart())) return question[0].length;
  const words = [...text.slice(0,240).matchAll(/\S+/gu)];
  if (!words.length) return 0;
  if (text.length <= 100 && titleCase(words.map(w=>w[0]))) return text.length;
  for (let i=1; i<=14 && i+2<words.length; i++) {
    const lead=words[i][0], next=words[i+1][0];
    if (!capital.test(lead) || !/^\p{Ll}/u.test(next) || small.test(next) && !/^(About|It|I|He|She|They|We|This|That|There|When|In|On|At|As|For|From|One)$/.test(lead)) continue;
    if (titleCase(words.slice(0,i).map(w=>w[0]))) return words[i].index;
  }
  return 0;
}

function wrapStart(p, count, kind) {
  const doc=p.ownerDocument, span=doc.createElementNS('http://www.w3.org/1999/xhtml','span');
  span.setAttribute('data-luma-chapter',kind);
  if (kind==='title') {
    span.setAttribute('role','heading');
    span.setAttribute('aria-level','1');
  }
  // Move only whole inline elements or a prefix of a direct text node.
  // Never clone link IDs, flatten italics, or split a nested selection anchor.
  const nodes=[];
  for (const child of p.childNodes) {
    if (!count) break;
    const n=child.textContent.length;
    if (n>count) {
      if (child.nodeType!==3) return false;
      child.splitText(count);
    }
    nodes.push(child);
    count-=Math.min(count,n);
  }
  if (count) return false;
  span.append(...nodes);
  p.prepend(span);
  wrappers.add(span);
  repaired.add(doc);
  return true;
}

function freshPage(el) {
  // Keep the PDF page anchor on the same screen as the chapter it names.
  const prev=el.previousElementSibling;
  const start=prev?.matches('[role="doc-pagebreak"]:empty') ? prev : el;
  if (start.previousElementSibling || start.previousSibling?.textContent?.trim() ||
      start.parentElement?.matches('section:not(:first-child),article:not(:first-child)'))
    start.setAttribute('data-luma-chapter-start','');
}

export function formatChapters(doc) {
  for (const h of doc.querySelectorAll('h1,h2,h3,[role="doc-chapter"]')) {
    if (h.closest('nav,aside,li,table,blockquote')) continue;
    const block=h.parentElement?.matches('div[id^="heading-"]') ? h.parentElement : h;
    const prev=block.previousElementSibling;
    if (prev?.matches('p.kicker') || (prev?.matches('p') &&
        label.test(prev.textContent) && !prev.textContent.replace(label,'').trim())) continue;
    if (h.matches('[role="doc-chapter"],h1.heading') || label.test(h.textContent)) freshPage(block);
  }
  for (const p of doc.querySelectorAll('p:not([data-luma-opening])')) {
    const text=p.textContent, match=label.exec(text.slice(0,64));
    if (!match) continue;
    if (p.closest('nav,aside,blockquote,li,table,pre,code,footer,header') ||
        p.querySelector('a,img,svg,code,br,math')) continue;
    const n=match[0].length, rest=text.slice(n);
    if (!rest.trim()) {
      const next=p.nextElementSibling;
      if (next?.matches('p') && !next.querySelector('a,br,img,code') && !label.test(next.textContent)) {
        const end=titleEnd(next.textContent);
        if (end && end===next.textContent.length) next.setAttribute('data-luma-chapter','title');
        else if (end && wrapStart(next,end,'title')) next.setAttribute('data-luma-opening','');
      }
      freshPage(p);
      p.setAttribute('data-luma-chapter','label');
      continue;
    }
    if (!/^\s/.test(rest) || !/^(CHAPTER|Chapter)\s/.test(match[0].trim())) continue;
    // Avoid interpreting references like "Chapter One explains ..." as titles.
    const end=titleEnd(rest);
    if (!end) {
      // A clear uppercase marker is enough to paginate, even when the
      // remaining title cannot safely be separated from body text.
      if (/^CHAPTER\s/.test(match[0].trim()) && capital.test(rest.trimStart()) &&
          !/\.{3,}/.test(text) && wrapStart(p,n,'label')) {
        freshPage(p);
        p.setAttribute('data-luma-opening','');
      }
      continue;
    }
    if (!wrapStart(p,n+end,'title')) continue;
    freshPage(p);
    const title=p.firstElementChild;
    if (wrapStart(title,n,'label')) p.prepend(title.firstElementChild);
    p.setAttribute('data-luma-opening','');
  }
}

export const chapterCSS = `
body [data-luma-chapter-start]{break-before:column!important}
body [role="doc-pagebreak"][data-luma-chapter-start]{display:block!important;height:0;break-after:avoid}
body p[data-luma-opening]{text-indent:0!important;break-inside:auto}
body [data-luma-chapter],body h1.heading,body h2.heading,body p.kicker{
  display:block!important;text-indent:0!important;font-weight:700!important;
  line-height:1.22!important;text-wrap:balance;break-inside:avoid;break-after:avoid;
}
body [data-luma-chapter],body p.kicker,body h1.heading{text-align:center!important}
body [data-luma-chapter="label"],body p.kicker{
  font-size:.86em!important;letter-spacing:.15em!important;text-transform:uppercase;
  margin:1.6em auto .8em!important;
}
body [data-luma-chapter="title"],body h1.heading{
  font-size:1.85em!important;letter-spacing:normal!important;margin:0 auto 1.05em!important;
}
body h2.heading{font-size:1.35em!important;margin:1.35em 0 .65em!important}
body [data-luma-chapter="title"]+p,body h1.heading+p{text-indent:0!important}
`;
