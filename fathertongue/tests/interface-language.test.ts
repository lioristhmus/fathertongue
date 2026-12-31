import { test } from 'node:test';
import assert from 'node:assert/strict';
import { resolveInterfaceLocale, validUiLanguage } from '../extension/src/i18n.ts';

test('interface language follows the primary browser language and falls back to English', () => {
  for (const [browser, expected] of [
    ['ja-JP', 'ja'], ['zh-CN', 'zh-Hans'], ['zh-TW', 'zh-Hans'], ['ko-KR', 'ko'],
    ['fr-CA', 'fr'], ['es-419', 'es'], ['en-GB', 'en'], ['de-DE', 'en'], [undefined, 'en']
  ] as const) {
    assert.equal(resolveInterfaceLocale(undefined, browser), expected);
  }
  assert.equal(validUiLanguage(undefined), 'system');
  assert.equal(validUiLanguage('invalid'), 'system');
  assert.equal(resolveInterfaceLocale('ja', 'en-US'), 'ja');
  assert.equal(resolveInterfaceLocale('ko', 'ja-JP'), 'ko');
});
