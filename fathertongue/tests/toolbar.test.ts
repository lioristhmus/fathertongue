import assert from 'node:assert/strict';
import { test } from 'node:test';
import { openToolbar, prepareToolbar } from '../extension/src/toolbar.ts';

const tab = { id: 7, active: true, windowId: 5, url: 'https://x.com/home' } as chrome.tabs.Tab;
function stub(major = 159) {
  const state = { badge: '', popup: 'popup.html', opens: 0, current: tab, show: async () => {} };
  const action = {
    setPopup: async ({ popup }: chrome.action.PopupDetails) => { state.popup = popup; },
    getBadgeText: async () => state.badge,
    setBadgeText: async ({ text }: {text: string}) => { state.badge = text; },
    openPopup: async ({ windowId }: { windowId: number }) => {
      assert.equal(windowId, tab.windowId);
      assert.equal(state.popup, 'popup.html');
      state.opens++;
      await state.show();
    },
  };
  Object.defineProperty(globalThis, 'navigator', { configurable: true, value: { userAgent: 'Chrome/' + major } });
  Object.defineProperty(globalThis, 'chrome', { configurable: true, value: {
    action, tabs: { get: async (id: number) => { assert.equal(id, tab.id); return state.current; } }
  } });
  return state;
}

test('keep native popup on other sites, private tabs and unsupported browsers', async () => {
  const legacy = stub(126);
  await prepareToolbar(tab);
  assert.equal(legacy.popup, 'popup.html');
  const s = stub();
  for (const url of ['https://example.net/', 'https://x.com.evil.com/', undefined]) await prepareToolbar({...tab, url});
  await prepareToolbar({...tab, incognito: true});
  assert.equal(s.popup, 'popup.html');
});

test('the X toolbar acknowledges a single click during a slow open, then clears and re-arms', async () => {
  const s = stub();
  await prepareToolbar(tab);
  assert.equal(s.popup, '');
  s.show = async () => {
    assert.equal(s.badge, '…');
    await openToolbar(tab);
    await prepareToolbar(tab);
    assert.equal(s.popup, 'popup.html');
  };
  await openToolbar(tab);
  assert.equal(s.opens, 1);
  assert.equal(s.badge, '');
  assert.equal(s.popup, '');
});

test('keep the caption indicator intact and fall back to a native click on error', async () => {
  const s = stub();
  s.badge = 'CC';
  await prepareToolbar(tab);
  s.show = async () => { assert.equal(s.badge, 'CC'); throw new Error('window not focused'); };
  await assert.rejects(openToolbar(tab), /not focused/);
  assert.equal(s.badge, 'CC');
  assert.equal(s.popup, 'popup.html');
  s.badge = '';
  s.show = async () => { s.badge = 'CC'; };
  await openToolbar(tab);
  assert.equal(s.badge, 'CC');
});

test('a tab change during startup must not open the popup for another tab', async () => {
  const s = stub();
  s.current = {...tab, active: false};
  await prepareToolbar(tab);
  await openToolbar(tab);
  assert.equal(s.opens, 0);
  assert.equal(s.badge, '');
  assert.equal(s.popup, 'popup.html');
});
