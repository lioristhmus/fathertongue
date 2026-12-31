import { test, expect, chromium, type Page } from '@playwright/test';
import { cp, mkdtemp, rm, readFile, readdir, mkdir, writeFile } from 'node:fs/promises';
import { tmpdir, homedir } from 'node:os';
import { join, resolve } from 'node:path';
import { existsSync } from 'node:fs';
import { Budget } from '../server/src/budget.ts';
import { budgetAmount } from '../server/src/config.ts';
import { Jobs } from '../server/src/jobs.ts';
import { createServer } from 'node:http';
import { createApp } from '../server/src/http.ts';
import { digest } from '../server/src/auth.ts';
import { AppError, AUTO_ORIGINS, initialPreferences, LAYA_MODEL, MACOS_MODEL, PLAMO_DEFAULT } from '../shared/protocol.ts';
import type { JobInput } from '../shared/protocol.ts';

const testPort = Number(process.env.FATHERTONGUE_VIDEO_TEST_PORT ?? 49321);

// The browser generates the secret. This fixture stands in for approval on the Mac.
const pair: NonNullable<NonNullable<Parameters<typeof createApp>[2]>['pair']> =
  async (_, request) => ({ clients: [request] });
async function connect(page: Page) {
  await page.locator('#pair').click();
  await expect(page.locator('#paired')).toContainText('接続済み');
}

async function executable() {
  if (process.env.FATHERTONGUE_CHROME) return process.env.FATHERTONGUE_CHROME;
  for (const root of [resolve('.browser-cache'), join(homedir(), 'Library/Caches/ms-playwright')]) {
  if (process.platform === 'darwin' && existsSync(root)) {
    for (const dir of (await readdir(root)).filter(d => /^chromium-\d+$/.test(d)).sort().reverse()) {
      const path = join(root, dir, 'chrome-mac-arm64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing');
      if (existsSync(path)) return path;
    }
  }
  }
  return undefined;
}

test('unpacked extension: real permission grant, authenticated loopback, extraction, rendering and dynamic content', async () => {
  const directory = await mkdtemp(join(tmpdir(), 'fathertongue-browser-'));
  const extension = resolve(process.env.FATHERTONGUE_VIDEO_TEST_EXTENSION ?? 'dist/extension');
  const context = await chromium.launchPersistentContext(join(directory, 'profile'), { executablePath: await executable(), headless: true, viewport: { width: 1280, height: 1100 }, args: [`--disable-extensions-except=${extension}`, `--load-extension=${extension}`, '--enable-unsafe-extension-debugging'] });
  const worker = context.serviceWorkers()[0] ?? await context.waitForEvent('serviceworker');
  await worker.evaluate(preferences => chrome.storage.local.set({ interfaceLanguage: 'ja', preferences }),
    { ...initialPreferences('ja'), engine: 'openai' });
  const extensionId = new URL(worker.url()).hostname;
  const token = 'x'.repeat(43);
  const sent: JobInput[] = [];
  let rateLimited = false;
  let releaseTranslation!: () => void;
  let translationGate: Promise<void> | undefined = new Promise(resolve => { releaseTranslation = resolve; });
  const origins: (string | undefined)[] = [];
  const budget = await Budget.load(join(directory, 'state'), budgetAmount());
  const jobs = new Jobs(budget, { ready: () => true, count: async () => 100, translate: async input => {
    sent.push(input); await translationGate; if (rateLimited) throw new AppError('UPSTREAM_RATE_LIMITED', 429, true, Date.now() + 120_000); return { valid: true, translations: input.segments.map(s => ({ id: s.id, text: s.text.includes('<ft0>') ? [...s.text.matchAll(/<ft(\d+)>([\s\S]*?)<\/ft\1>/g)].reverse().map(m => `<ft${m[1]}>${['[code]', '[math]'].includes(m[2]!) ? m[2] : `日本語訳：${m[2]}`}</ft${m[1]}>`).join('') : `日本語訳：${s.text}` })), cost: 50_000n, inputTokens: 100, outputTokens: 80 };
  } });
  const server = createApp({ extensionId, tokenHash: digest(token) }, jobs, { pair, port: testPort });
  server.on('request', req => { origins.push(req.headers.origin); });
  await new Promise<void>((r, reject) => { server.once('error', reject); server.listen(testPort, '127.0.0.1', r); });
  try {
    const page = context.pages()[0]!;
    await context.route('https://fathertongue.test/**', async route => route.fulfill({ contentType: 'text/html', body: await readFile('tests/fixtures/article.html', 'utf8') }));
    const options = await context.newPage(); await options.goto(`chrome-extension://${extensionId}/options.html`);
    await options.locator('#view-mode').selectOption('bilingual');
    await connect(options); await options.locator('#consent').check(); await options.locator('#save').click();
    await expect(options.locator('#notice')).toHaveText('設定を保存しました。');
    await options.locator('#test').click(); await expect(options.locator('#notice')).toContainText('接続できました');
    await mkdir('test-results', { recursive: true }); await options.screenshot({ path: 'test-results/options.png', fullPage: true });
    await page.goto('https://fathertongue.test/article'); await page.bringToFront();
    const cdp = await context.newCDPSession(page);
    console.log('Test browser:', (await cdp.send('Browser.getVersion')).product);
    const browserCdp = await context.browser()!.newBrowserCDPSession();
    const targets = await browserCdp.send('Target.getTargets', { filter: [{ type: 'tab', exclude: false }] });
    const target = targets.targetInfos.find(t => t.type === 'tab' && t.url.startsWith('https://fathertongue.test'));
    if (!target) throw new Error(`Tab target missing: ${JSON.stringify(targets.targetInfos)}`);
    await browserCdp.send('Extensions.triggerAction', { id: extensionId, targetId: target.targetId });
    // Headless Chrome grants activeTab but doesn't expose the native popup as a Page.
    // Dispatch through the real trusted options context, using the same message as popup.ts.
    const action = async (name: string) => {
      const result = await options.evaluate(action => chrome.runtime.sendMessage({ type: 'UI_ACTION', action }), name);
      expect(result.ok, JSON.stringify(result)).toBe(true); return result.data;
    };
    await page.evaluate(() => { const first = document.querySelector('#first')!; first.prepend(document.createTextNode(' ')); (window as any).sourceNodes = [...first.childNodes]; });
    const toolbarTitle = () => options.evaluate(async () => {
      const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
      return chrome.action.getTitle({ tabId: tab?.id });
    });
    await action('translate');
    await expect.poll(toolbarTitle).toContain('翻訳中');
    const loading = page.locator('[data-fathertongue="loading"]');
    await expect(page.locator('#first > [data-fathertongue="loading"]')).toBeVisible();
    await expect(page.locator('#second > [data-fathertongue="loading"]')).toBeVisible();
    expect(await loading.evaluateAll(nodes => nodes.every(n => n === n.parentElement!.lastChild && n.getAttribute('aria-label') === '翻訳中' && n.getAnimations().some(a => a.playState === 'running')))).toBe(true);
    await page.screenshot({ path: 'test-results/loading.png', fullPage: true });
    releaseTranslation(); translationGate = undefined;
    await expect(page.locator('[data-fathertongue="translation"]')).toHaveCount(6, { timeout: 15_000 });
    await expect(loading).toHaveCount(0);
    await expect.poll(toolbarTitle).toContain('翻訳済み');
    await test.step('interface language updates the popup, settings, toolbar and existing badges without changing the target', async () => {
      await options.locator('#interface-language').selectOption('fr');
      await expect(options.locator('html')).toHaveAttribute('lang', 'fr');
      await expect(options.getByRole('button', { name: 'Enregistrer les réglages' })).toBeVisible();
      await expect(page.locator('[data-fathertongue="badge"]').first()).toHaveAccessibleName(/Traduit par fathertongue/);
      await page.bringToFront();
      await expect.poll(toolbarTitle).toContain('Traduit');

      const popup = await context.newPage();
      await popup.goto(`chrome-extension://${extensionId}/popup.html`);
      await page.bringToFront();
      await expect(popup.locator('html')).toHaveAttribute('lang', 'fr');
      await expect(popup.locator('#settings')).toHaveText('Réglages');
      await expect(popup.locator('#language')).toHaveValue('ja');
      await options.locator('#interface-language').selectOption('es');
      await expect(popup.locator('html')).toHaveAttribute('lang', 'es');
      await expect(popup.locator('#settings')).toHaveText('Ajustes');
      await options.reload();
      await expect(options.locator('#interface-language')).toHaveValue('es');
      await options.locator('#interface-language').selectOption('en');
      await expect(popup.locator('#settings')).toHaveText('Settings');
      await options.locator('#interface-language').selectOption('zh-Hans');
      await expect(popup.locator('html')).toHaveAttribute('lang', 'zh-Hans');
      await expect(popup.locator('#settings')).toHaveText('设置');
      await options.locator('#interface-language').selectOption('ko');
      await expect(popup.locator('html')).toHaveAttribute('lang', 'ko');
      await expect(popup.locator('#settings')).toHaveText('설정');
      await expect(popup.locator('#language')).toHaveValue('ja');
      await options.locator('#interface-language').selectOption('ja');
      await expect(popup.locator('#settings')).toHaveText('設定');
      await popup.close();
      await page.bringToFront();
    });
    const text = sent.flatMap(b => b.segments.map(s => s.text)).join('\n');
    expect(text).not.toContain('SECRET'); expect(text).not.toContain('MUST NOT BE SENT');
    expect(await page.locator('#original-link').getAttribute('href')).toBe('#detail');
    await page.locator('#original-link').click(); expect(await page.evaluate(() => (window as any).linkWorked)).toBe(true);
    expect(await page.evaluate(() => (window as any).injected)).toBeUndefined();
    expect(await page.locator('[data-fathertongue] img').count()).toBe(0);
    expect((await page.locator('[data-fathertongue="translation"]').allTextContents()).join('')).not.toContain('HIDDEN_CODE_SECRET');
    expect(origins.every(o => o === `chrome-extension://${extensionId}`)).toBe(true);
    const calls = sent.length;
    await expect.poll(async () => (await action('state')).running).toBe(false);
    await page.evaluate(() => { (window as any).originalAnchor = document.querySelector('#original-link'); });
    const mode = async (viewMode: string) => { expect((await options.evaluate(viewMode => chrome.runtime.sendMessage({ type: 'UI_VIEW', viewMode }), viewMode)).ok).toBe(true); };
    await mode('replace');
    await expect(page.locator('#first')).toContainText('日本語訳：');
    await expect(page.locator('#inline-code')).toHaveText('INLINE_CODE_SECRETHIDDEN_CODE_SECRET');
    await expect(page.locator('[data-fathertongue="translation"]:visible')).toHaveCount(0);
    await expect(page.locator('[data-fathertongue="badge"]:visible')).toHaveCount(6);
    expect(await page.evaluate(() => (window as any).originalAnchor === document.querySelector('#original-link'))).toBe(true);
    await page.locator('#original-link').click(); expect(await page.evaluate(() => (window as any).linkWorked)).toBe(true);
    await action('toggle'); await expect(page.locator('#first')).not.toContainText('日本語訳：');
    await expect.poll(toolbarTitle).toContain('原文を表示中');
    await action('toggle'); await expect(page.locator('#first')).toContainText('日本語訳：');
    await action('additional'); await expect.poll(async () => (await action('state')).running).toBe(false);
    expect(sent.length).toBe(calls);
    await mode('bilingual'); await expect(page.locator('#first')).not.toContainText('日本語訳：');
    expect(await page.evaluate(() => (window as any).sourceNodes.every((n: Node, i: number) => n === document.querySelector('#first')!.childNodes[i]))).toBe(true);
    expect(sent.length).toBe(calls);
    await action('toggle'); await expect(page.locator('[data-fathertongue]:visible')).toHaveCount(0);
    await action('toggle'); await expect(page.locator('[data-fathertongue="translation"]:visible')).toHaveCount(6);
    const firstTranslation = page.locator('#first + [data-fathertongue="translation"]');
    await firstTranslation.getByRole('button', { name: /fathertongueで翻訳.*原文を表示/ }).click();
    await expect(firstTranslation).toBeHidden();
    const sourceBadge = page.locator('#first').getByRole('button', { name: /fathertongueで翻訳.*訳文を表示/ });
    await expect(sourceBadge).toBeFocused();
    await sourceBadge.press('Enter');
    await expect(firstTranslation).toBeVisible();
    expect(sent.length).toBe(calls);
    await action('stop');
    await page.evaluate(() => document.querySelector('article')!.append(document.querySelector('#first')!));
    await expect(page.locator('[data-fathertongue="translation"]')).toHaveCount(5);
    await action('additional'); await expect(page.locator('[data-fathertongue="translation"]')).toHaveCount(6);
    expect(sent.length).toBe(calls);
    await page.evaluate(() => { const p = document.createElement('p'); p.id = 'added'; p.textContent = 'Newly added paragraph.'; document.querySelector('article')!.append(p); });
    await action('additional'); await expect(page.locator('[data-fathertongue="translation"]')).toHaveCount(7);
    expect(sent.at(-1)!.segments).toHaveLength(1);
    await page.screenshot({ path: 'test-results/translation.png', fullPage: true });
    await expect.poll(async () => (await action('state')).running).toBe(false);
    // A changed source loses its stale translation without an automatic new request.
    await action('stop');
    const beforeChange = sent.length;
    await page.locator('#second').evaluate(e => { e.firstChild!.textContent = 'The source has changed: 43.'; });
    await expect(page.locator('[data-fathertongue="translation"]')).toHaveCount(6);
    expect(sent.length).toBe(beforeChange);
    await action('additional'); await expect(page.locator('[data-fathertongue="translation"]')).toHaveCount(7);
    expect(sent.at(-1)!.segments[0]!.text).toBe('The source has changed: 43.');
    await expect.poll(async () => (await action('state')).running).toBe(false);
    await page.evaluate(() => { const range = document.createRange(); range.selectNodeContents(document.querySelector('#quote')!); const selection = getSelection()!; selection.removeAllRanges(); selection.addRange(range); });
    await action('selection');
    await expect.poll(async () => (await action('state')).selectionText).toBe('日本語訳：A useful tool should leave the source intact.');
    expect(sent.at(-1)!.segments).toHaveLength(1);
    // Restart the real worker. Its session and token must survive, and cached text must not be billed again.
    const storedBefore = await worker.evaluate(() => chrome.storage.session.get(null));
    await cdp.send('ServiceWorker.enable'); await cdp.send('ServiceWorker.stopAllWorkers');
    const prefsAgain = await options.evaluate(() => chrome.runtime.sendMessage({ type: 'UI_SETTINGS' }));
    expect(prefsAgain.ok).toBe(true); expect(prefsAgain.data.token).toBeUndefined();
    const beforeRestart = sent.length;
    await action('additional'); await expect.poll(async () => (await action('state')).running).toBe(false);
    expect(sent.length).toBe(beforeRestart);
    const restarted = context.serviceWorkers()[0] ?? await context.waitForEvent('serviceworker');
    expect(await restarted.evaluate(() => chrome.storage.session.get(null))).toEqual(storedBefore);
    // Read through an isolated content-script context, not a privileged extension page.
    const access = await restarted.evaluate(async () => {
      const tabs = await chrome.tabs.query({}); const tab = tabs.find(t => t.url?.startsWith('https://fathertongue.test'))!;
      return chrome.scripting.executeScript({ target: { tabId: tab.id! }, func: async () => {
        try { return (await chrome.storage.local.get('preferences')).preferences?.token ?? null; } catch { return null; }
      } });
    });
    expect(access[0]!.result).toBeNull();
    const beforeNavigation = sent.length;
    await page.evaluate(() => history.pushState({}, '', '/different-article'));
    await expect(page.locator('[data-fathertongue="translation"]')).toHaveCount(0);
    expect(sent.length).toBe(beforeNavigation);
    await action('remove'); await expect(page.locator('[data-fathertongue="translation"]')).toHaveCount(0);
    expect(await page.locator('#first').innerText()).toContain('A translation should preserve');
    await action('translate'); await expect(page.locator('[data-fathertongue="translation"]')).toHaveCount(7);
    await expect.poll(async () => (await action('state')).running).toBe(false);
    await mode('replace');
    await action('stop');
    const beforeSiteEdit = sent.length;
    await page.locator('#first').evaluate(e => { e.firstChild!.textContent = 'Website update kept.'; });
    await expect(page.locator('#first')).toContainText('Website update kept.');
    await expect(page.locator('#first')).not.toContainText('日本語訳：');
    expect(sent.length).toBe(beforeSiteEdit);
    await action('remove');
    await expect(page.locator('#first')).toContainText('Website update kept.');
    // Reduced motion keeps the status visible, and stopping clears it before the upstream response.
    await page.emulateMedia({ reducedMotion: 'reduce' });
    translationGate = new Promise(resolve => { releaseTranslation = resolve; });
    await action('translate');
    await expect(loading.first()).toBeVisible();
    expect(await loading.evaluateAll(nodes => nodes.every(n => n.getAnimations().length === 0))).toBe(true);
    await action('stop'); await expect(loading).toHaveCount(0);
    releaseTranslation(); translationGate = undefined;
    await expect.poll(() => !jobs.current).toBe(true);
    await expect.poll(async () => (await action('state')).stopping).toBe(false);
    await action('remove');
    // The real popup must retain the server cooldown and never resume generation itself.
    rateLimited = true;
    await page.evaluate(() => { const p = document.createElement('p'); p.textContent = 'Rate limit fixture.'; document.querySelector('article')!.append(p); });
    await action('additional');
    await expect.poll(async () => (await action('state')).error).toBe('UPSTREAM_RATE_LIMITED');
    expect((await action('state')).watching).toBe(false);
    await expect(loading).toHaveCount(0);
    expect((await action('state')).retryAt).toBeGreaterThan(Date.now());
    const afterLimited = sent.length;
    const popup = await context.newPage(); await popup.goto(`chrome-extension://${extensionId}/popup.html`); await page.bringToFront();
    await expect(popup.locator('#retry')).toContainText('以降に手動で再試行');
    await expect(popup.locator('#translate')).toBeDisabled();
    expect(sent.length).toBe(afterLimited); await popup.close(); rateLimited = false;
    const prefs = (await options.evaluate(() => chrome.runtime.sendMessage({ type: 'UI_SETTINGS' }))).data;
    const excluded = await options.evaluate(settings => chrome.runtime.sendMessage({ type: 'UI_SAVE', settings }), { model: prefs.model, targetLanguage: prefs.targetLanguage, viewMode: prefs.viewMode, consent: true, excludedHosts: ['fathertongue.test'] });
    expect(excluded.ok).toBe(true); expect((await action('state')).allowed).toBe(false);
    expect((await options.evaluate(() => chrome.runtime.sendMessage({ type: 'UI_ACTION', action: 'translate' }))).error).toBe('PAGE_EXCLUDED');
    await options.locator('#consent').uncheck(); await options.locator('#save').click();
    await expect(options.locator('#notice')).toHaveText('設定を保存しました。');
    await options.evaluate(() => chrome.runtime.sendMessage({ type: 'UI_DEFAULTS', model: 'gpt-6.1-sol', targetLanguage: 'en' }));
    expect((await options.evaluate(() => chrome.runtime.sendMessage({ type: 'UI_SETTINGS' }))).data.consent).toBe(false);
  } finally {
    releaseTranslation();
    if (jobs.current) jobs.cancel(jobs.current.id);
    server.closeAllConnections(); await new Promise<void>(r => server.close(() => r()));
    await context.close(); await rm(directory, { recursive: true, force: true });
  }
});

