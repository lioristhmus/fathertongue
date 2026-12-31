import { chars, LIMITS, videoSite } from '../../shared/protocol.ts';
import { inlineInput } from '../../shared/inline.ts';
export const OWN = 'data-fathertongue';
const BLOCK = 'h1,h2,h3,h4,h5,h6,p,li,blockquote,[role="heading"],[role="paragraph"]';
const MAIN = 'main,[role="main"]';
const ARTICLE = 'article,[role="article"],[itemprop~="articleBody"]';
const BLUESKY_PROSE = '[data-testid="postText"],[data-testid="profileHeaderDescription"]';
const PROTECTED = 'code,math,.katex';
const service = videoSite(location.href);
// X also renders posts without test IDs. Limit the alternate selector to
// language-tagged, pre-wrapped prose in a post, never a player or a control.
const X_POST = '[data-testid="tweetText"], article div[dir="auto"][lang].whitespace-pre-wrap';
const YOUTUBE_PROSE = [
  'ytd-watch-metadata h1', '#title h1', '#description-inline-expander #attributed-snippet-text',
  '#description-inline-expander #expanded yt-attributed-string', 'ytd-text-inline-expander #attributed-snippet-text',
  '#description-inline-expander #plain-snippet-text', '#description-inline-expander #description-text',
  'ytd-comment-view-model #content-text', 'ytd-comment-renderer #content-text',
  'yt-attributed-string#content-text',
  'a#video-title', 'a#video-title-link', '.yt-lockup-metadata-view-model__title',
  'main h1', 'main h2', 'main p', 'main [role="paragraph"]'
].join(',');
// Never let ordinary page jobs (including cloud and selection) also ingest
// captions, transcripts, video controls or other text inside the player.
const MEDIA = [
  'video', 'audio', 'track', '#movie_player', '.html5-video-player', '.ytp-caption-segment',
  '.ytp-caption-window-container', '.caption-window', '[class*="ytp-caption-"]',
  '[data-testid="videoPlayer"]', '[data-testid="videoComponent"]', 'article [role="group"]:has(video)',
  '[target-id*="transcript" i]', '[id*="transcript" i]', '[class*="transcript" i]',
  'ytd-transcript-renderer', 'ytd-transcript-segment-list-renderer', 'ytd-transcript-segment-renderer',
  'transcript-segment-view-model', 'yt-transcript-renderer', 'ytd-video-description-transcript-section-renderer'
].join(',');
const EXCLUDED = (service ? MEDIA + ',' : '') + `input,textarea,select,option,button,form,[contenteditable]:not([contenteditable="false"]),script,style,noscript,template,pre,svg,canvas,iframe,table,nav,header,footer,aside,[role="menu"],[role="menubar"],[role="navigation"],[role="complementary"],[role="toolbar"],[role="tablist"],[role="search"],[role="status"],[translate="no"],[${OWN}]`;
export function visible(element: Element, allowProtected = false) {
  if (element.closest(allowProtected ? EXCLUDED : `${EXCLUDED},${PROTECTED}`)) return false;
  for (let e: Element | null = element; e; e = e.parentElement) {
    if (e.hasAttribute('hidden') || e.getAttribute('aria-hidden') === 'true') return false;
    const style = getComputedStyle(e);
    if (style.display === 'none' || ['hidden', 'collapse'].includes(style.visibility) || style.opacity === '0') return false;
  }
  return element.getClientRects().length > 0;
}
export const replacements = new WeakMap<Text, { source: string; value: string }>();
export type Run = { node: Text | Element; source: string; original?: string; protected?: boolean; lineBreak?: boolean };
export const projections = new WeakMap<Element, { text: string; runs: Run[]; valid: () => boolean }>();
export function originalText(node: Text) {
  const old = replacements.get(node);
  return old && node.data === old.value ? old.source : node.data;
}
export function protectedText(element: Element) {
  if (element.tagName !== 'CODE') return (element.querySelector('annotation[encoding="application/x-tex"]') ?? element).textContent ?? '';
  let text = '';
  const walk = document.createTreeWalker(element, NodeFilter.SHOW_TEXT);
  let node: Node | null;
  while ((node = walk.nextNode())) if (node.parentElement && visible(node.parentElement, true)) {
    text += node.textContent ?? '';
    if (text.length > 8000) break;
  }
  return text;
}
export function textOf(element: Element) {
  if (!visible(element)) return '';
  const projected = projections.get(element);
  if (projected?.valid()) return projected.text;
  return sourceText(sourceRuns(element, false));
}
function sourceText(runs: Run[]) {
  let text = '';
  for (const run of runs) {
    if (run.protected) continue;
    text += run.lineBreak ? run.source : run.source.replace(/\s+/g, ' ');
    if (text.length > 8000) return '';
  }
  return text.replace(/ +/g, ' ').replace(/^ | $/gm, '');
}
export function preservesNewlines(element: Element) {
  const { whiteSpace, whiteSpaceCollapse } = getComputedStyle(element);
  return ['pre', 'pre-wrap', 'pre-line', 'break-spaces'].includes(whiteSpace) ||
    ['preserve', 'preserve-breaks', 'break-spaces'].includes(whiteSpaceCollapse);
}
function sourceRuns(element: Element, includeProtected = true) {
  const runs: Run[] = [];
  const walker = document.createTreeWalker(element, NodeFilter.SHOW_TEXT | NodeFilter.SHOW_ELEMENT);
  let node: Node | null;
  while ((node = walker.nextNode())) {
    if (node instanceof Text && node.parentElement && visible(node.parentElement)) {
      const original = originalText(node);
      if (/[\r\n]/.test(original) && preservesNewlines(node.parentElement)) {
        for (const part of original.split(/((?:\r\n?|\n)+)/)) {
          if (part) runs.push({ node, source: part.replace(/\r\n?/g, '\n'), original, lineBreak: part.startsWith('\r') || part.startsWith('\n') });
        }
      } else runs.push({ node, source: original });
    } else if (node instanceof Element && node.tagName === 'BR' && visible(node)) {
      runs.push({ node, source: '\n', lineBreak: true });
    } else if (includeProtected && node instanceof Element && node.matches(PROTECTED) && !node.parentElement?.closest(PROTECTED) && visible(node, true)) {
      runs.push({ node, source: protectedText(node), protected: true });
    }
  }
  return runs;
}
export type Line = { start: number; end: number; input: string; translatable: boolean };
export type Block = { element: HTMLElement; text: string; input: string; runs: Run[]; lines: Line[] };

