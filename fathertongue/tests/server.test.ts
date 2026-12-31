import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, readFile, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { request as httpRequest } from 'node:http';
import OpenAI from 'openai';
import { JobInput, LIMITS, allowedPage, chars, month, requestId } from '../shared/protocol.ts';
import { Budget } from '../server/src/budget.ts';
import { budgetAmount } from '../server/src/config.ts';
import { Jobs } from '../server/src/jobs.ts';
import { createApp } from '../server/src/http.ts';
import { digest } from '../server/src/auth.ts';
import { OpenAITranslator, usageCost, validTranslations } from '../server/src/openai.ts';
import type { Translator, TranslationResponse } from '../server/src/openai.ts';

const input = (): JobInput => ({ requestId: requestId(), model: 'gpt-6-luna', targetLanguage: 'ja', segments: [{ id: 's0', text: 'A number is not a proof.' }] });
function fake(overrides: Partial<Translator> = {}): Translator {
  return { ready: () => true, count: async () => 100, translate: async i => ({ valid: true, translations: i.segments.map(s => ({ id: s.id, text: '数は証明ではありません。' })), cost: 50_000n, inputTokens: 100, outputTokens: 80 }), ...overrides };
}
async function fixture<T>(fn: (directory: string, ledger: Budget) => Promise<T>, limit = budgetAmount()) {
  const dir = await mkdtemp(join(tmpdir(), 'fathertongue-test-'));
  try { return await fn(dir, await Budget.load(dir, limit)); } finally { await rm(dir, { recursive: true, force: true }); }
}
async function finished(jobs: Jobs) {
  const end = Date.now() + 3000;
  while (jobs.current && Date.now() < end) await new Promise(r => setTimeout(r, 5));
  assert.equal(jobs.current, undefined, 'job must terminate');
}