test('viewport translation sends only intersecting blocks, follows scroll and dynamic content, and stops on controls or navigation', async () => {
  const directory = await mkdtemp(join(tmpdir(), 'fathertongue-viewport-'));
  const extension = resolve(process.env.FATHERTONGUE_VIDEO_TEST_EXTENSION ?? 'dist/extension');
  const context = await chromium.launchPersistentContext(join(directory, 'profile'), { executablePath: await executable(), headless: true, viewport: { width: 900, height: 650 }, args: [`--disable-extensions-except=${extension}`, `--load-extension=${extension}`, '--enable-unsafe-extension-debugging'] });
  const worker = context.serviceWorkers()[0] ?? await context.waitForEvent('serviceworker');
  await worker.evaluate(preferences => chrome.storage.local.set({ interfaceLanguage: 'ja', preferences }),
    { ...initialPreferences('ja'), engine: 'openai' });
  const extensionId = new URL(worker.url()).hostname, token = 'v'.repeat(43);
  const sent: JobInput[] = [];
  let release!: () => void;
  const first = new Promise<void>(resolve => { release = resolve; });
  const budget = await Budget.load(join(directory, 'state'), budgetAmount());
  const jobs = new Jobs(budget, { ready: () => true, count: async () => 100, translate: async input => {
    sent.push(input); if (sent.length === 1) await first;
    return { valid: true, translations: input.segments.map(s => ({ id: s.id, text: `訳：${s.text}` })), cost: 1n, inputTokens: 10, outputTokens: 10 };
  } });
  let pages = 0;
  const server = createApp({ extensionId, tokenHash: digest(token) }, jobs, { pair, port: testPort, onPageTranslated: () => { pages++; } });
  await new Promise<void>((resolve, reject) => { server.once('error', reject); server.listen(testPort, '127.0.0.1', resolve); });
  try {
    await context.route('https://viewport.test/**', route => route.fulfill({ contentType: 'text/html', body: '<!doctype html><style>body{margin:30px;font:18px/1.7 system-ui}#scroller{height:100px;overflow:auto}</style><main><p id="top">Top paragraph.</p><p id="queued">Queued top paragraph.</p><div id="scroller"><div style="height:200px"></div><p id="clipped">Clipped paragraph.</p></div><div style="height:1400px"></div><p id="bottom">Bottom paragraph.</p><div style="height:1000px"></div><p id="stopped">After stop paragraph.</p></main>' }));
    const page = context.pages()[0]!, options = await context.newPage();
    await options.goto(`chrome-extension://${extensionId}/options.html`);
    await connect(options); await options.locator('#consent').check(); await options.locator('#save').click();
    await expect(options.locator('#notice')).toHaveText('設定を保存しました。');
    await page.goto('https://viewport.test/article'); await page.bringToFront();
    const browserCdp = await context.browser()!.newBrowserCDPSession();
    const targets = await browserCdp.send('Target.getTargets', { filter: [{ type: 'tab', exclude: false }] });
    const target = targets.targetInfos.find(t => t.type === 'tab' && t.url.startsWith('https://viewport.test'))!;
    await browserCdp.send('Extensions.triggerAction', { id: extensionId, targetId: target.targetId });
    const action = async (action: string) => {
      const result = await options.evaluate(action => chrome.runtime.sendMessage({ type: 'UI_ACTION', action }), action);
      expect(result.ok, JSON.stringify(result)).toBe(true); return result.data;
    };
    const texts = () => sent.flatMap(b => b.segments.map(s => s.text));
    await page.waitForTimeout(250); expect(sent).toHaveLength(0);
    await action('translate'); await expect.poll(() => sent.length).toBe(1);
    expect(texts()).toEqual(['Top paragraph.']);
    await expect(page.locator('[data-fathertongue="loading"]')).toHaveCount(2);
    await expect(page.locator('#clipped > [data-fathertongue="loading"]')).toHaveCount(0);
    await page.locator('#bottom').scrollIntoViewIfNeeded();
    await expect(page.locator('#bottom > [data-fathertongue="loading"]')).toBeVisible();
    await expect(page.locator('#top > [data-fathertongue="loading"]')).toHaveCount(0);
    expect(texts()).toEqual(['Top paragraph.']);
    expect(pages).toBe(0);
    release();
    await expect(page.locator('#bottom')).toHaveText('訳：Bottom paragraph.💭');
    await expect.poll(() => pages).toBe(1);
    expect(texts()).toEqual(['Top paragraph.', 'Bottom paragraph.']);
    await expect.poll(async () => (await action('state')).running).toBe(false);
    expect((await action('state')).watching).toBe(true);
    await page.locator('#top').scrollIntoViewIfNeeded();
    await expect(page.locator('#queued')).toHaveText('訳：Queued top paragraph.💭');
    expect(texts()).not.toContain('Clipped paragraph.');
    await page.locator('#scroller').evaluate(e => { e.scrollTop = e.scrollHeight; });
    await expect(page.locator('#clipped')).toHaveText('訳：Clipped paragraph.💭');
    await page.locator('#top').evaluate(e => { const p = document.createElement('p'); p.id = 'dynamic'; p.textContent = 'Dynamic visible paragraph.'; e.after(p); });
    await expect(page.locator('#dynamic')).toHaveText('訳：Dynamic visible paragraph.💭');
    await expect.poll(async () => (await action('state')).running).toBe(false);
    expect(texts()).toHaveLength(5);
    await page.locator('#bottom').scrollIntoViewIfNeeded(); await page.locator('#top').scrollIntoViewIfNeeded();
    await page.waitForTimeout(250); expect(texts()).toHaveLength(5);
    const popup = await context.newPage(); await popup.goto(`chrome-extension://${extensionId}/popup.html`); await page.bringToFront();
    await expect(popup.locator('#progress')).toContainText('スクロール待機');
    await expect(popup.locator('#stop')).toBeEnabled(); await popup.close();
    await action('stop'); expect((await action('state')).watching).toBe(false);
    await page.locator('#stopped').scrollIntoViewIfNeeded(); await page.waitForTimeout(250);
    expect(texts()).toHaveLength(5);
    await action('additional'); await expect(page.locator('#stopped')).toHaveText('訳：After stop paragraph.💭');
    await expect.poll(async () => (await action('state')).running).toBe(false);
    expect(texts()).toHaveLength(6);
    await options.evaluate(() => chrome.runtime.sendMessage({ type: 'UI_DEFAULTS', model: 'gpt-6.1-sol', targetLanguage: 'en' }));
    expect((await action('state')).watching).toBe(false);
    expect((await action('translate')).done).toBe(0);
    await expect.poll(() => sent.length).toBe(7);
    await expect.poll(async () => (await action('state')).running).toBe(false);
    expect(sent.at(-1)!.model).toBe('gpt-6.1-sol');
    expect((await action('state')).done).toBe(1);
    expect(pages).toBe(1);
    await page.evaluate(() => history.pushState({}, '', '/new-article'));
    await expect.poll(async () => (await action('state')).watching).toBe(false);
    await expect(page.locator('[data-fathertongue]')).toHaveCount(0);
    const beforeNavigation = sent.length;
    await page.locator('#top').scrollIntoViewIfNeeded(); await page.waitForTimeout(250);
    expect(sent).toHaveLength(beforeNavigation);
    await action('translate'); await expect(page.locator('#top')).toHaveText('訳：Top paragraph.💭');
    await expect.poll(() => pages).toBe(2);
    await expect.poll(async () => (await action('state')).running).toBe(false);
    const prefs = (await options.evaluate(() => chrome.runtime.sendMessage({ type: 'UI_SETTINGS' }))).data;
    await options.evaluate(settings => chrome.runtime.sendMessage({ type: 'UI_SAVE', settings }), { model: prefs.model, targetLanguage: prefs.targetLanguage, viewMode: prefs.viewMode, consent: false, excludedHosts: [] });
    expect((await action('state')).watching).toBe(false);
    const afterRevoke = sent.length;
    await page.locator('#bottom').scrollIntoViewIfNeeded(); await page.waitForTimeout(250);
    expect(sent).toHaveLength(afterRevoke);
    expect((await options.evaluate(() => chrome.runtime.sendMessage({ type: 'UI_ACTION', action: 'translate' }))).error).toBe('CONSENT_REQUIRED');
  } finally {
    release(); if (jobs.current) jobs.cancel(jobs.current.id);
    server.closeAllConnections(); await new Promise<void>(resolve => server.close(() => resolve()));
    await context.close(); await rm(directory, { recursive: true, force: true });
  }
});

