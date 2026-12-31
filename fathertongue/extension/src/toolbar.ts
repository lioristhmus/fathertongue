// Brave can spend several seconds creating a popup renderer. A per-tab click
// handler lets the toolbar acknowledge the click before that renderer exists.
// Keep the manifest popup for other pages and Chromium before openPopup (127).
const opening = new Set<number>();
const nativePopup = 'popup.html';

export async function prepareToolbar(tab: chrome.tabs.Tab) {
  const major = Number(/Chrom(?:e|ium)\/(\d+)/.exec(navigator.userAgent)?.[1]);
  if (!tab.id || tab.incognito || !tab.url?.startsWith('https://x.com/') ||
      !(major >= 127) || !chrome.action.openPopup || opening.has(tab.id)) return;
  await chrome.action.setPopup({ tabId: tab.id, popup: '' });
}

export async function openToolbar(tab: chrome.tabs.Tab) {
  const { id: tabId, windowId } = tab;
  if (!tabId || opening.has(tabId)) return;
  opening.add(tabId);
  const details = { tabId };
  let shown = false;
  try {
    // Restore native click handling first so a failed open is always recoverable.
    await chrome.action.setPopup({ tabId, popup: nativePopup });
    if (!(await chrome.action.getBadgeText(details))) {
      await chrome.action.setBadgeText({ tabId, text: '…' });
    }
    const current = await chrome.tabs.get(tabId);
    if (!current.active || current.windowId !== windowId || current.url !== tab.url) return;
    await chrome.action.openPopup({ windowId });
    shown = true;
  } finally {
    opening.delete(tabId);
    if (await chrome.action.getBadgeText(details) === '…') {
      await chrome.action.setBadgeText({ tabId, text: '' });
    }
    if (shown) await prepareToolbar(await chrome.tabs.get(tabId));
  }
}
