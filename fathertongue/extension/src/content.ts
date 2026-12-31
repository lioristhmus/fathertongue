import { restrictedService, AppError, JobResultSchema, LanguageTag, LIMITS, LAYA_MODEL, LAYA_PLAN_PREFIX, MACOS_MODEL, PROMPT_VERSION, chars, isLocalModel, requestId } from '../../shared/protocol.ts';
import type { JobInput, ViewMode } from '../../shared/protocol.ts';
import { inlineOrder, inlineParts } from '../../shared/inline.ts';
import { blockElements, declaredLanguage, extract, inViewport, selectedText, textOf } from './extract.ts';
import type { Block, Line } from './extract.ts';
import { loading, render, localizeLoader } from './render.ts';
import { watchContentLanguage } from './i18n.ts';
import { activityOf } from './translation-state.ts';
import type { Activity } from './translation-state.ts';

type Start = { sessionId: string; model: JobInput['model']; targetLanguage: JobInput['targetLanguage']; action: string; viewMode: ViewMode };

function joinLines(block: Block, output: Map<Line, string>) {
  const fragments: string[] = [];
  let index = 0;
  const tagged = (id: number, text: string) => `<ft${id}>${text}</ft${id}>`;
  for (const line of block.lines) {
    const text = line.translatable ? output.get(line) : line.input;
    if (text === undefined) return;
    if (line.start === 0 && line.end === block.runs.length) return text;
    while (index < line.start) {
      fragments.push(tagged(index, block.runs[index]!.source));
      index++;
    }
    const parts = inlineParts(line.input, text);
    const count = line.end - line.start;
    if (parts?.length !== count) throw new Error('OUTPUT_INVALID');
    const order = count === 1 ? [0] : inlineOrder(text);
    for (const id of order) fragments.push(tagged(line.start + id, parts[id]!));
    index = line.end;
  }
  while (index < block.runs.length) {
    fragments.push(tagged(index, block.runs[index]!.source));
    index++;
  }
  return fragments.join('');
}