test('ChatGPT: only the Mac manages accounts, the real extension sees models and translates', async () => {
  const { ChatGPT } = await import('../server/src/chatgpt.ts');
  const { ChatGPTTranslator } = await import('../server/src/plan.ts');
  const { generateKeyPair, exportJWK, SignJWT } = await import('jose');
  const keys = await generateKeyPair('RS256');
  const jwk = { ...await exportJWK(keys.publicKey), kid: 'ui-key', use: 'sig', alg: 'RS256' };
  const directory = await mkdtemp(join(tmpdir(), 'fathertongue-plan-ui-'));
  const extension = resolve(process.env.FATHERTONGUE_VIDEO_TEST_EXTENSION ?? 'dist/extension');
  const context = await chromium.launchPersistentContext(join(directory, 'profile'), { executablePath: await executable(), headless: true, args: [`--disable-extensions-except=${extension}`, `--load-extension=${extension}`, '--enable-unsafe-extension-debugging'] });
  const worker = context.serviceWorkers()[0] ?? await context.waitForEvent('serviceworker');
  await worker.evaluate(preferences => chrome.storage.local.set({ interfaceLanguage: 'ja', preferences }),
    { ...initialPreferences('ja'), engine: 'openai' });
  const extensionId = new URL(worker.url()).hostname;
  let authorization: URL;
  let cloudCalls = 0;
  const localModels: string[] = [];
  const json = (value: unknown) => new Response(JSON.stringify(value), { headers: { 'Content-Type': 'application/json' } });
  const session = await ChatGPT.load(join(directory, 'state'), async (value, init) => {
    const url = String(value);
    if (url.endsWith('/openid-configuration')) return json({ issuer: 'https://auth.openai.com', jwks_uri: 'https://auth.openai.com/.well-known/jwks.json', revocation_endpoint: 'https://auth.openai.com/revoke' });
    if (url.endsWith('/jwks.json')) return json({ keys: [jwk] });
    if (url.endsWith('/oauth/token')) {
      const token = await new SignJWT({ nonce: authorization.searchParams.get('nonce'), email: 'ui@example.test' }).setProtectedHeader({ alg: 'RS256', kid: 'ui-key' }).setIssuer('https://auth.openai.com').setAudience('oaiapp_ui').setSubject('ui-user').setIssuedAt().setExpirationTime('1h').sign(keys.privateKey);
      return json({ access_token: 'ui-access-secret', refresh_token: 'ui-refresh-secret', id_token: token, token_type: 'Bearer', expires_in: 3600, scope: 'openid profile email offline_access resource.invoke chatgpt.tokens.use.direct' });
    }
    if (url.endsWith('/models')) return json({ models: [
      { slug: 'gpt-ui-test', display_name: 'My ChatGPT Model', visibility: 'list' },
      { slug: 'gpt-ui-precise', display_name: 'My Other ChatGPT Model', visibility: 'list' }
    ] });
    if (url.endsWith('/responses')) {
      cloudCalls++;
      const body = JSON.parse(String(init?.body));
      const input = JSON.parse(body.input[0].content);
      const text = JSON.stringify({ translations: Object.fromEntries(input.segments.map((s: { id: string; parts: { id: string; text: string }[] }) => [s.id, { parts: Object.fromEntries(s.parts.map(p => [p.id, ['[code]', '[math]'].includes(p.text) ? p.text : `日本語訳：${p.text}`])), order: s.parts.map(p => p.id) }])) });
      return new Response([
        { type: 'response.output_text.delta', output_index: 0, content_index: 0, delta: text.slice(0, 20) },
        { type: 'response.output_text.delta', output_index: 0, content_index: 0, delta: text.slice(20) },
        { type: 'response.output_text.done', output_index: 0, content_index: 0, text },
        { type: 'response.completed', response: { id: 'resp_stream', object: 'response', status: 'completed', output: [], usage: { input_tokens: 40, output_tokens: 20 } } }
      ].map(event => `data: ${JSON.stringify(event)}\n\n`).join(''), { headers: { 'Content-Type': 'text/event-stream' } });
    }
    if (url.endsWith('/revoke')) return new Response(null, { status: 200 });
    throw new Error('Unexpected mock endpoint');
  });
  const budget = await Budget.load(join(directory, 'state'), 0n, 'chatgpt');
  const local = new Jobs(Budget.local(), {
    mode: 'local', ready: () => true, count: () => { throw new Error('Unexpected billing'); },
    translate: async input => {
      localModels.push(input.model);
      return { valid: true, translations: input.segments.map(s => ({ id: s.id, text: input.model === MACOS_MODEL ? 'macOSの訳文です。' : 'PLaMoの訳文です。' })), cost: 0n, inputTokens: 0, outputTokens: 0 };
    }
  });
  const server = createApp({ extensionId, tokenHash: digest('p'.repeat(43)) }, new Jobs(budget, new ChatGPTTranslator(session)), { pair, port: testPort, chatgpt: session, local, macosAvailable: async () => true });
  await new Promise<void>((resolve, reject) => { server.once('error', reject); server.listen(testPort, '127.0.0.1', resolve); });
  try {
    await context.route('https://auth.openai.com/**', route => route.fulfill({ contentType: 'text/html', body: '<h1>Mock OpenAI authorization</h1>' }));
    const page = context.pages()[0]!; await page.goto(`chrome-extension://${extensionId}/options.html`);
    await connect(page); await page.locator('#save').click();
    await expect(page.locator('#signin,#signout,#account,#select-account')).toHaveCount(0);
    await expect(page.locator('#services')).toHaveAttribute('href', 'fathertongue://services');
    const rejected = await page.evaluate(() => chrome.runtime.sendMessage({ type: 'UI_CHATGPT', action: 'signin' }));
    expect(rejected.ok).toBe(false);
    expect(session.status().pending).toBe(false);
    const { nativePlan } = await import('../server/src/native-plan.ts');
    const native = nativePlan(new ChatGPTTranslator(session), () => false);
    const command = (action: string) => native.execute({ id: crypto.randomUUID(), action });
    const result = await command('signin') as { authorizationUrl: string };
    authorization = new URL(result.authorizationUrl);
    expect(authorization.searchParams.get('agent_name_hint')).toBe('fathertongue');
    const callback = new URL(authorization.searchParams.get('redirect_uri')!);
    callback.search = new URLSearchParams({ code: 'ui-code', state: authorization.searchParams.get('state')!, client_id: 'oaiapp_ui' }).toString();
    expect((await fetch(callback)).status).toBe(200);
    await command('welcome');
    await page.locator('#test').click();
    await expect(page.locator('#model')).toHaveValue('gpt-ui-test');
    await expect(page.locator('#model')).toContainText('My ChatGPT Model');
    await expect(page.locator('#account-status')).toContainText('MacでChatGPTに接続済み');
    const status = await page.evaluate(() => chrome.runtime.sendMessage({type:'UI_STATUS',scope:'cloud'}));
    expect(status.data.chatgpt).not.toHaveProperty('accounts');
    expect(JSON.stringify(status)).not.toContain('ui@example.test');
    expect(JSON.stringify(status)).not.toContain('oaiapp_ui');
    const stored = JSON.stringify(await worker.evaluate(() => chrome.storage.local.get(null)));
    expect(stored).not.toContain('ui-access-secret'); expect(stored).not.toContain('ui-refresh-secret'); expect(stored).not.toContain('id_token');
    await page.screenshot({ path: 'test-results/chatgpt-settings.png', fullPage: true });
    await context.route('https://fathertongue.test/streaming', route => route.fulfill({ contentType: 'text/html', body: '<main><h1>About Diderot</h1><p>Keep the source intact.</p></main>' }));
    const article = await context.newPage(); await article.goto('https://fathertongue.test/streaming'); await article.bringToFront();
    await page.locator('#consent').check(); await page.locator('#save').click();
    await expect.poll(() => worker.evaluate(async () => (await chrome.storage.local.get('preferences')).preferences.consent)).toBe(true);
    await article.bringToFront();
    const browserCdp = await context.browser()!.newBrowserCDPSession();
    const targets = await browserCdp.send('Target.getTargets', { filter: [{ type: 'tab', exclude: false }] });
    const target = targets.targetInfos.find(t => t.url === 'https://fathertongue.test/streaming')!;
    await browserCdp.send('Extensions.triggerAction', { id: extensionId, targetId: target.targetId });
    const started = await page.evaluate(() => chrome.runtime.sendMessage({ type: 'UI_ACTION', action: 'translate' }));
    expect(started).toMatchObject({ ok: true });
    await expect(article.locator('[data-fathertongue="translation"]')).toHaveCount(2);
    await expect(article.locator('main')).toContainText('日本語訳：Keep the source intact.');
    await expect(article.locator('[data-fathertongue="translation"]:visible')).toHaveCount(0);
    await test.step('the popup switches one page between macOS, ChatGPT and PLaMo with the same login', async () => {
      const popup = await context.newPage();
      const url = `chrome-extension://${extensionId}/popup.html`;
      await popup.goto(url);
      const model = popup.locator('#model');
      await expect(model).toHaveValue('gpt-ui-test');
      await expect(model.locator('option[value="gpt-ui-test"]')).toBeEnabled();
      await expect(model.locator(`option[value="${MACOS_MODEL}"]`)).toBeEnabled();
      await expect(model.locator(`option[value="${PLAMO_DEFAULT}"]`)).toBeEnabled();
      const activate = async (id: string) => {
        await article.bringToFront();
        if (id === 'save-default') await popup.locator('.more > summary').click();
        const button = popup.locator(`#${id}`);
        await expect(button).toBeEnabled();
        await button.evaluate((element: HTMLButtonElement) => element.click());
      };
      await model.selectOption(LAYA_MODEL);
      await activate('translate');
      await expect.poll(() => localModels.includes(LAYA_MODEL)).toBe(true);
      await expect(article.locator('main p')).toContainText('PLaMoの訳文');
      await model.selectOption(MACOS_MODEL);
      await activate('save-default');
      await expect(popup.locator('#default-model')).toHaveText('既定は macOS標準翻訳');
      await expect(popup.locator('#auto-controls')).toBeVisible();
      expect(cloudCalls).toBeGreaterThan(0);
      const before = cloudCalls;
      await activate('translate');
      await expect(article.locator('main p')).toContainText('macOSの訳文');
      expect(cloudCalls).toBe(before);
      await model.selectOption('gpt-ui-precise');
      await expect(popup.locator('#connection')).toContainText('Using ChatGPT plan');
      await expect(popup.locator('#auto-controls')).toBeVisible();
      await activate('translate');
      await expect(article.locator('main p')).toContainText('日本語訳：Keep the source intact.');
      expect(cloudCalls).toBeGreaterThan(before);
      expect(session.status().signedIn).toBe(true);
      await model.selectOption(PLAMO_DEFAULT);
      await activate('translate');
      await expect(article.locator('main p')).toContainText('PLaMoの訳文');
      expect(localModels).toEqual(expect.arrayContaining([MACOS_MODEL, PLAMO_DEFAULT]));
      await popup.reload();
      await expect(model).toHaveValue(MACOS_MODEL);
      await popup.close();
      await article.bringToFront();
      await article.reload();
      await expect(article.locator('main p')).toHaveText('Keep the source intact.');
      const settings = await page.evaluate(() => chrome.runtime.sendMessage({ type: 'UI_SETTINGS' }));
      expect(settings.data).toMatchObject({ engine: 'macos', model: 'gpt-ui-test', consent: true });
    });
    await page.bringToFront();
    await command('signout');
    await page.locator('#test').click();
    await expect(page.locator('#account-status')).toContainText('外部サービス');
    await expect(page.locator('#model')).toBeDisabled();
    expect(session.status().signedIn).toBe(false);
  } finally { session.close(); server.closeAllConnections(); await new Promise<void>(resolve => server.close(() => resolve())); await context.close(); await rm(directory, { recursive: true, force: true }); }
});

