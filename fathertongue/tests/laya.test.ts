import assert from 'node:assert/strict';
import test from 'node:test';
import { routePage, Laya } from '../server/src/laya.ts';
import type { Tier } from '../server/src/laya.ts';
import { MACOS_MODEL, LAYA_MODEL, LAYA_PLAN_PREFIX, PLAMO_DEFAULT, isLocalModel, requestId } from '../shared/protocol.ts';
import type { JobInput } from '../shared/protocol.ts';
import type { Translator } from '../server/src/openai.ts';

const input: JobInput = { requestId: requestId(), model: LAYA_MODEL, targetLanguage: 'ja',
  segments: ['specialist', 'general', 'everyday', 'specialist'].map((text, i) => ({ text, id: 's' + i, sourceLanguage: 'en' })) };
const laya = { classify: async (s: string) => s as Tier };
function stub(mode: Translator['mode'] = 'local', calls: JobInput[] = []): Translator {
  return { mode, ready: () => true, count: async () => 0, translate: async job => {
    calls.push(job);
    return { valid: true, translations: job.segments.map(s => ({ id: s.id, text: job.model })), cost: 0n, inputTokens: 0, outputTokens: 0 };
  } };
}
const signal = new AbortController().signal;

test('auto local never sends a passage to a connected plan and restores input order', async () => {
  const calls: JobInput[] = [];
  assert.ok(isLocalModel(LAYA_MODEL));
  const result = await routePage(input, signal, laya, stub(), stub(), stub('chatgpt', calls));
  assert.deepEqual(result.translations?.map(t => t.text), ['plamo-3-translate-2b-local', PLAMO_DEFAULT, MACOS_MODEL, 'plamo-3-translate-2b-local']);
  assert.equal(calls.length, 0);
});

test('only explicit plan mode groups specialist passages, never falls back to API', async () => {
  const calls: JobInput[] = [];
  const hybrid = { ...input, model: LAYA_PLAN_PREFIX + 'gpt-test' };
  assert.ok(!isLocalModel(hybrid.model));
  await assert.rejects(routePage(hybrid, signal, laya, stub(), stub(), stub('api', calls)), /PLAN_UNSUPPORTED/);
  await routePage(hybrid, signal, laya, stub(), stub(), stub('chatgpt', calls));
  assert.equal(calls.length, 1);
  assert.equal(calls[0]!.model, 'gpt-test');
  assert.deepEqual(calls[0]!.segments.map(s => s.id), ['s0','s3']);
});

test('non-Japanese targets, protected inline text and unsupported sources use Apple', async () => {
  for (const job of [{ ...input, targetLanguage: 'fr' as const }, { ...input, segments: input.segments.map(s => ({ ...s, pinnedParts: [0] })) },
    { ...input, segments: input.segments.map(s => ({ ...s, sourceLanguage: 'de' })) }]) {
    const out = await routePage(job, signal, laya, stub(), stub());
    assert.ok(out.translations!.every(t => t.text === MACOS_MODEL));
  }
});

test('Laya MLX offline smoke test', {skip: !process.env.FATHERTONGUE_TEST_LAYA}, async () => {
  const engine = new Laya();
  try {
    assert.ok(engine.ready());
    assert.equal(await engine.classify('Good morning! How are you today?', signal), 'everyday');
    assert.equal(await engine.classify('We perform a blow-up along a smooth center to resolve the singularity.', signal), 'specialist');
    assert.equal(await engine.classify('群の準同型の核は正規部分群となる。', signal), 'specialist');
  } finally { engine.close(); }
});