function translationLines(runs: Run[], preserveInlineSpaces: boolean) {
  const lines: Line[] = [];
  const parts: string[] = [];
  let start = 0;
  function addLine(end: number) {
    if (start === end) return;
    const line = runs.slice(start, end);
    const text = line.map(run => {
      if (run.protected) return run.node instanceof Element && run.node.tagName === 'CODE' ? '[code]' : '[math]';
      const normalized = run.source.replace(/\s+/g, ' ');
      return preserveInlineSpaces && line.length > 1 ? normalized : normalized.trim();
    });
    parts.push(...text);
    lines.push({ start, end, input: inlineInput(text), translatable: line.some(run => !run.protected && /\p{L}/u.test(run.source)) });
  }
  for (const [index, run] of runs.entries()) {
    if (!run.lineBreak) continue;
    addLine(index);
    parts.push(run.source);
    start = index + 1;
  }
  addLine(runs.length);
  return { input: inlineInput(parts), lines };
}
export function declaredLanguage(element: HTMLElement, includePageLanguage = true) {
  // The interface language on these feeds does not describe unlabeled posts.
  const socialProse = service === 'x' && element.matches(X_POST)
    || service === 'youtube'
    || location.hostname === 'bsky.app' && element.matches(BLUESKY_PROSE);
  if (socialProse) return element.getAttribute('lang');
  const source = element.closest('[lang]');
  if (!includePageLanguage && (source === document.documentElement || source === document.body)) return undefined;
  return source?.getAttribute('lang');
}
function hasBlockChild(element: Element): boolean {
  return [...element.children].some(child => {
    if (child.matches(PROTECTED) || !/\p{L}/u.test(child.textContent ?? '')) return false;
    const display = getComputedStyle(child).display;
    // A display:contents wrapper does not form a box but can contain one.
    return display === 'contents' ? hasBlockChild(child) : !display.startsWith('inline') && visible(child);
  });
}
function generalBlocks() {
  const main = [...document.querySelectorAll<HTMLElement>(MAIN)].filter(element => visible(element));
  const articles = main.length ? [] : [...document.querySelectorAll<HTMLElement>(ARTICLE)].filter(element => visible(element));
  const roots = main.length ? main : articles.length ? articles : [document.body];
  const elements = new Set<HTMLElement>();
  const generic = new Set<HTMLElement>();
  for (const root of roots) {
    const landmark = root !== document.body;
    const candidates = [...root.querySelectorAll<HTMLElement>(`div,section,span,${ARTICLE}`)];
    if (landmark) candidates.unshift(root);
    for (const element of candidates) {
      if (element.closest(`${BLOCK},a,[role="button"],[role="link"]`) || element.querySelector(BLOCK) || !visible(element) || hasBlockChild(element)) continue;
      const text = textOf(element);
      const length = chars(text);
      // Accept shorter sentences when a content landmark and a block box
      // distinguish them from incidental inline labels.
      const shortSentence = landmark && length >= 18 && /[.!?。！？…]["'”’)]?$/u.test(text) && !getComputedStyle(element).display.startsWith('inline');
      if (length <= 4000 && (length >= 80 || shortSentence)) generic.add(element);
    }
    for (const element of root.querySelectorAll<HTMLElement>(BLOCK)) elements.add(element);
  }
  for (const element of generic) {
    // Keep inline spans together with their surrounding prose.
    let parent = element.parentElement;
    while (parent && !generic.has(parent)) parent = parent.parentElement;
    if (!parent) elements.add(element);
  }
  return [...elements];
}
export function blockElements(targetLanguage: string) {
  if (service) {
    const selector = service === 'x' ? X_POST : YOUTUBE_PROSE;
    return [...document.querySelectorAll<HTMLElement>(selector)].filter(element =>
      !element.closest(MEDIA) && !element.querySelector(MEDIA) &&
      !element.querySelector(selector) && element.lang.toLowerCase().split('-')[0] !== targetLanguage);
  }
  const prose = location.hostname === 'bsky.app' ? BLUESKY_PROSE : undefined;
  if (prose) {
    return [...document.querySelectorAll<HTMLElement>(`:is(${MAIN}) :is(${prose})`)].filter(element =>
      element.lang.toLowerCase().split('-')[0] !== targetLanguage);
  }
  return generalBlocks();
}
export function inViewport(element: HTMLElement) {
  const r = element.getBoundingClientRect();
  return r.bottom > 0 && r.top < innerHeight && r.right > 0 && r.left < innerWidth;
}
export function extract(elements: HTMLElement[], preserveInlineSpaces = false) {
  const found: Block[] = [];
  let skipped = 0;
  for (const element of elements) {
    if (element.querySelector(BLOCK) || (service && element.querySelector(MEDIA)) || !visible(element)) { skipped++; continue; }
    const projected = projections.get(element);
    const existing = projected?.valid() ? projected : undefined;
    const source = existing?.runs ?? sourceRuns(element);
    const text = existing?.text ?? sourceText(source);
    if (chars(text) < 3 || chars(text) > LIMITS.batchChars || !/\p{L}/u.test(text)) { skipped++; continue; }
    const runs = source.filter(run => run.lineBreak || run.source.trim());
    // Literal protocol markers are left untouched rather than ambiguously mapped.
    if (runs.some(r => r.source.length > 8000 || !r.protected && /<\/?ft\d+>/.test(r.source))) { skipped++; continue; }
    // Line boundaries stay in the page, along with code and formulas.
    const { input, lines } = translationLines(runs, preserveInlineSpaces);
    if (lines.reduce((size, line) => size + chars(line.input), 0) > LIMITS.batchChars) { skipped++; continue; }
    found.push({ element, text, input, runs, lines });
  }
  const distance = (e: HTMLElement) => { const r = e.getBoundingClientRect(); return r.bottom >= 0 && r.top <= innerHeight ? 0 : Math.min(Math.abs(r.top), Math.abs(r.bottom - innerHeight)); };
  found.sort((a, b) => distance(a.element) - distance(b.element));
  return { blocks: found, skipped };
}
export function selectedText() {
  const selection = window.getSelection();
  if (!selection?.rangeCount || selection.isCollapsed) return '';
  const range = selection.getRangeAt(0), root = range.commonAncestorContainer;
  const nodes: Node[] = [];
  if (root.nodeType === Node.TEXT_NODE) nodes.push(root);
  else { const walk = document.createTreeWalker(root, NodeFilter.SHOW_TEXT); let n; while ((n = walk.nextNode())) if (range.intersectsNode(n)) nodes.push(n); }
  let text = '';
  for (const node of nodes) {
    if (!node.parentElement || !visible(node.parentElement)) continue;
    const raw = node.textContent ?? '';
    text += raw.slice(node === range.startContainer ? range.startOffset : 0, node === range.endContainer ? range.endOffset : raw.length);
    if (chars(text) > 4000) return '';
  }
  return text.replace(/\s+/g, ' ').trim();
}