// Programmatic reinjection must not install a second listener or start a second queue.
const marker = globalThis as typeof globalThis & { fathertongueInstalled?: boolean };
// Also check inside the document in case it navigated between the tab
// check and injection. Never install observers or inspect text there.
if (!restrictedService(location.href) && !marker.fathertongueInstalled) {
  marker.fathertongueInstalled = true;
  const state = { running: false, watching: false, stopping: false, done: 0, extracted: 0, skipped: 0, hidden: false, error: '', selectionText: '', viewMode: 'replace' as ViewMode, retryAt: undefined as number | undefined };
  const translations = new Map<HTMLElement, { key: string; model: string; view: ReturnType<typeof render> }>();
  const loaders = new Map<HTMLElement, () => void>();
  const cache = new Map<string, string>();
  const viewport = new Set<HTMLElement>(), observed = new Set<HTMLElement>(), seen = new Set<HTMLElement>();
  let observer: IntersectionObserver | undefined, scanTimer: ReturnType<typeof setTimeout> | undefined, firstBatch = true;
  let pendingStop: Promise<void> | undefined;
  let cacheBytes = 0, epoch = 0, url = location.href, activeId = '', session: Start | undefined;
  let reported: Activity | undefined;
  let countedPage: string | undefined;
  let statusQueue: Promise<unknown> = Promise.resolve();
  function reportActivity() {
    if (!session || location.href !== url) return;
    const next = activityOf(state);
    if (next === reported) return;
    reported = next;
    const start = session;
    statusQueue = statusQueue.then(() => {
      if (session === start && location.href === url) return send('PAGE_STATE', { activity: next }, start);
    }).catch(() => undefined);
  }
  const languageOf = (block: Block, start: Start) => (start.model === MACOS_MODEL || start.model === LAYA_MODEL || start.model.startsWith(LAYA_PLAN_PREFIX)) ? LanguageTag.safeParse(declaredLanguage(block.element)).data : undefined;
  const cacheKey = (text: string, start: Start, language?: string) => JSON.stringify([PROMPT_VERSION, start.model, start.targetLanguage, text, language]);
  const completed = () => {
    if (!session) return 0;
    const prefix = JSON.stringify([PROMPT_VERSION, session.model, session.targetLanguage]).slice(0, -1) + ',';
    return [...translations.values()].filter(item => item.key.startsWith(prefix)).length;
  };
  const remember = (key: string, value: string) => {
    const bytes = new TextEncoder().encode(key + value).length;
    if (bytes > 2 * 1024 * 1024 || cache.has(key)) return;
    cache.set(key, value); cacheBytes += bytes;
    while (cache.size > 500 || cacheBytes > 2 * 1024 * 1024) { const first = cache.keys().next().value!; cacheBytes -= new TextEncoder().encode(first + cache.get(first)).length; cache.delete(first); }
  };
  async function send(type: string, data: object, start = session!) {
    const reply = await chrome.runtime.sendMessage({ type, sessionId: start.sessionId, ...data });
    if (!reply?.ok) throw new AppError(reply?.error ?? 'CONNECTION_FAILED', 400, false, reply?.retryAt);
    return reply.data;
  }
  function showLoader(element: HTMLElement) {
    if (!loaders.has(element)) loaders.set(element, loading(element));
  }
  function hideLoader(element: HTMLElement) {
    loaders.get(element)?.();
    loaders.delete(element);
  }
  function clearLoaders() {
    for (const remove of loaders.values()) remove();
    loaders.clear();
  }
  function markWaiting(elements: HTMLElement[], start: Start) {
    if (document.hidden || location.href !== url) return;
    for (const block of extract(elements.filter(inViewport), isLocalModel(start.model)).blocks) {
      const key = cacheKey(block.input, start, languageOf(block, start));
      if (translations.get(block.element)?.key !== key && !cache.has(key)) showLoader(block.element);
    }
  }
  function unwatch() {
    state.watching = false; observer?.disconnect(); observer = undefined;
    viewport.clear(); observed.clear();
    clearLoaders();
    if (scanTimer) clearTimeout(scanTimer);
    scanTimer = undefined;
  }
  function observeBlocks() {
    if (!observer || !session) return;
    const elements = new Set(blockElements(session.targetLanguage));
    for (const element of observed) if (!elements.has(element)) { observer.unobserve(element); observed.delete(element); viewport.delete(element); hideLoader(element); }
    for (const element of elements) if (!observed.has(element)) { observed.add(element); observer.observe(element); }
  }
  function schedule() {
    if (!state.watching || state.running || state.stopping || scanTimer || document.hidden || location.href !== url) return;
    const run = epoch, start = session!;
    scanTimer = setTimeout(() => { scanTimer = undefined; if (run === epoch && state.watching && !state.running && !state.stopping && !document.hidden) void process(start, run); }, 80);
  }
  function stop() {
    return pendingStop ??= stopCurrent().finally(() => { pendingStop = undefined; });
  }
  async function stopCurrent() {
    state.stopping = true;
    epoch++; state.running = false; unwatch();
    reportActivity();
    if (activeId && session) {
      const id = activeId, start = session;
      await send('PAGE_CANCEL', { requestId: id }, start).catch(() => undefined);
      // Retrieve the terminal state to release the trusted session's active-job marker.
      for (let i = 0; i < 4; i++) {
        const result = await send('PAGE_RESULT', { requestId: id }, start).catch(() => undefined);
        if (!result || ['completed', 'failed', 'cancelled', 'unknown'].includes(result.status)) break;
        await new Promise(r => setTimeout(r, 250));
      }
      if (activeId === id) activeId = '';
    }
    state.stopping = false;
    reportActivity();
  }
  async function translate(segments: JobInput['segments'], start: Start, run: number) {
    activeId = requestId(); const id = activeId;
    await send('PAGE_JOB', { input: { requestId: id, model: start.model, targetLanguage: start.targetLanguage, segments } }, start);
    const end = Date.now() + 75_000;
    while (Date.now() < end) {
      if (run !== epoch || location.href !== url) throw new Error('SESSION_INVALID');
      const result = JobResultSchema.parse(await send('PAGE_RESULT', { requestId: id }, start));
      if (run !== epoch || location.href !== url) throw new Error('SESSION_INVALID');
      if (['completed', 'failed', 'cancelled', 'unknown'].includes(result.status)) {
        if (activeId === id) activeId = '';
        if (result.status !== 'completed') throw new AppError(result.error ?? 'UPSTREAM_FAILED', 400, false, result.retryAt);
        const output = result.translations;
        if (!output || output.length !== segments.length || new Set(output.map(s => s.id)).size !== segments.length || output.some(s => !segments.some(x => x.id === s.id))) throw new Error('OUTPUT_INVALID');
        return output;
      }
      if (run !== epoch || location.href !== url) throw new Error('SESSION_INVALID');
      await new Promise(r => setTimeout(r, document.hidden ? 1000 : 250));
    }
    throw new Error('ACCEPTANCE_UNKNOWN');
  }
  const apply = (block: Block, text: string, start: Start) => {
    if (!block.element.isConnected || textOf(block.element) !== block.text || block.runs.some(run => !block.element.contains(run.node))) { state.skipped++; return; }
    translations.get(block.element)?.view.remove();
    if ((start.model === MACOS_MODEL || start.model === LAYA_MODEL || start.model.startsWith(LAYA_PLAN_PREFIX)) && text === block.input) { translations.delete(block.element); state.skipped++; state.done = completed(); return; }
    translations.set(block.element, { key: cacheKey(block.input, start, languageOf(block, start)), model: start.model, view: render(block, text, state.hidden, start.targetLanguage, state.viewMode, isLocalModel(start.model)) });
    state.done = completed();
    // One rendered page per document/SPA session. Scrolling, view changes and
    // selection-only jobs do not generate extra events. Older bridges can ignore it.
    if (countedPage !== start.sessionId) {
      countedPage = start.sessionId;
      void send('PAGE_TRANSLATED', {}, start).catch(() => undefined);
    }
  };
  async function translateBlocks(batch: Block[], start: Start, run: number) {
    const output = new Map<Line, string>();
    const lines = batch.flatMap(block => block.lines.filter(line => line.translatable).map(line => ({ block, line })));
    for (let offset = 0; offset < lines.length; offset += LIMITS.segments) {
      if (run !== epoch || location.href !== url || document.hidden) break;
      const chunk = lines.slice(offset, offset + LIMITS.segments).filter(({ block }) =>
        block.element.isConnected && inViewport(block.element) && viewport.has(block.element) && textOf(block.element) === block.text);
      const missing = chunk.filter(({ block, line }) => {
        const cached = cache.get(cacheKey(line.input, start, languageOf(block, start)));
        if (cached === undefined) return true;
        output.set(line, cached);
        return false;
      });
      if (!missing.length) continue;
      const translated = await translate(missing.map(({ block, line }, i) => ({
        id: `s${i}`, text: line.input, ...((start.model === MACOS_MODEL || start.model === LAYA_MODEL || start.model.startsWith(LAYA_PLAN_PREFIX)) ? {
          sourceLanguage: languageOf(block, start),
          pinnedParts: block.runs.slice(line.start, line.end).flatMap((part, id) =>
            part.node.parentElement?.closest('a,strong,em,b,i,mark,sub,sup') ? [id] : [])
        } : {})
      })), start, run);
      for (const [i, { block, line }] of missing.entries()) {
        const text = translated.find(part => part.id === `s${i}`)!.text;
        output.set(line, text);
        remember(cacheKey(line.input, start, languageOf(block, start)), text);
      }
    }
    return output;
  }
  async function process(start: Start, run: number) {
    state.running = true;
    try {
      if (start.action === 'selection') {
        const text = selectedText();
        if (!text) throw new Error('INPUT_TOO_LARGE');
        state.extracted = 1;
        reportActivity();
        const key = cacheKey(text, start);
        const result = cache.get(key) ?? (await translate([{ id: 's0', text }], start, run))[0]!.text;
        if (run === epoch && location.href === url) { state.selectionText = result; state.done = 1; remember(key, result); }
        return;
      }
      while (state.watching && !document.hidden && run === epoch && location.href === url) {
        for (const [element, old] of translations) if (!old.view.valid()) { old.view.remove(); translations.delete(element); }
        // IntersectionObserver accounts for clipped/nested scrollers. Recheck the
        // viewport before each dispatch so queued off-screen text is never sent.
        const scan = extract([...viewport].filter(element => element.isConnected && inViewport(element)), isLocalModel(start.model));
        state.skipped = scan.skipped;
        const pending: Block[] = [];
        for (const block of scan.blocks) {
          seen.add(block.element);
          const key = cacheKey(block.input, start, languageOf(block, start)), old = translations.get(block.element);
          if (old?.key === key) continue;
          const cached = cache.get(key);
          if (cached) apply(block, cached, start); else pending.push(block);
        }
        state.extracted = seen.size; state.done = completed();
        const waiting = new Set(pending.map(block => block.element));
        for (const element of loaders.keys()) if (!waiting.has(element)) hideLoader(element);
        for (const element of waiting) showLoader(element);
        const batch: Block[] = []; let size = 0;
        while (pending.length && batch.length < (firstBatch ? 1 : 3)) {
          const block = pending[0]!;
          if (!block.element.isConnected || textOf(block.element) !== block.text) { pending.shift(); hideLoader(block.element); state.skipped++; continue; }
          if (batch.length && size + chars(block.input) > 1600) break;
          batch.push(pending.shift()!); size += chars(block.input);
        }
        if (!batch.length) break;
        reportActivity();
        const output = await translateBlocks(batch, start, run);
        if (run !== epoch || location.href !== url) break;
        firstBatch = false;
        for (const block of batch) {
          hideLoader(block.element);
          const text = joinLines(block, output);
          if (text === undefined) continue;
          apply(block, text, start); remember(cacheKey(block.input, start, languageOf(block, start)), text);
        }
      }
    } catch (e) { if (run === epoch) { unwatch(); state.error = e instanceof Error ? e.message : 'UPSTREAM_FAILED'; state.retryAt = e instanceof AppError ? e.retryAt : undefined; } }
    finally { if (run === epoch) { clearLoaders(); state.running = false; reportActivity(); } }
  }
  function begin(start: Start) {
    if (state.running || state.stopping) return;
    unwatch(); session = start; reported = undefined; const run = ++epoch; url = location.href;
    state.error = ''; state.retryAt = undefined; state.selectionText = ''; state.viewMode = start.viewMode; firstBatch = true;
    if (isLocalModel(start.model) && start.action !== 'selection') {
      for (const [element, old] of translations) {
        if (old.model === start.model) continue;
        old.view.remove();
        translations.delete(element);
      }
    }
    seen.clear(); for (const element of translations.keys()) seen.add(element);
    state.done = completed(); state.extracted = seen.size; state.skipped = 0;
    if (start.action === 'selection') { void process(start, run); return; }
    // Explicit page start authorizes only visible blocks, until stop/navigation/error.
    state.watching = true;
    reportActivity();
    observer = new IntersectionObserver(entries => {
      if (run !== epoch || !state.watching) return;
      const entering: HTMLElement[] = [];
      for (const entry of entries) {
        const element = entry.target as HTMLElement;
        if (entry.isIntersecting && entry.intersectionRect.width > 0 && entry.intersectionRect.height > 0) {
          viewport.add(element); entering.push(element);
        } else { viewport.delete(element); hideLoader(element); }
      }
      markWaiting(entering, start);
      schedule();
    });
    observeBlocks();
  }
  chrome.runtime.onMessage.addListener((message, sender, respond) => {
    if (sender.id !== chrome.runtime.id) return;
    if (message.type === 'FT_STATE' || message.type === 'FT_INTERFACE_LANGUAGE') { respond({ ...state, url, model: session?.model, targetLanguage: session?.targetLanguage, allowed: true }); return; }
    if (message.type === 'FT_START') {
      // The tab can finish navigating between the worker's check and injection.
      if (message.url === location.href && !state.running && !state.stopping) void begin(message as Start);
      respond({ ...state }); return;
    }
    if (message.type === 'FT_CONTROL') {
      if (message.action === 'stop') { void stop().then(() => respond({ ...state })); return true; }
      if (message.action === 'toggle' || message.action === 'mode') {
        if (message.action === 'toggle') state.hidden = !state.hidden;
        else state.viewMode = message.viewMode;
        for (const [element, item] of translations) {
          if (item.view.valid()) item.view.show(state.viewMode, state.hidden);
          else { item.view.remove(); translations.delete(element); }
        }
      }
      else if (message.action === 'remove') { void stop(); for (const item of translations.values()) item.view.remove(); translations.clear(); cache.clear(); cacheBytes = 0; state.done = 0; state.error = ''; state.retryAt = undefined; state.selectionText = ''; }
      reportActivity();
      respond({ ...state });
    }
  });
  watchContentLanguage(() => {
    for (const { view } of translations.values()) view.localize();
    for (const node of document.querySelectorAll<HTMLElement>('[data-fathertongue="loading"]')) localizeLoader(node);
  });
  setInterval(() => {
    if (location.href !== url) { void stop(); for (const item of translations.values()) item.view.remove(); translations.clear(); cache.clear(); cacheBytes = 0; state.done = 0; url = location.href; }
  }, 500);
  addEventListener('pagehide', () => { void stop(); });
  addEventListener('scroll', schedule, { passive: true, capture: true });
  addEventListener('resize', schedule);
  document.addEventListener('visibilitychange', () => {
    if (document.hidden) clearLoaders();
    else if (state.watching && session) { markWaiting([...viewport], session); schedule(); }
  });
  let validationTimer: ReturnType<typeof setTimeout> | undefined;
  new MutationObserver(() => {
    if (validationTimer || !translations.size && !state.watching) return;
    validationTimer = setTimeout(() => {
      validationTimer = undefined;
      for (const [element, item] of translations) if (!item.view.valid()) { item.view.remove(); translations.delete(element); }
      state.done = completed();
      reportActivity();
      observeBlocks(); schedule();
    }, 150);
  }).observe(document.body, { subtree: true, childList: true, characterData: true, attributes: true, attributeFilter: ['hidden', 'aria-hidden', 'style', 'contenteditable', 'translate', 'role', 'lang', 'data-testid', 'itemprop'] });
}