test('closed input schema bounds Unicode, models, IDs, extra fields and URL injection', () => {
  assert.equal(chars('a😀あ'), 3);
  assert.equal(JobInput.safeParse(input()).success, true);
  assert.equal(JobInput.safeParse({ ...input(), url: 'http://localhost/secret' }).success, false);
  assert.equal(JobInput.safeParse({ ...input(), model: 'https://untrusted.example/model' }).success, false);
  assert.equal(JobInput.safeParse({ ...input(), segments: [{ id: 's0', text: '😀'.repeat(4001) }] }).success, false);
  assert.equal(JobInput.safeParse({ ...input(), segments: [{ id: 's0', text: 'one' }, { id: 's0', text: 'two' }] }).success, false);
});
test('page translation supports YouTube and X but not media, embeds, messages or API paths', () => {
  for (const host of ['www.youtube.com', 'm.youtube.com', 'music.youtube.com', 'x.com', 'mobile.twitter.com']) {
    assert.equal(allowedPage('https://' + host + '/watch', []), true);
    assert.equal(allowedPage('https://' + host + '/watch', [host]), false);
    for (const path of ['embed/123', 'youtubei/v1', 'api', 'i/api/data', 'messages', 'i/chat/123']) {
      assert.equal(allowedPage('https://' + host + '/' + path, []), false);
    }
    assert.equal(allowedPage('http://' + host, []), false);
  }
  for (const host of ['YouTube.com.', 'youtu.be', 'www.youtube-nocookie.com', 'video.twimg.com', 'r1.googlevideo.com',
      'i.ytimg.com', 'youtube.googleapis.com', 'youtubei.googleapis.com', 'www.youtubeeducation.com']) {
    assert.equal(allowedPage('https://' + host + '/watch', []), false, host);
    assert.equal(allowedPage('http://' + host + ':8000/watch', ['news.test']), false, host);
  }
  for (const host of ['x.com.example.org', 'box.com', 'notyoutube.com']) {
    assert.equal(allowedPage('https://' + host, []), true, host);
  }
});
test('site exclusion uses host boundaries and rejects local/private/special pages', () => {
  assert.equal(allowedPage('https://news.example.org/article', ['example.org']), true);
  assert.equal(allowedPage('https://news.example.org/article', ['*.example.org']), false);
  assert.equal(allowedPage('https://badexample.org', ['example.org']), true);
  for (const url of ['file:///etc/hosts', 'chrome://settings', 'http://127.0.0.1', 'http://10.0.0.1', 'http://172.16.0.3', 'http://192.168.1.1', 'http://[::1]', 'http://localhost:9000', 'http://service.local', 'https://user:password@example.org']) assert.equal(allowedPage(url, []), false, url);
});
test('usage accounts for cache lifetimes and counts reasoning output once', () => {
  const result = usageCost('gpt-6-luna', { input_tokens: 1000, output_tokens: 100, input_tokens_details: { cached_tokens: 200, cache_write_tokens: 500, cache_write_tokens_details: { ttl_30m_tokens: 300, ttl_12h_tokens: 200 } }, output_tokens_details: { reasoning_tokens: 30 } });
  assert.equal(result.cost, 169_500n);
  assert.throws(() => usageCost('gpt-6-luna', { input_tokens: 10, output_tokens: 10, input_tokens_details: { cache_write_tokens: 5 } }), /USAGE_UNKNOWN/);
  assert.throws(() => usageCost('gpt-6-luna', { input_tokens: 10, output_tokens: 10, input_tokens_details: { cached_tokens: 11 } }), /USAGE_UNKNOWN/);
});
test('output requires exact unique segment IDs and nonempty translations', () => {
  assert.equal(validTranslations(input(), { translations: [{ id: 'wrong', text: 'hello' }] }), undefined);
  assert.equal(validTranslations(input(), { translations: [{ id: 's0', text: '' }] }), undefined);
  assert.equal(validTranslations(input(), { translations: [{ id: 's0', text: '訳文' }], tool: 'execute' }), undefined);
});
test('successful job settles once; duplicate submission never generates twice; disk contains metadata only', async () => fixture(async (dir, ledger) => {
  let calls = 0;
  const adapter = fake(), original = adapter.translate;
  adapter.translate = async (...args) => { calls++; return original(...args); };
  const jobs = new Jobs(ledger, adapter), job = input();
  await jobs.start(job); await finished(jobs);
  assert.equal(jobs.result(job.requestId).status, 'completed');
  assert.equal(ledger.spent(), 50_000n); assert.equal(ledger.reserved(), 0n);
  await assert.rejects(jobs.start(job), /REQUEST_ALREADY_ACCEPTED/); assert.equal(calls, 1);
  const persisted = await readFile(join(dir, 'usage.json'), 'utf8');
  assert.equal(persisted.includes(job.segments[0]!.text), false); assert.equal(persisted.includes('数は'), false);
  const reopened = await Budget.load(dir, budgetAmount());
  await assert.rejects(new Jobs(reopened, adapter).start(job), /REQUEST_ALREADY_ACCEPTED/);
}));
test('polling during terminal ledger persistence waits for the result instead of expiring it', async () => fixture(async (_dir, ledger) => {
  let reached!: () => void, release!: () => void;
  const atSettlement = new Promise<void>(r => { reached = r; });
  const hold = new Promise<void>(r => { release = r; });
  const settle = ledger.settle.bind(ledger);
  ledger.settle = async (...args) => { await settle(...args); reached(); await hold; };
  const jobs = new Jobs(ledger, fake()), job = input();
  await jobs.start(job); await atSettlement;
  try { assert.equal(ledger.data.entries[job.requestId]!.state, 'completed'); assert.equal(jobs.result(job.requestId).status, 'running'); }
  finally { release(); }
  await finished(jobs); assert.equal(jobs.result(job.requestId).status, 'completed');
}));
test('budget is reserved before generation and insufficient balance prevents generation', async () => fixture(async (_dir, ledger) => {
  let calls = 0;
  const jobs = new Jobs(ledger, fake({ translate: async () => { calls++; throw Error('must not happen'); } }));
  const job = input(); await jobs.start(job); await finished(jobs);
  assert.equal(calls, 0); assert.equal(jobs.result(job.requestId).error, 'BUDGET_EXCEEDED');
  assert.equal(ledger.reserved(), 0n);
}, 100n));
test('global single execution rejects overlapping tabs', async () => fixture(async (_dir, ledger) => {
  let resolve!: (value: TranslationResponse) => void;
  const jobs = new Jobs(ledger, fake({ translate: async () => new Promise(r => { resolve = r; }) }));
  await jobs.start(input());
  while (!resolve) await new Promise(r => setTimeout(r, 5));
  assert.ok(ledger.reserved() > 0n);
  await assert.rejects(jobs.start(input()), /SERVER_BUSY/);
  resolve({ valid: true, translations: [{ id: 's0', text: '訳文' }], cost: 0n, inputTokens: 100, outputTokens: 0 }); await finished(jobs);
}));
test('lost generation response freezes reservations across restart until explicit reconciliation', async () => fixture(async (dir, ledger) => {
  const job = input(); const jobs = new Jobs(ledger, fake({ translate: async () => { throw Error('connection lost'); } }));
  await jobs.start(job); await finished(jobs);
  assert.equal(jobs.result(job.requestId).status, 'unknown'); assert.ok(ledger.reserved() > 0n);
  const loaded = await Budget.load(dir, budgetAmount());
  assert.equal(loaded.blocked(), true); assert.equal(loaded.reserved(), ledger.reserved());
  await assert.rejects(new Jobs(loaded, fake()).start(input()), /USAGE_UNKNOWN/);
  await loaded.reconcile(job.requestId, 200n); assert.equal(loaded.blocked(), false); assert.equal(loaded.spent(), 200n);
}));
test('running crash is unknown; counting crash is safe to cancel; previous-month IDs cannot regenerate', async () => fixture(async (dir, ledger) => {
  const a = input(); await ledger.accept(a.requestId, a.model); await ledger.reserve(a.requestId, 100n);
  const b = input(); await ledger.accept(b.requestId, b.model); await ledger.state(b.requestId, 'counting');
  const loaded = await Budget.load(dir, budgetAmount());
  assert.equal(loaded.data.entries[a.requestId]!.state, 'unknown'); assert.equal(loaded.data.entries[b.requestId]!.state, 'cancelled');
  await loaded.reconcile(a.requestId, 0n);
  await assert.rejects(loaded.accept(`2000-01:${crypto.randomUUID()}`, a.model), /REQUEST_EXPIRED/);
}));
test('invalid translation with known usage is charged and is not displayed as completed', async () => fixture(async (_dir, ledger) => {
  const jobs = new Jobs(ledger, fake({ translate: async () => ({ valid: false, cost: 100n, inputTokens: 100, outputTokens: 0 }) }));
  const job = input(); await jobs.start(job); await finished(jobs);
  assert.equal(jobs.result(job.requestId).error, 'OUTPUT_INVALID'); assert.equal(ledger.spent(), 100n); assert.equal(ledger.blocked(), false);
}));
test('cancellation after dispatch retains uncertain charges and prevents auto retry', async () => fixture(async (_dir, ledger) => {
  let dispatched!: () => void;
  const started = new Promise<void>(resolve => { dispatched = resolve; });
  const jobs = new Jobs(ledger, fake({ translate: async (_i, signal) => new Promise((_r, reject) => { signal.addEventListener('abort', () => reject(Error('aborted')), { once: true }); dispatched(); }) }));
  const job = input(); await jobs.start(job);
  await started; jobs.cancel(job.requestId); await finished(jobs);
  assert.equal(ledger.blocked(), true); assert.ok(ledger.reserved() > 0n);
}));
test('corrupt ledger refuses startup rather than resetting costs', async () => fixture(async (dir) => {
  await writeFile(join(dir, 'usage.json'), '{invalid');
  await assert.rejects(Budget.load(dir, budgetAmount()), /LEDGER_UNREADABLE/);
}));
test('HTTP checks Host, Origin and token independently; never proxies unvalidated input', async () => fixture(async (_dir, ledger) => {
  const token = 'a'.repeat(43), extensionId = 'a'.repeat(32);
  let calls = 0;
  const jobs = new Jobs(ledger, fake({ count: async () => { calls++; return 100; } }));
  let pages = 0;
  const server = createApp({ extensionId, tokenHash: digest(token) }, jobs, { onPageTranslated: () => { pages++; } });
  await new Promise<void>(r => server.listen(0, '127.0.0.1', r));
  const port = (server.address() as { port: number }).port;
  const headers = { Origin: `chrome-extension://${extensionId}`, Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' };
  const call = (path: string, data: unknown = {}, override: Record<string, string> = {}) => fetch(`http://127.0.0.1:${port}${path}`, { method: 'POST', headers: { ...headers, ...override }, body: JSON.stringify(data) });
  try {
    assert.equal((await call('/v1/status')).status, 200);
    const legacy = { action: 'audioStart', session: crypto.randomUUID() };
    assert.equal((await call('/v1/local/youtube', legacy)).status, 404);
    assert.equal((await call('/v1/local/file-dub', legacy)).status, 400);
    assert.equal((await call('/v1/local/live-dub', legacy)).status, 400);
    assert.equal((await call('/v1/local/live-dub', legacy, { Authorization: '' })).status, 401);
    assert.equal((await call('/v1/local/file-dub', legacy, { Authorization: '' })).status, 401);
    assert.equal((await call('/v1/status', {}, { Origin: 'https://evil.example' })).status, 403);
    assert.equal((await call('/v1/status', {}, { Origin: '' })).status, 403);
    assert.equal((await call('/v1/status', {}, { Authorization: '' })).status, 401);
    assert.equal((await call('/v1/local/usage/page', {}, { Authorization: '' })).status, 401);
    assert.equal((await call('/v1/local/usage/page', { url: 'https://example.org' })).status, 400);
    assert.equal(pages, 0);
    assert.equal((await call('/v1/local/usage/page')).status, 200);
    assert.equal(pages, 1);
    const wrongHost = await new Promise<number | undefined>((resolve, reject) => {
      const req = httpRequest({ host: '127.0.0.1', port, path: '/v1/status', method: 'POST', headers: { ...headers, Host: 'evil.example' } }, res => { res.resume(); resolve(res.statusCode); });
      req.on('error', reject); req.end('{}');
    });
    assert.equal(wrongHost, 403);
    assert.equal((await call('/v1/jobs', { ...input(), url: 'https://evil.example' })).status, 400);
    assert.equal((await call('/v1/jobs', { text: 'a'.repeat(66_000) })).status, 413);
    assert.equal((await call('/v1/jobs', input(), { 'Content-Encoding': 'gzip' })).status, 400);
    assert.equal(calls, 0);
    const preflight = await fetch(`http://127.0.0.1:${port}/v1/jobs`, { method: 'OPTIONS', headers: { Origin: headers.Origin, 'Access-Control-Request-Method': 'POST', 'Access-Control-Request-Headers': 'authorization, content-type' } });
    assert.equal(preflight.status, 204);
    const accepted = input(); assert.equal((await call('/v1/jobs', accepted)).status, 202); await finished(jobs);
    assert.equal((await call('/v1/jobs', accepted)).status, 409);
  } finally { server.closeAllConnections(); await new Promise<void>(r => server.close(() => r())); }
}));
test('official SDK counts the exact input and uses a nonstored, tool-free, no-retry response request', async () => {
  const requests: { url: string; body: any }[] = [];
  const adapter = new OpenAITranslator(undefined);
  adapter.client = new OpenAI({ apiKey: 'test-key', maxRetries: 0, fetch: async (url, init) => {
    const body = JSON.parse(String(init?.body)); requests.push({ url: String(url), body });
    const count = String(url).endsWith('/input_tokens');
    return new Response(JSON.stringify(count ? { input_tokens: 100, object: 'response.input_tokens' } : { id: 'resp_test', object: 'response', status: 'completed', model: 'gpt-6-luna', service_tier: 'default', output: [{ type: 'message', role: 'assistant', content: [{ type: 'output_text', text: '{"translations":[{"id":"s0","text":"数は証明ではありません。"}]}', annotations: [] }] }], usage: { input_tokens: 100, output_tokens: 80, input_tokens_details: { cached_tokens: 0, cache_write_tokens: 0 } } }), { headers: { 'Content-Type': 'application/json' } });
  } });
  const job = input(); await adapter.count(job, new AbortController().signal);
  const result = await adapter.translate(job, new AbortController().signal);
  assert.equal(result.valid, true);
  const first = requests[0]!.body, second = requests[1]!.body;
  assert.equal(first.input, second.input); assert.deepEqual(first.text, second.text); assert.equal(first.instructions, second.instructions);
  assert.equal(second.store, false); assert.equal(second.stream, false); assert.equal(second.tools, undefined); assert.equal(second.max_output_tokens, LIMITS.outputTokens); assert.equal(second.prompt_cache_options.mode, 'explicit');
});