test('generic abstract wrappers translate once while KaTeX and native MathML remain intact', async () => {
  const directory = await mkdtemp(join(tmpdir(), 'fathertongue-abstract-'));
  const extension = resolve(process.env.FATHERTONGUE_VIDEO_TEST_EXTENSION ?? 'dist/extension');
  const context = await chromium.launchPersistentContext(join(directory, 'profile'), { executablePath: await executable(), headless: true, viewport: { width: 1000, height: 1000 }, args: [`--disable-extensions-except=${extension}`, `--load-extension=${extension}`, '--enable-unsafe-extension-debugging'] });
  const worker = context.serviceWorkers()[0] ?? await context.waitForEvent('serviceworker');
  await worker.evaluate(preferences => chrome.storage.local.set({ interfaceLanguage: 'ja', preferences }),
    { ...initialPreferences('ja'), engine: 'openai' });
  const extensionId = new URL(worker.url()).hostname, token = 'a'.repeat(43), sent: JobInput[] = [];
  const budget = await Budget.load(join(directory, 'state'), budgetAmount());
  const jobs = new Jobs(budget, { ready: () => true, count: async () => 100, translate: async input => {
    sent.push(input);
    return { valid: true, translations: input.segments.map(s => ({ id: s.id, text: s.text.includes('This abstract uses nested spans') ? input.targetLanguage === 'en' ? '<ft0>Let </ft0><ft1>[math]</ft1><ft2> be a finite graph.</ft2>' : '<ft0>を</ft0><ft1>[math]</ft1><ft2>有限グラフとする。数式を含む概要です。</ft2>' : s.text.includes('<ft0>') ? [...s.text.matchAll(/<ft(\d+)>([\s\S]*?)<\/ft\1>/g)].reverse().map(m => `<ft${m[1]}>${m[2] === '[math]' ? m[2] : `日本語訳：${m[2]}`}</ft${m[1]}>`).join('') : `日本語訳：${s.text}` })), cost: 1n, inputTokens: 10, outputTokens: 10 };
  } });
  const server = createApp({ extensionId, tokenHash: digest(token) }, jobs, { pair, port: testPort });
  await new Promise<void>((resolve, reject) => { server.once('error', reject); server.listen(testPort, '127.0.0.1', resolve); });
  try {
    const page = context.pages()[0]!;
    await context.route('https://abstract.test/**', async route => route.fulfill({ contentType: 'text/html', body: await readFile('tests/fixtures/abstract.html', 'utf8') }));
    const options = await context.newPage(); await options.goto(`chrome-extension://${extensionId}/options.html`);
    await connect(options); await options.locator('#consent').check(); await options.locator('#save').click();
    await expect(options.locator('#notice')).toHaveText('設定を保存しました。');
    await page.goto('https://abstract.test/paper'); await page.bringToFront();
    await page.locator('#abstract').evaluate(e => e.prepend(document.createTextNode(' \n ')));
    const original = await page.locator('#abstract').innerHTML(), formula = await page.locator('#formula').evaluate(e => e.outerHTML), native = await page.locator('#native-formula').evaluate(e => e.outerHTML);
    await page.evaluate(() => { (window as any).formulas = [...document.querySelectorAll('#formula,#native-formula')]; });
    const browserCdp = await context.browser()!.newBrowserCDPSession();
    const targets = await browserCdp.send('Target.getTargets', { filter: [{ type: 'tab', exclude: false }] });
    const target = targets.targetInfos.find(t => t.type === 'tab' && t.url.startsWith('https://abstract.test'))!;
    await browserCdp.send('Extensions.triggerAction', { id: extensionId, targetId: target.targetId });
    const action = async (action: string) => { const result = await options.evaluate(action => chrome.runtime.sendMessage({ type: 'UI_ACTION', action }), action); expect(result.ok, JSON.stringify(result)).toBe(true); return result.data; };
    await action('translate');
    await expect(page.locator('[data-fathertongue="translation"]')).toHaveCount(4);
    await expect.poll(async () => (await action('state')).running).toBe(false);
    await expect(page.locator('#abstract')).toContainText('を有限グラフとする。');
    const abstractText = () => page.locator('#abstract').evaluate(e => {
      const copy = e.cloneNode(true) as Element;
      copy.querySelector('[data-fathertongue="badge"]')?.remove();
      copy.querySelector('.katex')!.replaceWith('[math]');
      return copy.textContent;
    });
    expect(await abstractText()).toBe('[math]を有限グラフとする。数式を含む概要です。');
    await expect(page.locator('#direct')).toContainText('日本語訳：');
    await expect(page.locator('#native')).toContainText('日本語訳：');
    const inputs = sent.flatMap(input => input.segments.map(s => s.text));
    expect(inputs.filter(text => text.includes('This abstract uses nested spans'))).toHaveLength(1);
    expect(inputs.join('\n')).toContain('[math]');
    expect(inputs.join('\n')).not.toContain('SECRET');
    expect(inputs.join('\n')).not.toContain('A short label');
    expect(await page.locator('#formula').evaluate(e => e.outerHTML)).toBe(formula);
    expect(await page.locator('#native-formula').evaluate(e => e.outerHTML)).toBe(native);
    expect(await page.evaluate(() => (window as any).formulas.every((e: Element) => e.isConnected))).toBe(true);
    await page.screenshot({ path: 'test-results/abstract-replacement.png' });
    const calls = sent.length;
    await action('toggle');
    expect(await page.locator('#abstract').innerHTML()).toBe(original);
    await action('toggle');
    await action('additional'); await expect.poll(async () => (await action('state')).running).toBe(false);
    expect(sent.length).toBe(calls);
    await options.evaluate(() => chrome.runtime.sendMessage({ type: 'UI_DEFAULTS', model: 'gpt-6-luna', targetLanguage: 'en' }));
    await action('additional');
    await expect.poll(abstractText).toBe('Let [math] be a finite graph.');
    await action('remove');
    expect(await page.locator('#abstract').innerHTML()).toBe(original);
    expect(await page.locator('#formula').evaluate(e => e.outerHTML)).toBe(formula);
    expect(await page.locator('#native-formula').evaluate(e => e.outerHTML)).toBe(native);
    // The same wrapper remains discoverable after a website update.
    await page.locator('#abstract > span').last().evaluate(e => { e.textContent = ' Updated abstract prose remains long enough to translate after a dynamic website edit, without changing the existing formula rendering.'; });
    await action('additional');
    await expect(page.locator('#abstract')).toContainText('日本語訳：Updated abstract prose');
    expect(sent.flatMap(input => input.segments).filter(s => s.text.includes('Updated abstract prose'))).toHaveLength(1);
  } finally {
    if (jobs.current) jobs.cancel(jobs.current.id);
    server.closeAllConnections(); await new Promise<void>(resolve => server.close(() => resolve()));
    await context.close(); await rm(directory, { recursive: true, force: true });
  }
});

