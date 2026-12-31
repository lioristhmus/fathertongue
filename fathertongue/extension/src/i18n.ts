import { errorMessage } from '../../shared/protocol.ts';
import { uiStrings } from './ui-strings.ts';

export const UI_LANGUAGE_KEY = 'interfaceLanguage';
export const DEFAULT_UI_LANGUAGE = 'system';
export const UI_LANGUAGES = {
  system: 'ブラウザの言語に従う', ja: '日本語', en: 'English', fr: 'Français',
  es: 'Español', 'zh-Hans': '简体中文', ko: '한국어'
} as const;
export type UiLanguage = keyof typeof UI_LANGUAGES;
const localeIndex = { en: 0, fr: 1, es: 2, 'zh-Hans': 3, ko: 4 } as const;
let preference: UiLanguage = DEFAULT_UI_LANGUAGE;

export function validUiLanguage(value: unknown): UiLanguage {
  return typeof value === 'string' && Object.hasOwn(UI_LANGUAGES, value) ? value as UiLanguage : DEFAULT_UI_LANGUAGE;
}

export function setInterfaceLanguage(value: unknown) {
  preference = validUiLanguage(value);
}

export function resolveInterfaceLocale(value: unknown, browserLanguage?: string): Exclude<UiLanguage, 'system'> {
  const selected = validUiLanguage(value);
  if (selected !== 'system') return selected;
  const language = browserLanguage?.split(/[-_]/)[0]?.toLowerCase();
  if (language === 'zh') return 'zh-Hans';
  if (language === 'ja') return 'ja';
  return language && Object.hasOwn(localeIndex, language) ? language as keyof typeof localeIndex : 'en';
}

export function interfaceLocale() {
  return resolveInterfaceLocale(preference, chrome.i18n.getUILanguage());
}

export function t(source: string, values: Record<string, string | number> = {}) {
  const locale = interfaceLocale();
  const text = locale === 'ja' || !Object.hasOwn(uiStrings, source) ? source : uiStrings[source]![localeIndex[locale]];
  return text.replace(/\{([a-z]+)\}/gi, (token, key: string) => Object.hasOwn(values, key) ? String(values[key]) : token);
}

export function localizedError(code: string) {
  if (interfaceLocale() === 'ja') return errorMessage(code);
  const key = `error.${code}`;
  return Object.hasOwn(uiStrings, key) ? t(key) : t('処理を完了できませんでした（{code}）。', { code });
}

export async function readInterfaceLanguage() {
  return validUiLanguage((await chrome.storage.local.get(UI_LANGUAGE_KEY))[UI_LANGUAGE_KEY]);
}

// On extension-owned pages, bind the static text and keep inputs and their state intact.
export function bindDocumentInterface() {
  const bindings: (() => void)[] = [];
  const walker = document.createTreeWalker(document.documentElement, NodeFilter.SHOW_TEXT);
  for (let node = walker.nextNode() as Text | null; node; node = walker.nextNode() as Text | null) {
    const source = node.data.trim();
    if (source.startsWith('error.') || !Object.hasOwn(uiStrings, source)) continue;
    const initial = node.data;
    const textNode = node;
    bindings.push(() => { if (textNode.isConnected) textNode.data = initial.replace(source, () => t(source)); });
  }
  for (const element of document.querySelectorAll('[aria-label], [placeholder], [title]')) {
    for (const attribute of ['aria-label', 'placeholder', 'title']) {
      const source = element.getAttribute(attribute);
      if (source && Object.hasOwn(uiStrings, source)) bindings.push(() => element.setAttribute(attribute, t(source)));
    }
  }
  return () => {
    document.documentElement.lang = interfaceLocale();
    bindings.forEach(update => update());
  };
}

export function watchContentLanguage(update: () => void) {
  let updated = false;
  chrome.runtime.onMessage.addListener((message, sender) => {
    if (sender.id !== chrome.runtime.id || message?.type !== 'FT_INTERFACE_LANGUAGE') return;
    updated = true;
    setInterfaceLanguage(message.value);
    update();
  });
  void chrome.runtime.sendMessage({ type: 'UI_INTERFACE_LANGUAGE' }).then(reply => {
    if (!updated && reply?.ok) {
      setInterfaceLanguage(reply.data);
      update();
    }
  }).catch(() => undefined);
}
