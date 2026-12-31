import test from 'node:test';
import assert from 'node:assert/strict';
import { inlineInput, inlineParts } from '../shared/inline.ts';
import { retryAfter } from '../shared/retry.ts';
import { validTranslations, providerInput } from '../server/src/openai.ts';
import { JobResultSchema, PreferencesUpdate, requestId } from '../shared/protocol.ts';

test('inline translations keep all existing text-node boundaries while allowing natural word order', () => {
  const source = inlineInput(['Read ', 'this link', ' carefully.']);
  assert.deepEqual(inlineParts(source, '<ft0>よく</ft0><ft1>このリンク</ft1><ft2>を読んでください。</ft2>'), ['よく', 'このリンク', 'を読んでください。']);
  for (const bad of ['訳文だけ', '<ft0>訳</ft0>', '<ft0> </ft0><ft1> </ft1><ft2> </ft2>', '余計<ft0>訳</ft0><ft1>リンク</ft1><ft2>文</ft2>']) assert.equal(inlineParts(source, bad), undefined);
  assert.deepEqual(inlineParts(inlineInput(['The', 'feature', '.']), '<ft0></ft0><ft1>その機能</ft1><ft2></ft2>'), ['', 'その機能', '']);
  assert.deepEqual(inlineParts(source, '<ft2>続行前に</ft2><ft1>このリンク</ft1><ft0>を読んでください。</ft0>'), ['を読んでください。', 'このリンク', '続行前に']);
  const input = { requestId: requestId(), model: 'test', targetLanguage: 'ja' as const, segments: [{ id: 's0', text: source }] };
  assert.equal(validTranslations(input, { translations: [{ id: 's0', text: 'マーカー欠落' }] }), undefined);
  assert.deepEqual(inlineParts('Plain paragraph.', '<script>literal</script>'), ['<script>literal</script>']);
});
test('retry times accept server seconds or dates and reject unknown or unreasonable values', () => {
  const now = Date.UTC(2026, 9, 24);
  assert.equal(retryAfter('12', now), now + 12_000);
  assert.equal(retryAfter(new Date(now + 60_000).toUTCString(), now), now + 60_000);
  for (const value of [null, '', '-2', 'unknown', '999999999', new Date(now - 60_000).toUTCString()]) assert.equal(retryAfter(value, now), undefined);
  assert.equal(JobResultSchema.parse({ requestId: requestId(), status: 'failed', retryAt: now }).retryAt, now);
  assert.equal(PreferencesUpdate.parse({ model: 'test', targetLanguage: 'ja', excludedHosts: [], consent: false }).viewMode, 'replace');
});
test('structured provider parts can reorder without losing or duplicating inline positions', () => {
  const input = { requestId: requestId(), model: 'test', targetLanguage: 'ja' as const, segments: [{ id: 's0', text: inlineInput(['Read', 'the guide', 'before continuing.']) }] };
  assert.equal(providerInput(input).segments[0]!.parts.length, 3);
  const parts = [{ id: 'p2', text: '続行する前に、' }, { id: 'p1', text: 'ガイド' }, { id: 'p0', text: 'を読んでください。' }];
  assert.equal(validTranslations(input, { translations: [{ id: 's0', parts }] })?.[0]?.text, '<ft2>続行する前に、</ft2><ft1>ガイド</ft1><ft0>を読んでください。</ft0>');
  for (const bad of [parts.slice(1), [parts[0], parts[1], parts[1]], [...parts, { id: 'p9', text: '余分' }]]) assert.equal(validTranslations(input, { translations: [{ id: 's0', parts: bad }] }), undefined);
});
test('opaque math and code must retain their exact marker and part id in every response format', () => {
  for (const marker of ['[math]', '[code]']) {
    const input = { requestId: requestId(), model: 'test', targetLanguage: 'ja' as const, segments: [{ id: 's0', text: inlineInput(['Let', marker, 'be fixed.']) }] };
    const parts = [{ id: 'p1', text: marker }, { id: 'p0', text: 'を' }, { id: 'p2', text: '固定する。' }];
    assert.ok(validTranslations(input, { translations: [{ id: 's0', parts }] }));
    for (const bad of ['', 'invented contents', `${marker}。`, ` ${marker}`, marker === '[math]' ? '[code]' : '[math]']) {
      assert.equal(validTranslations(input, { translations: [{ id: 's0', parts: [{ ...parts[0], text: bad }, ...parts.slice(1)] }] }), undefined);
      assert.equal(validTranslations(input, { translations: [{ id: 's0', text: `<ft1>${bad}</ft1><ft0>を</ft0><ft2>固定する。</ft2>` }] }), undefined);
    }
  }
});
test('indexed output requires every part key and an exact reading-order permutation', () => {
  const input = { requestId: requestId(), model: 'test', targetLanguage: 'ja' as const, segments: [{ id: 's0', text: inlineInput(['Let', '[math]', 'be fixed.']) }] };
  const parts = { p0: 'を', p1: '[math]', p2: '固定する。' };
  const value = (parts: Record<string, string>, order: string[]) => ({ translations: { s0: { parts, order } } });
  assert.equal(validTranslations(input, value(parts, ['p1', 'p0', 'p2']))?.[0]?.text, '<ft1>[math]</ft1><ft0>を</ft0><ft2>固定する。</ft2>');
  for (const bad of [value(parts, ['p0', 'p0', 'p2']), value(parts, ['p1', 'p2']), value({ ...parts, p9: 'extra' }, ['p1', 'p0', 'p2']), value({ p0: 'を', p2: '固定する。' }, ['p0', 'p2']), value({ ...parts, p1: 'changed' }, ['p1', 'p0', 'p2'])]) assert.equal(validTranslations(input, bad), undefined);
});
