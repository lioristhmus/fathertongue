import { OWN, declaredLanguage, originalText, replacements, projections, visible, protectedText, preservesNewlines } from './extract.ts';
import type { Block } from './extract.ts';
import type { ViewMode } from '../../shared/protocol.ts';
import { interfaceLocale, t } from './i18n.ts';
import { inlineParts, inlineOrder } from '../../shared/inline.ts';

const emojiFlag = new RegExp('^\\p{RGI_Emoji_Flag_Sequence}$', 'v');
export function localizeLoader(node: HTMLElement) {
  node.lang = interfaceLocale();
  node.title = t('翻訳中');
  node.setAttribute('aria-label', node.title);
}
function localeOf(tag: string | null | undefined) {
  if (tag) try {
    const locale = new Intl.Locale(tag);
    if (!['und', 'mul', 'zxx'].includes(locale.language)) return locale;
  } catch { /* The page can provide a malformed language tag. */ }
}

async function detectSourceLocale(block: Block) {
  const prose = block.text.replace(/(?:https?:\/\/|www\.)\S+|@[\p{L}\p{N}_.-]+/gu, ' ').slice(0, 2000);
  if ((prose.match(/\p{L}/gu)?.length ?? 0) < 12) return;
  try {
    const { isReliable, languages } = await chrome.i18n.detectLanguage(prose);
    const primary = languages[0];
    if (!isReliable || !primary || primary.percentage < 80) return;
    const detected = localeOf(primary.language);
    const pageLocale = localeOf(declaredLanguage(block.element));
    // Retain a regional variant from the page only if the prose agrees with it.
    return detected && pageLocale?.language === detected.language ? pageLocale : detected;
  } catch { /* Keep the fallback if language detection is unavailable. */ }
}