test('PLaMo settings translate a visible article locally without cloud consent', async () => {
  const { PlamoTranslator } = await import('../server/src/plamo.ts');
  const real = process.env.FATHERTONGUE_TEST_PLAMO === '1';
  const directory = await mkdtemp(join(tmpdir(), 'fathertongue-plamo-'));
  const extension = resolve(process.env.FATHERTONGUE_VIDEO_TEST_EXTENSION ?? 'dist/extension');
  const context = await chromium.launchPersistentContext(join(directory, 'profile'), { executablePath: await executable(), headless: true, viewport: { width: 900, height: 650 }, args: [`--disable-extensions-except=${extension}`, `--load-extension=${extension}`, '--enable-unsafe-extension-debugging'] });
  const worker = context.serviceWorkers()[0] ?? await context.waitForEvent('serviceworker');
  await worker.evaluate(() => chrome.storage.local.set({ interfaceLanguage: 'ja' }));
  const extensionId = new URL(worker.url()).hostname;
  const plamo = new PlamoTranslator(resolve('dist/server/plamo-worker.py'));
  const inputs: JobInput[] = [];
  const paths: string[] = [];
  const localBudget = Budget.local();
  const local = new Jobs(localBudget, {
    mode: 'local',
    ready: model => model !== LAYA_MODEL && (!real || plamo.ready()),
    count: () => { throw new Error('Local translation must not count billable tokens'); },
    translate: async (input, signal) => {
      inputs.push(input);
      if (real) return plamo.translate(input, signal);
      const translations = input.segments.map(s => ({
        id: s.id,
        text: /<ft\d+>/.test(s.text) ? s.text.replace(/<ft(\d+)>(.*?)<\/ft\1>/gs, (part, id, text) =>
          ['[code]', '[math]'].includes(text) ? part : `<ft${id}>日本語の訳文</ft${id}>`) : '日本語の訳文です。'
      }));
      return { valid: true, translations, cost: 0n, inputTokens: 0, outputTokens: 0 };
    }
  });
  const cloud = new Jobs(Budget.local(), {
    ready: () => false, count: () => { throw new Error('Unexpected cloud call'); }, translate: () => { throw new Error('Unexpected cloud call'); }
  });
  const token = 'l'.repeat(43);
  const server = createApp({ extensionId, tokenHash: digest(token) }, cloud, { pair, port: testPort, local });
  server.on('request', req => { if (req.method === 'POST') paths.push(req.url!); });
  try {
    await new Promise<void>((resolve, reject) => { server.once('error', reject); server.listen(testPort, '127.0.0.1', resolve); });
    const options = context.pages()[0]!;
    await options.goto(`chrome-extension://${extensionId}/options.html`);
    await expect(options.locator('#paired')).toContainText('Macに接続');
    await expect(options.locator('#engine')).toHaveValue('macos');
    await expect(options.locator('#consent')).not.toBeChecked();
    const locale = await worker.evaluate(() => chrome.i18n.getUILanguage());
    await expect(options.locator('#language')).toHaveValue(initialPreferences(locale).targetLanguage);
    await expect(options.locator('#plamo-terms')).toBeHidden();
    await options.locator('#engine').selectOption('plamo');
    await expect(options.locator('#plamo-terms')).toBeVisible();
    await expect(options.locator('#plamo-terms')).toContainText('Built with PLaMo');
    await expect(options.locator('#consent')).not.toBeChecked();
    await connect(options);
    await options.locator('#save').click();
    await expect(options.locator('#server-status')).toContainText('PLaMo 0.8B');
    await options.reload();
    await expect(options.locator('#engine')).toHaveValue('plamo');
    const popup = await context.newPage();
    await popup.goto(`chrome-extension://${extensionId}/popup.html`);
    await expect(popup.locator('#connection')).toContainText('PLaMo 0.8B');
    await expect(popup.locator('#manage-usage')).toBeHidden();
    await expect(popup.locator('#model')).toHaveValue(PLAMO_DEFAULT);
    await expect(popup.locator('#model optgroup').first().locator('option:enabled')).toHaveCount(2);
    await popup.close();

    const first = 'The device is not waterproof. Do not immerse it in water.';
    const last = 'The result is zero, not one.';
    const url = 'https://fathertongue.test/plamo';
    await context.route(url, route => route.fulfill({ contentType: 'text/html', body: `<!doctype html><html lang="en"><main>
      <p id="first">${first}</p><p id="mixed">See <a href="#last">this result</a> and <code>example()</code>.</p>
      <p id="math">Let <math><mi>x</mi></math> be a nonzero integer.</p>
      <div style="height:1600px"></div><p id="last">${last}</p></main></html>` }));
    const article = await context.newPage();
    await article.goto(url); await article.bringToFront();
    const browserCdp = await context.browser()!.newBrowserCDPSession();
    const targets = await browserCdp.send('Target.getTargets', { filter: [{ type: 'tab', exclude: false }] });
    const target = targets.targetInfos.find(t => t.url === url)!;
    await browserCdp.send('Extensions.triggerAction', { id: extensionId, targetId: target.targetId });
    const action = (action: string) => options.evaluate(action => chrome.runtime.sendMessage({ type: 'UI_ACTION', action }), action);
    expect(await options.evaluate(() => chrome.runtime.sendMessage({ type: 'UI_ACTION', action: 'translate', translation: { model: 'gpt-6-luna', targetLanguage: 'ja' } }))).toMatchObject({ ok: false, error: 'CONSENT_REQUIRED' });
    const began = performance.now();
    expect((await action('translate')).ok).toBe(true);
    await expect(article.locator('#first')).toContainText(/防水|日本語の訳文/, { timeout: 35_000 });
    if (real) console.log('PLaMo cold visible paragraph:', Math.round(performance.now() - began), 'ms');
    await expect(article.locator('#mixed > a')).toContainText(real ? '結果' : '日本語の訳文', { timeout: 20_000 });
    await expect(article.locator('#mixed > a')).toHaveAttribute('href', '#last');
    await expect(article.locator('#mixed > code')).toHaveText('example()');
    await expect(article.locator('#math')).toContainText(real ? '整数' : '日本語の訳文', { timeout: 20_000 });
    await expect(article.locator('#math mi')).toHaveText('x');
    await expect(article.locator('#last')).toHaveText(last);
    const visibleInputs = inputs.flatMap(i => i.segments.map(s => s.text));
    expect(visibleInputs).toHaveLength(3);
    expect(visibleInputs[0]).toBe(first);
    expect(visibleInputs.join('\n')).toContain('[code]');
    expect(visibleInputs.join('\n')).toContain('[math]');
    expect(visibleInputs.join('\n')).not.toContain('example()');
    const mode = await options.evaluate(() => chrome.runtime.sendMessage({ type: 'UI_VIEW', viewMode: 'bilingual' }));
    expect(mode.ok).toBe(true);
    await expect(article.locator('#first')).toHaveText(first);
    const firstTranslation = article.locator('#first + [data-fathertongue="translation"]');
    await expect(firstTranslation).toContainText(real ? '防水' : '日本語の訳文');
    await expect(firstTranslation).toBeVisible();
    await expect(article.locator('#mixed > a')).toHaveText('this result');
    expect(inputs.flatMap(i => i.segments.map(s => s.text))).toEqual(visibleInputs);
    const scrolled = performance.now();
    await article.locator('#last').scrollIntoViewIfNeeded();
    await expect(article.locator('#last + [data-fathertongue="translation"]')).toBeVisible({ timeout: 20_000 });
    if (real) console.log('PLaMo warm scroll paragraph:', Math.round(performance.now() - scrolled), 'ms');
    expect(inputs.flatMap(i => i.segments.map(s => s.text))).toEqual([...visibleInputs, last]);
    expect(paths.length).toBeGreaterThan(0);
    expect(paths.filter(path => path.includes('/jobs')).every(path => path.startsWith('/v1/local/'))).toBe(true);
    expect(localBudget.path).toBeUndefined();
    expect(localBudget.spent()).toBe(0n);
    const modelPopup = await context.newPage();
    await modelPopup.goto(`chrome-extension://${extensionId}/popup.html`);
    await expect(modelPopup.locator('#model')).toHaveValue(PLAMO_DEFAULT);
    await modelPopup.locator('#model').selectOption('plamo-3-translate-2b-local');
    await modelPopup.locator('.more > summary').click();
    await modelPopup.locator('#save-default').click();
    await expect(modelPopup.locator('#notice')).toContainText('既定の翻訳モデルを保存しました');
    await modelPopup.reload();
    await expect(modelPopup.locator('#model')).toHaveValue('plamo-3-translate-2b-local');
    await modelPopup.close();
    await article.bringToFront();
    await article.locator('#first').scrollIntoViewIfNeeded();
    expect((await action('translate')).ok).toBe(true);
    await expect.poll(() => inputs.at(-1)?.model, { timeout: 20_000 }).toBe('plamo-3-translate-2b-local');
    await expect(firstTranslation).toContainText(real ? '防水' : '日本語の訳文', { timeout: 25_000 });
    expect((await action('stop')).ok).toBe(true);
    await options.locator('#engine').selectOption('openai');
    await options.locator('#save').click();
    await expect(options.locator('#notice')).toContainText('設定を保存しました');
    await expect(options.locator('#consent')).not.toBeChecked();
    await article.bringToFront();
    expect(await action('translate')).toMatchObject({ ok: false, error: 'CONSENT_REQUIRED' });
    expect(paths).not.toContain('/v1/jobs');
  } finally {
    plamo.close();
    server.closeAllConnections();
    if (server.listening) await new Promise<void>(resolve => server.close(() => resolve()));
    await context.close();
    await rm(directory, { recursive: true, force: true });
  }
});

