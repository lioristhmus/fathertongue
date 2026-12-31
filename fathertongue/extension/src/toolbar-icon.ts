import { type Activity, activityOf } from './translation-state.ts';

let dark = false;
function paint(tabId: number | undefined, activity: Activity) {
  const icon = `icons/${activity}${dark ? '-dark' : ''}`;
  return chrome.action.setIcon({ tabId, path: { 16: `${icon}-16.png`, 32: `${icon}-32.png` } });
}

// A single observer survives worker suspension. A new worker reads its current value.
async function startAppearance() {
  const url = chrome.runtime.getURL('appearance.html');
  const contexts = await chrome.runtime.getContexts({ documentUrls: [url], contextTypes: [chrome.runtime.ContextType.OFFSCREEN_DOCUMENT] });
  if (!contexts.length) {
    await chrome.offscreen.createDocument({
      url, reasons: [chrome.offscreen.Reason.MATCH_MEDIA],
      justification: 'Choose black or white toolbar icons to match the current color scheme.'
    });
  }
  dark = (await chrome.runtime.sendMessage({ type: 'READ_TOOLBAR_THEME' })) === true;
  await paint(undefined, 'idle');
}
const ready = startAppearance().catch(() => undefined);

export async function toolbarIcon(tabId: number, activity: Activity) {
  await ready;
  await paint(tabId, activity);
}

// Only a real change of appearance needs to repaint existing tab-specific badges.
export async function refreshAppearance(value: boolean) {
  await ready;
  dark = value;
  await paint(undefined, 'idle');
  const tabs = await chrome.tabs.query({});
  await Promise.allSettled(tabs.map(async ({ id, incognito }) => {
    if (id === undefined || incognito) return;
    const state = await chrome.tabs.sendMessage(id, { type: 'FT_STATE' }, { frameId: 0 }).catch(() => undefined);
    await paint(id, activityOf(state ?? {}));
  }));
}
