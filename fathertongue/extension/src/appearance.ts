// MV3 service workers have no matchMedia. This document observes only the system appearance.
const mode = matchMedia('(prefers-color-scheme: dark)');
chrome.runtime.onMessage.addListener((message, sender, respond) => {
  if (sender.id === chrome.runtime.id && message?.type === 'READ_TOOLBAR_THEME') respond(mode.matches);
});
mode.addEventListener('change', () => {
  void chrome.runtime.sendMessage({ type: 'TOOLBAR_THEME', dark: mode.matches }).catch(() => undefined);
});