test('automatic PLaMo follows navigation and gives the site rule priority', async () => {
  const directory = await mkdtemp(join(tmpdir(), 'fathertongue-auto-'));
  const extension = join(directory, 'extension');
  await cp(resolve(process.env.FATHERTONGUE_VIDEO_TEST_EXTENSION ?? 'dist/extension'), extension, { recursive: true });
  const path = join(extension, 'manifest.json');
  const manifest = JSON.parse(await readFile(path, 'utf8'));
  expect(manifest.permissions).not.toContain('tabCapture');
  expect(manifest.optional_host_permissions).toEqual(AUTO_ORIGINS);
  // Model Chrome's approved optional grant only in this disposable test copy.
  manifest.host_permissions.push(...AUTO_ORIGINS);
  await writeFile(path, JSON.stringify(manifest));
  const context = await chromium.launchPersistentContext(join(directory, 'profile'), { executablePath: await executable(), headless: true, args: [`--disable-extensions-except=${extension}`, `--load-extension=${extension}`, '--enable-unsafe-extension-debugging'] });
  const worker = context.serviceWorkers()[0] ?? await context.waitForEvent('serviceworker');
  await worker.evaluate(preferences => chrome.storage.local.set({ interfaceLanguage: 'ja', preferences }), initialPreferences('ja'));
  const extensionId = new URL(worker.url()).hostname;
  const token = 'a'.repeat(43);
  const sent: JobInput[] = [];
  const local = new Jobs(Budget.local(), {
    mode: 'local', ready: () => true,
    count: () => { throw new Error('Unexpected billing'); },
    translate: async input => {
      sent.push(input);
      return { valid: true, translations: input.segments.map(s => ({ id: s.id, text: '日本語に翻訳済みです。' })), cost: 0n, inputTokens: 0, outputTokens: 0 };
    }
  });
  const cloud = new Jobs(Budget.local(), {
    ready: () => false, count: () => { throw new Error('Unexpected cloud call'); }, translate: () => { throw new Error('Unexpected cloud call'); }
  });
  const server = createApp({ extensionId, tokenHash: digest(token) }, cloud, { pair, port: testPort, local, macosAvailable: async () => true });
  try {
    await new Promise<void>((resolve, reject) => { server.once('error', reject); server.listen(testPort, '127.0.0.1', resolve); });
    const options = context.pages()[0]!;
    await options.goto(`chrome-extension://${extensionId}/options.html`);
    await expect(options.locator('#paired')).toContainText('Macに接続');
    await options.locator('#engine').selectOption('plamo');
    await connect(options);
    await options.locator('#save').click();
    await expect(options.locator('#server-status')).toContainText('PLaMo 0.8B');
    await context.route(/https:\/\/auto-(one|two)\.test\//, route => route.fulfill({
      contentType: 'text/html',
      body: `<main><p id="body">English text for ${new URL(route.request().url()).pathname}.</p></main>`
    }));
    const article = await context.newPage();
    const one = 'https://auto-one.test';
    const two = 'https://auto-two.test';
    const ui = (value: object) => options.evaluate(value => chrome.runtime.sendMessage(value), value);
    const translated = () => article.locator('#body').textContent();
    await article.bringToFront();
    await article.goto(one + '/manual');
    expect((await ui({ type: 'UI_AUTO_STATE' })).data).toEqual({ host: 'auto-one.test', siteModel: null, model: PLAMO_DEFAULT, enabled: false, targetLanguage: 'ja', mode: 'inherit' });
    await expect(article.locator('#body')).toContainText('English');
    const enabled = await ui({ type: 'UI_AUTO_SITE', host: 'auto-one.test', mode: 'on' });
    expect(enabled, JSON.stringify(enabled)).toMatchObject({ ok: true });
    await expect.poll(translated).toContain('日本語');
    await article.goto(one + '/next');
    await expect.poll(translated).toContain('日本語');

    await article.evaluate(() => {
      history.pushState(null, '', '/spa');
      document.querySelector('#body')!.textContent = 'English text after same-document navigation.';
    });
    await expect.poll(translated).toContain('日本語');
    expect((await ui({ type: 'UI_AUTO_GLOBAL', enabled: true })).ok).toBe(true);
    expect((await ui({ type: 'UI_AUTO_SITE', host: 'auto-one.test', mode: 'off' })).ok).toBe(true);
    await article.goto(one + '/excluded');
    await article.goto(two + '/included');
    await expect.poll(translated).toContain('日本語');
    expect((await ui({ type: 'UI_AUTO_GLOBAL', enabled: false })).ok).toBe(true);
    await article.goto(two + '/automatic-off');
    await expect(article.locator('#body')).toContainText('English');
    await article.goto(one + '/still-off');
    await expect(article.locator('#body')).toContainText('English');
    expect(sent.flatMap(job => job.segments.map(segment => segment.text))).toEqual([
      'English text for /manual.', 'English text for /next.', 'English text after same-document navigation.', 'English text for /included.'
    ]);
    await test.step('the site rule still uses macOS when OpenAI is the manual default', async () => {
      sent.length = 0;
      expect((await ui({ type: 'UI_DEFAULTS', model: 'gpt-6-luna', targetLanguage: 'en' })).ok).toBe(true);
      const popup = await context.newPage();
      await popup.goto(`chrome-extension://${extensionId}/popup.html`);
      await expect(popup.locator('#auto-model')).toHaveText('自動翻訳 · macOS標準翻訳');
      await expect(popup.locator('#auto-site option[value="on"]')).toHaveText('このサイトを常に翻訳');
      await popup.close();
      await article.bringToFront();
      expect((await ui({ type: 'UI_AUTO_STATE' })).data).toEqual({ host: 'auto-one.test', siteModel: null, model: MACOS_MODEL, enabled: false, targetLanguage: 'ja', mode: 'off' });
      expect((await ui({ type: 'UI_AUTO_SITE', host: 'auto-one.test', mode: 'on' })).ok).toBe(true);
      await expect.poll(translated).toContain('日本語');
      await article.goto(one + '/cloud-default');
      await expect.poll(translated).toContain('日本語');
      expect(sent.map(job => [job.model, job.targetLanguage])).toEqual([[MACOS_MODEL, 'ja'], [MACOS_MODEL, 'ja']]);
      expect((await ui({ type: 'UI_SETTINGS' })).data).toMatchObject({ engine: 'openai', targetLanguage: 'en' });
      expect((await ui({ type: 'UI_AUTO_SITE', host: 'auto-one.test', mode: 'off' })).ok).toBe(true);
      await article.goto(one + '/cloud-default-off');
      await expect(article.locator('#body')).toContainText('English');
      expect((await ui({ type: 'UI_AUTO_LANGUAGE', language: 'fr' })).ok).toBe(true);
      expect((await ui({ type: 'UI_AUTO_SITE', host: 'auto-one.test', mode: 'on' })).ok).toBe(true);
      await article.goto(one + '/auto-french');
      await expect.poll(() => sent.at(-1)?.targetLanguage).toBe('fr');
      expect((await ui({ type: 'UI_SETTINGS' })).data).toMatchObject({ targetLanguage: 'en', autoTargetLanguage: 'fr' });
      expect((await ui({ type: 'UI_AUTO_SITE', host: 'auto-one.test', mode: 'off' })).ok).toBe(true);
      expect((await ui({ type: 'UI_AUTO_LANGUAGE', language: 'ja' })).ok).toBe(true);
      expect((await ui({ type: 'UI_DEFAULTS', model: PLAMO_DEFAULT, targetLanguage: 'ja' })).ok).toBe(true);
    });
    await test.step('site model persists across pages, applies to local auto-translation and can be cleared', async () => {
      sent.length = 0;
      const openPopup = async () => {
        const popup = await context.newPage();
        await article.bringToFront();
        await popup.goto(`chrome-extension://${extensionId}/popup.html`);
        await expect(popup.locator('#auto-host')).toHaveText('auto-one.test');
        return popup;
      };
      await article.goto(one + '/site-model-manual');
      let popup = await openPopup();
      await expect(popup.locator('#model')).toHaveValue(PLAMO_DEFAULT);
      await popup.locator('#model').selectOption(MACOS_MODEL);
      await popup.locator('#save-site-model').evaluate((button: HTMLButtonElement) => button.click());
      await expect(popup.locator('#site-model')).toContainText('macOS標準翻訳');
      await expect(popup.locator('#auto-model')).toHaveText('自動翻訳 · macOS標準翻訳');
      await expect(popup.locator('#default-model')).toContainText('PLaMo 0.8B');
      await popup.close();
      await expect(article.locator('#body')).toContainText('English');
      expect((await ui({ type: 'UI_ACTION', action: 'translate' })).ok).toBe(true);
      await expect.poll(translated).toContain('日本語');
      expect(sent.at(-1)?.model).toBe(MACOS_MODEL);
      expect((await ui({ type: 'UI_AUTO_SITE', host: 'auto-one.test', mode: 'on' })).ok).toBe(true);
      await article.goto(one + '/site-model-next');
      await expect.poll(translated).toContain('日本語');
      expect(sent.at(-1)?.model).toBe(MACOS_MODEL);
      await article.goto(two + '/site-model-other');
      expect((await ui({ type: 'UI_AUTO_STATE' })).data).toMatchObject({ siteModel: null, model: PLAMO_DEFAULT });
      expect(await ui({ type: 'UI_SITE_MODEL', host: 'auto-one.test', model: null })).toMatchObject({ ok: false, error: 'AUTO_SITE_CHANGED' });
      await article.goto(one + '/site-model-clear');
      popup = await openPopup();
      await expect(popup.locator('#model')).toHaveValue(MACOS_MODEL);
      await popup.locator('#clear-site-model').evaluate((button: HTMLButtonElement) => button.click());
      await expect(popup.locator('#model')).toHaveValue(PLAMO_DEFAULT);
      await expect(popup.locator('#auto-model')).toHaveText('自動翻訳 · PLaMo 0.8B');
      await popup.close();
      await article.bringToFront();
      expect((await ui({ type: 'UI_SITE_MODEL', host: 'auto-one.test', model: 'gpt-6-luna' })).ok).toBe(true);
      await article.goto(one + '/site-model-cloud');
      await expect.poll(translated).toContain('日本語');
      expect(sent.at(-1)?.model).toBe(PLAMO_DEFAULT);
      expect(await ui({ type: 'UI_ACTION', action: 'translate' })).toMatchObject({ ok: false, error: 'CONSENT_REQUIRED' });
      expect((await ui({ type: 'UI_SITE_MODEL', host: 'auto-one.test', model: null })).ok).toBe(true);
      expect((await ui({ type: 'UI_AUTO_SITE', host: 'auto-one.test', mode: 'off' })).ok).toBe(true);
    });
    await test.step('independent articles, ARIA paragraphs and generic prose stay separate from page controls', async () => {
      sent.length = 0;
      await context.route('https://auto-two.test/layout-*', route => route.fulfill({
        contentType: 'text/html; charset=utf-8',
        body: route.request().url().endsWith('main') ? `<html lang="ja"><article><p>Promo before the main content.</p></article>
          <div role="main"><div role="toolbar"><div>Some toolbar text that should never be sent for translation.</div></div>
          <div><div id="one">The first passage is short.</div><div id="two">Another short passage follows.</div></div>
          <div role="paragraph" id="three">This paragraph explains how the browser can translate a page even when its interface uses a different language.</div>
          <div contenteditable="true">Text typed into an editable div.</div></div>` :
          `<div role="article"><p id="one">First independent article.</p></div>
          <article><p id="two">Second independent article.</p></article>`
      }));
      await article.goto(two + '/layout-main');
      expect((await ui({ type: 'UI_AUTO_SITE', host: 'auto-two.test', mode: 'on' })).ok).toBe(true);
      for (const id of ['one', 'two', 'three']) await expect(article.locator(`#${id} > [data-fathertongue="badge"]`)).toBeVisible();
      expect(sent.flatMap(job => job.segments.map(segment => segment.text)).sort()).toEqual([
        'Another short passage follows.', 'The first passage is short.', 'This paragraph explains how the browser can translate a page even when its interface uses a different language.'
      ]);
      await expect(article.locator('#three > [data-fathertongue="badge"]')).toHaveText('🇺🇸');
      await expect(article.locator('#three > [data-fathertongue="badge"]')).toHaveAttribute('aria-label', /英語.*原文を表示/);
      sent.length = 0;
      await article.goto(two + '/layout-articles');
      for (const id of ['one', 'two']) await expect(article.locator(`#${id} > [data-fathertongue="badge"]`)).toBeVisible();
      expect(sent.flatMap(job => job.segments.map(segment => segment.text))).toEqual([
        'First independent article.', 'Second independent article.'
      ]);
    });
    await test.step('Bluesky translates short and newly loaded post bodies as they enter the viewport', async () => {
      sent.length = 0;
      const later = 'We spent the afternoon walking through the park and talking about our plans for the next school year.';
      await context.route('https://bsky.app/profile/example.test', route => route.fulfill({
        contentType: 'text/html; charset=utf-8',
        body: `<html lang="ja"><main><div id="author">A Very Long Author Name That Should Stay in the Original Language</div>
          <div data-testid="profileHeaderDescription" lang="en-001">Researcher and writer.</div>
          <div id="first" data-testid="postText">A new book!</div>
          <div data-testid="postText" lang="ja">日本語の投稿です。</div>
          <div style="height:200vh"></div><div id="more"></div></main></html>`
      }));
      await article.goto('https://bsky.app/profile/example.test');
      await article.waitForLoadState('load');
      await expect.poll(() => worker.evaluate(async () => (await chrome.tabs.query({active:true,currentWindow:true}))[0]?.status)).toBe('complete');
      // Replay the snapshot that the popup took before the settings write finished.
      await worker.evaluate(() => {
        const query = chrome.tabs.query.bind(chrome.tabs);
        Object.assign(chrome.tabs, {query: async (q: chrome.tabs.QueryInfo) => {
          chrome.tabs.query = query;
          return (await query(q)).map(tab => ({...tab, status: 'loading'}));
        }});
      });
      expect((await ui({ type: 'UI_AUTO_SITE', host: 'bsky.app', mode: 'on' })).ok).toBe(true);
      const badge = article.locator('#first > [data-fathertongue="badge"]');
      await expect(badge).toHaveText('💭');
      await expect(article.locator('[data-testid="profileHeaderDescription"]')).toContainText('日本語');
      await expect(article.locator('[data-testid="profileHeaderDescription"] > [data-fathertongue="badge"]')).toHaveText('💭');
      await expect(article.locator('[data-testid="postText"][lang="ja"]')).toHaveText('日本語の投稿です。');
      await expect(article.locator('#author')).toContainText('A Very Long Author Name');
      await badge.click();
      await expect(article.locator('#first')).toContainText('A new book!');
      await badge.click();
      await expect(article.locator('#first')).toContainText('日本語');
      await article.locator('#more').evaluate((element, source) => {
        element.innerHTML = '<div><div id="later"></div><button>Share</button></div>';
        const post = element.querySelector('#later')!;
        post.textContent = source;
        post.setAttribute('data-testid', 'postText');
      }, later);
      expect(sent.flatMap(job => job.segments.map(segment => segment.text))).toEqual(['Researcher and writer.', 'A new book!']);
      await article.locator('#later').scrollIntoViewIfNeeded();
      await expect(article.locator('#later')).toContainText('日本語に翻訳済みです。');
      const detectedBadge = article.locator('#later > [data-fathertongue="badge"]');
      await expect(detectedBadge).toHaveText('🇺🇸');
      await detectedBadge.click();
      await expect(article.locator('#later')).toContainText(later);
      await expect(detectedBadge).toHaveAttribute('aria-label', /英語.*訳文を表示/);
      expect(sent.flatMap(job => job.segments.map(segment => segment.text))).toEqual(['Researcher and writer.', 'A new book!', later]);
    });
    await test.step('preserve explicit breaks and blank lines in both display modes', async () => {
      sent.length = 0;
      const url = two + '/hard-breaks';
      const source = ['The first line.', 'The second line.', '', 'The final line.'];
      const long = Array.from({ length: 10 }, (_, i) => `The text of line ${i + 1}.`);
      const translation = '日本語に翻訳済みです。';
      await context.route(url, route => route.fulfill({
        contentType: 'text/html; charset=utf-8',
        body: `<html lang="en"><main>
          <p id="br">${source.join('<br>')}</p>
          <p id="wrap" style="white-space:pre-wrap">${source.join('\n')}</p>
          <p id="long" style="white-space:pre-line">${long.join('\n')}</p>
          <p id="soft">A line in the HTML source.\nIts newline is collapsed.</p>
        </main>`
      }));
      await article.goto(url);
      const text = (selector: string) => article.locator(selector).evaluate(node => {
        const badge = node.querySelector('[data-fathertongue="badge"]');
        const value = (node as HTMLElement).innerText;
        return badge?.textContent && value.endsWith(badge.textContent) ? value.slice(0, -badge.textContent.length).trimEnd() : value;
      });
      const expected = source.map(s => s ? translation : '').join('\n');
      for (const id of ['br', 'wrap']) await expect.poll(() => text(`#${id}`)).toBe(expected);
      const longTranslation = long.map(() => translation).join('\n');
      await expect.poll(() => text('#long')).toBe(longTranslation);
      await expect.poll(() => text('#soft')).toBe(translation);
      expect(sent.flatMap(job => job.segments.map(segment => segment.text)).sort()).toEqual([
        ...source.filter(Boolean), ...long, 'A line in the HTML source. Its newline is collapsed.'
      ].sort());

      expect((await ui({ type: 'UI_VIEW', viewMode: 'bilingual' })).ok).toBe(true);
      for (const id of ['br', 'wrap']) {
        await expect.poll(() => text(`#${id}`)).toBe(source.join('\n'));
        await expect.poll(() => text(`#${id} + [data-fathertongue="translation"]`)).toBe(expected);
      }
      await expect.poll(() => text('#long + [data-fathertongue="translation"]')).toBe(longTranslation);
      expect((await ui({ type: 'UI_VIEW', viewMode: 'replace' })).ok).toBe(true);
      await article.locator('#wrap > [data-fathertongue="badge"]').click();
      await expect.poll(() => text('#wrap')).toBe(source.join('\n'));
      await article.locator('#wrap > [data-fathertongue="badge"]').click();
      await expect.poll(() => text('#wrap')).toBe(expected);
    });
    await test.step('YouTube and X translate visible prose independently of captions and notes', async () => {
      await worker.evaluate(async () => {
        const { preferences } = await chrome.storage.local.get('preferences');
        await chrome.storage.local.set({ preferences: { ...preferences, autoTranslate: true,
          autoSites: { ...preferences.autoSites, 'www.youtube.com': true, 'x.com': true } } });
      });
      for (const host of ['www.youtube.com', 'x.com']) {
        sent.length = 0;
        // The browser never calls a real platform. Even the icon is inline.
        await context.route('https://' + host + '/**', route => route.fulfill({
          contentType: 'text/html; charset=utf-8',
          body: '<link rel="icon" href="data:,"><main><h1>Public video heading</h1>' +
            '<article><div data-testid="tweetText">Public post text.</div></article>' +
            '<div id="movie_player"><p>Private player text</p><video></video></div>' +
            '<div data-testid="videoPlayer"><div data-testid="tweetText">Private captions</div></div>' +
            '<ytd-transcript-renderer><p id="transcript">Private transcript text.</p></ytd-transcript-renderer></main>'
        }));
        await article.goto('https://' + host + (host === 'x.com' ? '/home' : '/watch?v=FTdemo_0001'));
        expect((await ui({ type: 'UI_AUTO_STATE' })).data.host).toBe(host);
        await expect(article.locator(host === 'x.com' ? 'article [data-testid="tweetText"]' : 'main h1')).toContainText('日本語');
        expect((await ui({ type: 'UI_ACTION', action: 'state' })).data).toMatchObject({ allowed: true, captions: { active: false } });
        expect(await ui({ type: 'UI_CAPTIONS', action: 'start', saveNotes: true }))
          .toMatchObject({ ok: false, error: 'SESSION_INVALID' });
        expect(await ui({ type: 'LOCAL_FILE_DUB', message: { action: 'stop', session: crypto.randomUUID() } }))
          .toMatchObject({ ok: false, error: 'SESSION_INVALID' });
        await article.evaluate(() => getSelection()?.selectAllChildren(document.querySelector('#transcript')!));
        await ui({ type: 'UI_ACTION', action: 'selection' });
        await expect(article.locator('#transcript')).toHaveText('Private transcript text.');
        expect(sent.length).toBeGreaterThan(0);
        await expect.poll(async () => (await ui({ type: 'UI_ACTION', action: 'state' })).data.running).toBe(false);
        expect(JSON.stringify(sent)).not.toContain('Private');
      }
      await article.goto(two + '/ordinary');
      await expect.poll(translated).toContain('日本語');
    });
    const popup = await context.newPage();
    await popup.goto(`chrome-extension://${extensionId}/popup.html`);
    await expect(popup.locator('#model')).toHaveValue(PLAMO_DEFAULT);
    await popup.locator('#model').selectOption(MACOS_MODEL);
    await expect(popup.locator('#connection')).toContainText('macOS標準翻訳');
    await expect(popup.locator('#model')).toHaveValue(MACOS_MODEL);
    await popup.locator('.more > summary').click();
    await popup.locator('#save-default').click();
    await expect(popup.locator('#default-model')).toContainText('macOS標準翻訳');
    await popup.close();
    await article.bringToFront();
    await article.reload();
    await article.evaluate(() => scrollTo(0, 0));
    await expect.poll(translated).toContain('日本語');
    expect(sent.filter(job => job.model === MACOS_MODEL).flatMap(job => job.segments)).toContainEqual(
      expect.objectContaining({ text: 'English text for /ordinary.' }));
    expect(cloud.budget.data.entries).toEqual({});
  } finally {
    server.closeAllConnections();
    if (server.listening) await new Promise<void>(resolve => server.close(() => resolve()));
    await context.close();
    await rm(directory, { recursive: true, force: true });
  }
});


