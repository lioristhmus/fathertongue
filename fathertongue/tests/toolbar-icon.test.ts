import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { test } from 'node:test';
import { Activity } from '../extension/src/translation-state.ts';

test('toolbar uses black or white for every state, including existing tabs when appearance changes', async () => {
  const icons = new Map<number | undefined, Record<number, string>>();
  const states = [{}, { watching: true }, { running: true }, { done: 1 }, { done: 1, hidden: true }, { error: 'problem' }];
  const url = 'chrome-extension://test/appearance.html';
  let created = 0;
  Object.defineProperty(globalThis, 'chrome', { configurable: true, value: {
    runtime: {
      ContextType: { OFFSCREEN_DOCUMENT: 'OFFSCREEN_DOCUMENT' },
      getURL: (path: string) => 'chrome-extension://test/' + path,
      getContexts: async () => [],
      sendMessage: async ({ type }: {type: string}) => type === 'READ_TOOLBAR_THEME'
    },
    offscreen: {
      Reason: { MATCH_MEDIA: 'MATCH_MEDIA' },
      createDocument: async (details: chrome.offscreen.CreateParameters) => {
        assert.equal(details.url, url);
        assert.deepEqual(details.reasons, ['MATCH_MEDIA']);
        created++;
      }
    },
    action: { setIcon: async (data: {tabId?: number; path: Record<number, string>}) => icons.set(data.tabId, data.path) },
    tabs: {
      query: async () => [...states.map((_, i) => ({ id: i + 1 })), { id: 10, incognito: true }],
      sendMessage: async (id: number) => states[id - 1]
    }
  } });
  const { toolbarIcon, refreshAppearance } = await import('../extension/src/toolbar-icon.ts');
  await Promise.all(Activity.options.map((name, i) => toolbarIcon(i + 1, name)));
  async function check(suffix: string) {
    assert.equal(created, 1);
    assert.equal(icons.size, 7);
    assert.equal(icons.get(undefined)?.[16], 'icons/idle' + suffix + '-16.png');
    for (const [i, name] of Activity.options.entries()) {
      for (const n of [16, 32]) {
        const path = `icons/${name}${suffix}-${n}.png`;
        assert.equal(icons.get(i + 1)?.[n], path);
        const png = await readFile('extension/' + path);
        assert.equal(png.readUInt32BE(16), n);
        assert.equal(png.readUInt32BE(20), n);
      }
    }
  }
  await check('-dark');
  await refreshAppearance(false);
  await check('');
  await refreshAppearance(true);
  await check('-dark');
});