export function loading(element: HTMLElement) {
  const node = document.createElement('span');
  node.setAttribute(OWN, 'loading'); node.setAttribute('role', 'status'); localizeLoader(node);
  Object.assign(node.style, { display: 'inline-block', width: '0.75em', height: '0.75em', marginInlineStart: '0.4em', verticalAlign: '-0.05em', border: '2px solid currentColor', borderRightColor: 'transparent', borderRadius: '50%', boxSizing: 'border-box', opacity: '0.65', pointerEvents: 'none' });
  element.append(node);
  const animation = matchMedia('(prefers-reduced-motion: reduce)').matches ? undefined : node.animate([{ transform: 'rotate(0deg)' }, { transform: 'rotate(360deg)' }], { duration: 800, iterations: Infinity });
  return () => { animation?.cancel(); node.remove(); };
}
export function render(block: Block, text: string, hidden: boolean, language: string, mode: ViewMode, allowBilingualFallback = false) {
  const parts = inlineParts(block.input, text);
  if (!parts || parts.length !== block.runs.length) throw new Error('OUTPUT_INVALID');
  const source = inlineParts(block.input, block.input)!;
  if (block.runs.some((run, i) => (run.protected || run.lineBreak) && parts[i] !== source[i])) throw new Error('OUTPUT_INVALID');
  const links = new Set(block.runs.map(r => r.node.parentElement?.closest('a')).filter(Boolean));
  if ([...links].some(link => !block.runs.some((run, i) => link!.contains(run.node) && (run.protected || parts[i]!.trim())))) throw new Error('OUTPUT_INVALID');
  const order = parts.length === 1 ? [0] : inlineOrder(text);
  // In "Let [math] be ...", a lone Japanese object particle belongs after
  // the existing inline object. Correct only this observed, unambiguous case.
  if (language === 'ja' && /^let$/i.test(block.runs[0]?.source.trim() ?? '') && block.runs[1]?.protected && parts[0] === 'を' && order[0] === 0 && order[1] === 1) [order[0], order[1]] = [1, 0];
  const sourceChildren = (parent: Node) => [...parent.childNodes].filter(n => !(n instanceof Element && n.hasAttribute(OWN)));
  const same = (a: Node[], b: Node[]) => a.length === b.length && a.every((n, i) => n === b[i]);
  const layouts = new Map<Element, { original: Node[]; translated: Node[]; current: Node[] }>();
  let canReplace = true;
  // Sorting existing siblings preserves their objects, attributes and event listeners.
  const rank = (child: Node) => order.flatMap((id, index) => child === block.runs[id]!.node || child.contains(block.runs[id]!.node) ? [index] : []);
  for (const run of block.runs) for (let parent = run.node.parentElement; parent; parent = parent.parentElement) {
    if (!layouts.has(parent)) {
      const original = sourceChildren(parent), positions = original.map(rank);
      // A subtree must remain contiguous: do not split links or emphasized elements.
      const splitSubtree = positions.some(p => p.length && p.at(-1)! - p[0]! + 1 !== p.length);
      const movable = original.every((child, i) => positions[i]!.length || child.nodeType === Node.COMMENT_NODE || child instanceof Text && !child.data.trim());
      const units = original.filter(child => rank(child).length).sort((a, b) => rank(a)[0]! - rank(b)[0]!);
      const translated = movable ? original.map(child => rank(child).length ? units.shift()! : child) : original;
      if (splitSubtree || (!movable && positions.flat().some((p, i, all) => i && p < all[i - 1]!))) {
        if (!allowBilingualFallback) throw new Error('OUTPUT_INVALID');
        canReplace = false;
      }
      layouts.set(parent, { original, translated, current: original });
    }
    if (parent === block.element) break;
  }
  const spacers = [...layouts.values()].flatMap(l => l.original.filter((n): n is Text => n instanceof Text && !block.runs.some(r => r.node === n)).map(node => ({ node, source: node.data })));
  const node = document.createElement('div');
  node.setAttribute(OWN, 'translation'); node.lang = language; node.textContent = order.map(id => {
    const run = block.runs[id]!;
    return run.protected || run.lineBreak ? run.source : parts[id];
  }).join('');
  Object.assign(node.style, { fontSize: '1em', lineHeight: '1.7', margin: '0.45em 0 1em', paddingLeft: '0.8em', borderLeft: '2px solid #8e8e93', whiteSpace: 'pre-wrap', overflowWrap: 'anywhere', fontWeight: '400', color: 'inherit', opacity: '0.87' });
  if (block.element.tagName === 'LI') block.element.append(node); else block.element.after(node);
  const badge = document.createElement('button');
  badge.type = 'button';
  badge.setAttribute(OWN, 'badge');
  Object.assign(badge.style, { display: 'inline-block', font: 'inherit', fontFamily: '"Apple Color Emoji", "Segoe UI Emoji", "Noto Color Emoji", sans-serif', fontSize: '0.75em', color: 'inherit', background: 'transparent', border: '0', padding: '0 0.2em', marginInlineStart: '0.4em', verticalAlign: 'baseline', whiteSpace: 'nowrap', opacity: '0.75', cursor: 'pointer' });
  let currentMode = mode, pageHidden = hidden, originalShown = false;
  let sourceLocale: Intl.Locale | undefined;
  const badgeParent = () => node.hidden ? block.element : node;
  function labelBadge() {
    const locale = interfaceLocale();
    const sourceName = sourceLocale && new Intl.DisplayNames(locale, { type: 'language', fallback: 'none' }).of(sourceLocale.baseName);
    const attribution = sourceName ? t('fathertongueで翻訳（{language}）', { language: sourceName }) : t('fathertongueで翻訳');
    const label = attribution + (locale === 'ja' ? '・' : ' · ') + t(originalShown ? '訳文を表示' : '原文を表示');
    badge.lang = locale;
    badge.title = label;
    badge.setAttribute('aria-label', label);
  }
  function setBadge(locale?: Intl.Locale) {
    const region = locale?.maximize().region ?? '';
    const flag = /^[A-Z]{2}$/.test(region)
      ? String.fromCodePoint(...[...region].map(letter => 0x1f1e6 + letter.charCodeAt(0) - 65))
      : '';
    badge.textContent = emojiFlag.test(flag) ? flag : '💭';
    sourceLocale = locale;
    labelBadge();
  }
  function restore() {
    for (const run of [...block.runs, ...spacers]) {
      if (!(run.node instanceof Text)) continue;
      const old = replacements.get(run.node);
      // Keep changes made by the website after our replacement.
      if (old && run.node.data === old.value) run.node.data = old.source;
      replacements.delete(run.node);
    }
    for (const [parent, layout] of layouts) {
      if (!same(sourceChildren(parent), layout.current)) continue;
      if (!same(layout.current, layout.original)) parent.append(...layout.original);
      layout.current = layout.original;
    }
    if (node.parentElement === block.element) block.element.append(node);
    projections.delete(block.element);
  }
  function update() {
    const hide = pageHidden || originalShown;
    const replace = currentMode === 'replace' && canReplace;
    restore(); node.hidden = hide || replace;
    if (replace && !hide) {
      const values = new Map<Text, { source: string; value: string }>();
      for (const id of order) {
        const run = block.runs[id]!;
        if (!(run.node instanceof Text)) continue;
        const existing = values.get(run.node) ?? { source: run.original ?? run.source, value: '' };
        existing.value += parts![id]!;
        values.set(run.node, existing);
      }
      for (const [textNode, value] of values) {
        replacements.set(textNode, value); textNode.data = value.value;
      }
      // Source-only whitespace is restored with the source, not inserted into
      // the model's already complete target-language sentence.
      for (const { node, source } of spacers) { replacements.set(node, { source, value: '' }); node.data = ''; }
      for (const [parent, layout] of layouts) {
        if (!same(layout.original, layout.translated)) parent.append(...layout.translated);
        layout.current = layout.translated;
      }
      if (node.parentElement === block.element) block.element.append(node);
      projections.set(block.element, { text: block.text, runs: block.runs, valid });
    }
    if (pageHidden) { badge.remove(); return; }
    labelBadge();
    const parent = badgeParent();
    if (parent.lastChild !== badge) {
      const focused = document.activeElement === badge;
      parent.append(badge);
      if (focused) badge.focus({ preventScroll: true });
    }
  }
  function show(next: ViewMode, hide: boolean) {
    currentMode = next;
    pageHidden = hide;
    originalShown = false;
    update();
  }
  function valid() {
    const attached = block.element.tagName === 'LI' ? node.parentElement === block.element : node.previousSibling === block.element;
    return attached && (pageHidden || badge.parentElement === badgeParent()) && block.element.isConnected && node.isConnected &&
      visible(block.element) && spacers.every(r => originalText(r.node) === r.source) &&
      block.runs.every(run => {
        if (!block.element.contains(run.node)) return false;
        if (!(run.node instanceof Text)) return run.lineBreak ? visible(run.node) : protectedText(run.node) === run.source && visible(run.node, true);
        const parent = run.node.parentElement, source = run.original ?? run.source;
        return !!parent && visible(parent) && originalText(run.node) === source &&
          (!/[\r\n]/.test(source) || preservesNewlines(parent) === (run.original !== undefined));
      }) && [...layouts].every(([p, l]) => same(sourceChildren(p), l.current));
  }
  badge.addEventListener('click', event => {
    event.preventDefault();
    event.stopPropagation();
    if (!valid()) return;
    originalShown = !originalShown;
    update();
  });
  const locale = localeOf(declaredLanguage(block.element, false));
  setBadge(locale);
  update();
  if (!locale) void detectSourceLocale(block).then(detected => { if (detected && node.isConnected) setBadge(detected); });
  return { node, show, localize: labelBadge,
    valid,
    remove: () => { restore(); badge.remove(); node.remove(); }
  };
}