test('file player requires permission per run, isolates time windows and never transfers media or filenames', async () => {
  const directory = await mkdtemp(join(tmpdir(), 'ft-local-player-'));
  const extension = resolve(process.env.FATHERTONGUE_VIDEO_TEST_EXTENSION ?? 'dist/extension');
  const context = await chromium.launchPersistentContext(join(directory, 'profile'), {
    executablePath: await executable(), headless: true, args: [`--disable-extensions-except=${extension}`, `--load-extension=${extension}`]
  });
  const requests: Record<string, unknown>[] = [];
  const server = createServer(async (req, res) => {
    if (req.url !== '/v1/local/file-dub') { res.writeHead(404).end(); return; }
    let data = '';
    for await (const b of req) data += b;
    requests.push(JSON.parse(data));
    res.writeHead(200, { 'Content-Type': 'application/json' }).end(JSON.stringify({ waiting: false, originalVolume: 0.2 }));
  });
  try {
    await new Promise<void>((r, reject) => { server.once('error', reject); server.listen(testPort, '127.0.0.1', r); });
    const worker = context.serviceWorkers()[0] ?? await context.waitForEvent('serviceworker');
    const id = new URL(worker.url()).hostname;
    await worker.evaluate(preferences => chrome.storage.local.set({ interfaceLanguage: 'ja', preferences }),
      { ...initialPreferences('ja'), token: 'a'.repeat(43) });
    const page = context.pages()[0]!;
    // Default fixture is silent PCM in a WAV container. A silent WebM of at
    // least 30 seconds can exercise video decoding on a release test machine.
    const silent = silentWav();
    await page.goto(`chrome-extension://${id}/player.html`);
    const fixture = process.env.FATHERTONGUE_TEST_WEBM;
    await page.locator('#media').setInputFiles(fixture
      ? { name: 'private-media.webm', mimeType: 'video/webm', buffer: await readFile(fixture) }
      : { name: 'private-media.wav', mimeType: 'audio/wav', buffer: silent });
    const captions = '1\n00:00:00,000 --> 00:00:10,000\nTest &lt;b&gt;\n\n2\n00:00:18,000 --> 00:00:29,000\nAfter a jump.';
    await page.locator('#subtitles').setInputFiles({ name: 'private-line.srt', mimeType: 'text/plain', buffer: Buffer.from(captions) });
    const start = page.locator('#start');
    await expect(start).toBeDisabled();
    await expect(page.locator('#save')).not.toBeChecked();
    expect(requests).toHaveLength(0);
    // Replacing a file revokes both decisions, even if the file is invalid.
    await page.locator('#rights').check();
    await page.locator('#save').check();
    await page.locator('#name').fill('Not for storage');
    await page.locator('#subtitles').setInputFiles({ name: 'invalid.srt', mimeType: 'text/plain',
      buffer: Buffer.from('https://example.org/subtitles') });
    await expect(page.locator('#rights')).not.toBeChecked();
    await expect(page.locator('#save')).not.toBeChecked();
    await expect(page.locator('#name')).toHaveValue('');
    await expect(start).toBeDisabled();
    await page.locator('#rights').check();
    await start.click();
    await expect(page.locator('#notice')).toContainText('字幕を読み込めません');
    await expect(page.locator('#rights')).not.toBeChecked();
    expect(requests).toHaveLength(0);
    await page.locator('#subtitles').setInputFiles({ name: 'private-line.srt', mimeType: 'text/plain', buffer: Buffer.from(captions) });
    await page.locator('#rights').check();
    await start.click();
    await expect(page.locator('#caption')).toHaveText('Test <b>');
    await expect(page.locator('#caption b')).toHaveCount(0);
    await expect.poll(() => requests.some(r => r.playing === true)).toBe(true);
    const media = page.locator('video');
    await media.evaluate((v: HTMLVideoElement) => { v.playbackRate = 2; v.currentTime = 20; });
    await expect(page.locator('#caption')).toHaveText('After a jump.');
    await expect.poll(() => requests.some(r => r.revision === 1 && r.rate === 2 && Number(r.time) >= 20)).toBe(true);
    await media.evaluate((v: HTMLVideoElement) => { v.currentTime = 1; });
    await expect.poll(() => requests.some(r => r.revision === 2 && Number(r.time) < 10)).toBe(true);
    await page.locator('#stop').click();
    await expect.poll(() => requests.at(-1)?.action).toBe('stop');
    expect(requests.filter(r => r.action !== 'stop').every(r => r.authorized === true && r.saveNotes === false &&
      r.fileKey === undefined && r.noteName === undefined)).toBe(true);
    expect(await media.evaluate((v: HTMLVideoElement) => v.volume)).toBe(1);
    await expect(start).toBeDisabled();
    await page.locator('#rights').check();
    await page.locator('#save').check();
    await page.locator('#name').fill('Training');
    await start.click();
    await expect.poll(() => requests.some(r => r.saveNotes === true && r.noteName === 'Training' &&
      typeof r.fileKey === 'string' && /^[a-f0-9]{64}$/.test(r.fileKey))).toBe(true);
    await page.locator('#stop').click();
    await expect(page.locator('#save')).not.toBeChecked();
    await expect(page.locator('#rights')).not.toBeChecked();
    expect(JSON.stringify(requests)).not.toMatch(/private-(line|media)|Not for storage|blob:|data:|videoId|postId|audioStart/);
    await page.locator('#rights').check();
    await page.locator('#save').check();
    await page.reload();
    await expect(start).toBeDisabled();
    await expect(page.locator('#rights')).not.toBeChecked();
    await expect(page.locator('#save')).not.toBeChecked();
    const stored = await worker.evaluate(async () => JSON.stringify([await chrome.storage.local.get(), await chrome.storage.session.get()]));
    expect(stored).not.toMatch(/private-(line|media)|After a jump|Training/);
  } finally {
    server.closeAllConnections();
    if (server.listening) await new Promise<void>(resolve => server.close(() => resolve()));
    await context.close();
    await rm(directory, { recursive: true, force: true });
  }
});

function silentWav() {
  const silent = Buffer.alloc(44 + 8000 * 40, 128);
  silent.write('RIFF'); silent.writeUInt32LE(silent.length - 8, 4); silent.write('WAVEfmt ', 8);
  silent.writeUInt32LE(16, 16); silent.writeUInt16LE(1, 20); silent.writeUInt16LE(1, 22);
  silent.writeUInt32LE(8000, 24); silent.writeUInt32LE(8000, 28); silent.writeUInt16LE(1, 32);
  silent.writeUInt16LE(8, 34); silent.write('data', 36); silent.writeUInt32LE(silent.length - 44, 40);
  return silent;
}

test('YouTube and X dub only visible current captions after a popup click, with per-video opt-in', async () => {
  const directory = await mkdtemp(join(tmpdir(), 'ft-cc-'));
  const extension = join(directory, 'extension');
  await cp(resolve(process.env.FATHERTONGUE_VIDEO_TEST_EXTENSION ?? 'dist/extension'), extension, { recursive: true });
  const path = join(extension, 'manifest.json');
  const manifest = JSON.parse(await readFile(path, 'utf8'));
  // Give the temporary test popup the equivalent of an activeTab grant.
  manifest.host_permissions.push('https://www.youtube.com/*', 'https://x.com/*');
  await writeFile(path, JSON.stringify(manifest));
  const context = await chromium.launchPersistentContext(join(directory, 'profile'), {
    executablePath: await executable(), headless: true,
    args: ['--disable-extensions-except=' + extension, '--load-extension=' + extension, '--autoplay-policy=no-user-gesture-required']
  });
  const requests: any[] = [];
  const server = createServer(async (req, res) => {
    let data = '';
    for await (const b of req) data += b;
    res.setHeader('Content-Type', 'application/json');
    if (req.url === '/v1/status') { res.end(JSON.stringify({ models: [] })); return; }
    if (req.url === '/v1/local/status') {
      res.end(JSON.stringify({ models: [], macos: { slug: MACOS_MODEL, display_name: 'macOS標準翻訳', available: true } }));
      return;
    }
    if (req.url !== '/v1/local/live-dub') { res.writeHead(404).end('{}'); return; }
    const tick = JSON.parse(data);
    requests.push(tick);
    res.end(JSON.stringify({ waiting: false, saving: tick.saveNotes, start: tick.cues?.[0]?.start, originalVolume: 0.25 }));
  });
  try {
    await new Promise<void>((r, reject) => { server.once('error', reject); server.listen(testPort, '127.0.0.1', r); });
    const worker = context.serviceWorkers()[0] ?? await context.waitForEvent('serviceworker');
    const id = new URL(worker.url()).hostname;
    await worker.evaluate(preferences => chrome.storage.local.set({ interfaceLanguage: 'ja', preferences }),
      { ...initialPreferences('ja'), token: 'a'.repeat(43), autoTranslate: false });
    const page = context.pages()[0]!;
    const fixture = '<link rel="icon" href="data:,"><style>video{display:block;width:640px;height:300px}</style>';
    const media = '<video></video>';
    await context.route('https://www.youtube.com/**', route => route.fulfill({ contentType: 'text/html; charset=utf-8',
      body: fixture + '<ytd-watch-metadata><h1>My sample video</h1></ytd-watch-metadata>' +
        '<div id="movie_player">' + media + '<button class="ytp-subtitles-button" aria-pressed="false">CC</button>' +
        '<div class="ytp-caption-window-container"><span class="ytp-caption-segment" id="cc">First visible line.</span>' +
        '<span class="ytp-caption-segment" hidden>Unseen text.</span></div></div>' +
        '<div class="ytp-caption-window-container"><span class="ytp-caption-segment">Unseen other player.</span></div>' +
        '<ytd-transcript-renderer>Unseen transcript data.</ytd-transcript-renderer>' }));
    await context.route('https://x.com/**', route => route.fulfill({ contentType: 'text/html; charset=utf-8',
      body: fixture + '<article><a href="/example/status/4212"><time>Now</time></a>' +
        '<div data-testid="tweetText">Unseen post text.</div><div data-testid="videoPlayer">' + media + '</div></article>' }));
    const silent = silentWav();
    const play = async (url: string) => {
      await page.goto(url);
      await page.evaluate(async base64 => {
        const video = document.querySelector('video')!;
        video.src = 'data:audio/wav;base64,' + base64;
        video.volume = 0.75;
        await video.play();
      }, silent.toString('base64'));
    };
    await play('https://www.youtube.com/watch?v=FTdemo_0001');
    const popup = await context.newPage();
    await page.bringToFront();
    await popup.goto('chrome-extension://' + id + '/popup.html');
    const button = popup.locator('#captions-toggle');
    const save = popup.locator('#captions-save');
    const click = async () => { await expect(button).toBeEnabled(); await button.evaluate((b: HTMLButtonElement) => b.click()); };
    const toggleSave = () => save.evaluate((s: HTMLInputElement) => s.click());
    const volume = () => page.locator('video').evaluate((v: HTMLVideoElement) => v.volume);
    const stopped = async () => {
      await expect(button).toHaveText('吹き替えを開始');
      await expect(save).not.toBeChecked();
      await expect.poll(() => requests.at(-1)?.action).toBe('stop');
      await expect.poll(volume).toBe(0.75);
    };
    await expect(save).not.toBeChecked();
    expect(requests).toHaveLength(0);
    await click();
    await expect(button).toHaveText('吹き替えを停止');
    await expect(popup.locator('#captions-status')).toContainText('字幕を待っています');
    expect(requests).toHaveLength(0);
    await page.locator('button').evaluate(b => b.setAttribute('aria-pressed', 'true'));
    await expect.poll(() => requests.at(-1)?.cues?.[0]?.text).toBe('First visible line.');
    await expect.poll(volume).toBe(0.25);
    await page.evaluate(() => {
      const v = document.querySelector('video')!;
      v.playbackRate = 2;
      v.currentTime = 21;
    });
    await expect.poll(() => requests.some(m => m.revision > 0 && m.time > 20 && m.playing && !m.cues.length)).toBe(true);
    await page.locator('#cc').evaluate(n => { n.textContent = 'After seeking.'; });
    await expect.poll(() => requests.some(m => m.rate === 2 && m.time > 20 && m.cues?.[0]?.text === 'After seeking.')).toBe(true);
    await page.locator('video').evaluate(v => (v as HTMLVideoElement).pause());
    await expect.poll(() => requests.at(-1)?.playing).toBe(false);
    await expect.poll(volume).toBe(0.75);
    await click();
    await stopped();
    for (const m of requests.filter(r => r.action !== 'stop')) {
      expect(m.saveNotes).toBe(false);
      expect(m.videoId ?? m.noteName ?? m.url).toBeUndefined();
      if (m.time > 20) expect(JSON.stringify(m)).not.toContain('First visible');
    }
    await toggleSave();
    await page.locator('video').evaluate(v => (v as HTMLVideoElement).play());
    await click();
    await expect.poll(() => requests.at(-1)?.noteName).toBe('My sample video');
    expect(requests.at(-1)).toMatchObject({ videoId: 'FTdemo_0001', saveNotes: true, service: 'youtube' });
    await page.evaluate(() => history.pushState(null, '', '/watch?v=FTdemo_0002'));
    await stopped();
    await play('https://x.com/home');
    await page.evaluate(() => {
      const v = document.querySelector('video')!;
      const hidden = v.addTextTrack('captions', 'Unseen', 'es');
      hidden.mode = 'hidden';
      hidden.addCue(new VTTCue(0, 40, 'Unseen private track.'));
      const t = v.addTextTrack('subtitles', 'English', 'en');
      t.addCue(new VTTCue(0, 12, 'Post caption.'));
      t.addCue(new VTTCue(12, 21, 'Unseen skipped caption.'));
      t.addCue(new VTTCue(21, 40, 'Later visible caption.'));
      t.mode = 'disabled';
    });
    await expect(popup.locator('#captions')).toBeVisible();
    await expect(save).not.toBeChecked();
    await toggleSave();
    await click();
    await expect(button).toHaveText('吹き替えを停止');
    await expect(popup.locator('#captions-status')).toContainText('字幕を待っています');
    expect(requests.at(-1).action).toBe('stop');
    expect(await page.evaluate(() => Array.from(document.querySelector('video')!.textTracks).map(t => t.mode))).toEqual(['hidden','disabled']);
    await page.evaluate(() => { document.querySelector('video')!.textTracks[1]!.mode = 'showing'; });
    await expect.poll(() => requests.at(-1)?.cues?.[0]?.text).toBe('Post caption.');
    expect(requests.at(-1)).toMatchObject({ service: 'x', videoId: '4212', mediaIndex: 1, saveNotes: true });
    await page.evaluate(() => { document.querySelector('video')!.currentTime = 24; });
    await expect.poll(() => requests.at(-1)?.cues?.[0]?.text).toBe('Later visible caption.');
    await page.evaluate(() => { document.querySelector('video')!.textTracks[1]!.mode = 'hidden'; });
    await expect.poll(() => requests.at(-1)?.cues?.length).toBe(0);
    await expect.poll(volume).toBe(0.75);
    await page.evaluate(() => { document.querySelector('a')!.href = '/example/status/9843'; });
    await stopped();
    expect(JSON.stringify(requests)).not.toMatch(/Unseen|9843|FTdemo_0002|base64|https?:/);
    for (const m of requests.filter(r => r.action !== 'stop')) {
      expect(m.cues.length).toBeLessThanOrEqual(1);
      for (const c of m.cues) expect(m.playing && c.start <= m.time && m.time < c.end).toBe(true);
    }
  } finally {
    server.closeAllConnections();
    if (server.listening) await new Promise<void>(r => server.close(() => r()));
    await context.close();
    await rm(directory, { recursive: true, force: true });
  }
});
