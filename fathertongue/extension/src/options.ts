import { bindDocumentInterface, localizedError, readInterfaceLanguage, setInterfaceLanguage, t, UI_LANGUAGE_KEY, UI_LANGUAGES, validUiLanguage } from './i18n.ts';
import { element, message, showError, money, modelOptions } from './ui.ts';
import { TARGET_LANGUAGES, LAYA_PLAN_PREFIX, LAYA_MODEL, LAYA_NAME, MACOS_MODEL, MACOS_MODEL_NAME, PLAMO_MODELS, isPlamoModel } from '../../shared/protocol.ts';
import type { Preferences } from '../../shared/protocol.ts';
let prefs: Preferences & { paired: boolean };
let pairing = false;
const pairButton = element<HTMLButtonElement>('pair');
function macState(state: 'online' | 'offline' | 'unpaired') {
  element('paired').textContent = t(state === 'online' ? 'Macアプリに接続済み' :
    state === 'offline' ? 'Macアプリを起動してください。' : 'Macアプリを起動して「Macに接続」を押してください。');
  element('launch').hidden = state === 'online';
  pairButton.hidden = state === 'online' || (state === 'offline' && prefs.paired);
  element('reset').hidden = !prefs.paired;
  element('test').hidden = !prefs.paired;
}
pairButton.addEventListener('click', async () => {
  if (pairing) return;
  pairing = true;
  pairButton.disabled = element<HTMLButtonElement>('reset').disabled = true;
  const info = element('pair-info');
  info.hidden = false;
  try {
    const token = btoa(String.fromCharCode(...crypto.getRandomValues(new Uint8Array(32)))).replaceAll('+', '-').replaceAll('/', '_').slice(0,43);
    const bytes = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(token));
    const code = Array.from(new Uint8Array(bytes).slice(0,4), n => n.toString(16).padStart(2,'0')).join('').toUpperCase();
    info.textContent = t('Macで同じコードを確認して許可してください。') + '  ' + code;
    await message({ type: 'UI_PAIR', token });
    info.hidden = true;
    prefs.paired = true;
    macState('online');
    await connection();
  } catch (e) {
    info.textContent = localizedError(e instanceof Error ? e.message : 'CONNECTION_FAILED');
  } finally {
    pairing = false;
    pairButton.disabled = element<HTMLButtonElement>('reset').disabled = false;
  }
});
element('launch').addEventListener('click', () => {
  if (!prefs.paired) return;
  let attempts = 0;
  const retry = setInterval(() => {
    if (++attempts >= 8 || element('launch').hidden) clearInterval(retry);
    if (!element('launch').hidden) void connection();
  }, 1500);
});
let checking: Preferences | undefined;
function syncEngineFields() {
  const engine = element<HTMLSelectElement>('engine').value;
  const local = engine !== 'openai';
  element('language').closest('label')!.hidden = engine === 'plamo';
  element('model').closest('label')!.hidden = local;
  element('local-note').hidden = !local;
  element('plamo-terms').hidden = engine !== 'plamo' && engine !== 'laya';
  element('local-note').textContent = engine === 'laya' ? t('Mac内で文章に合わせて翻訳モデルを選びます。') : engine === 'macos' ? t('macOS 26.0以降で、Mac内の翻訳モデルで、選んだ言語に翻訳します。') : t('英語から日本語へ翻訳します。リンク・数式・コードは元の要素を保ちます。');
}
async function load() {
  const value = await message<Preferences & { extensionId: string; paired: boolean }>({ type: 'UI_SETTINGS' });
  prefs = value;
  element<HTMLSelectElement>('engine').value = value.engine;
  syncEngineFields();
  const language = element<HTMLSelectElement>('language');
  language.replaceChildren(...Object.entries(TARGET_LANGUAGES).map(([code, title]) => new Option(title, code)));
  language.value = value.targetLanguage;
  element<HTMLSelectElement>('view-mode').value = value.viewMode;
  element<HTMLTextAreaElement>('excluded').value = value.excludedHosts.join('\n');
  element<HTMLInputElement>('consent').checked = value.consent;
  if (!value.paired) macState('unpaired');
}
async function connection(announce = false) {
  if (checking === prefs) return;
  if (!prefs.paired) {
    macState('unpaired');
    element('account-status').textContent = t('Macアプリに接続してください。');
    element('manage-usage').hidden = true;
    modelOptions([], prefs.model);
    element('server-status').textContent = '';
    return;
  }
  const current = prefs;
  checking = current;
  try {
    const local = current.engine !== 'openai';
    const cloud = message({ type: 'UI_STATUS', scope: 'cloud' });
    const localCheck = local ? message({ type: 'UI_STATUS', scope: 'local' }).then(status => {
      if (current !== prefs) return;
      const selected = status.selectedModel;
      const ready = status.models.some((model: { slug: string; available: boolean }) => model.slug === selected && model.available);
      const name = selected === LAYA_MODEL ? t(LAYA_NAME) : selected === MACOS_MODEL ? t(MACOS_MODEL_NAME) : isPlamoModel(selected) ? PLAMO_MODELS[selected] : t('PLaMo ローカル');
      const error = localizedError(selected === LAYA_MODEL ? 'LAYA_NOT_READY' : selected === MACOS_MODEL ? 'MACOS_NOT_READY' : 'PLAMO_NOT_READY');
      element('server-status').textContent = ready ? `${name} · ${t('Mac内で翻訳')}` : error;
      if (announce) element('notice').textContent = ready ? t('接続できました。{model}を使えます。', { model: name }) : error;
    }, e => { if (current === prefs) element('server-status').textContent = localizedError(e.message); }) : Promise.resolve();
    const [status] = await Promise.all([cloud, localCheck]);
    if (current !== prefs) return;
    // Never silently widen a specialist-only choice to sending all text.
    if (prefs.model.startsWith(LAYA_PLAN_PREFIX) && !status.models.some((m: { slug: string }) => m.slug === prefs.model)) {
      status.models.push({slug: prefs.model, display_name: 'Laya → ChatGPT', available: false});
    }
    modelOptions(status.models, prefs.model);
    macState('online');
    const plan = status.authMode === 'chatgpt';
    element<HTMLSelectElement>('engine').querySelector('option[value="openai"]')!.textContent =
      plan ? 'ChatGPT' : t('OpenAI API（従量課金）');
    const account = status.chatgpt;
    element('services').hidden = !plan;
    element('manage-usage').hidden = !plan || !account?.signedIn;
    element('account-status').textContent = !plan ? t('API従量課金モード（サーバー側で明示設定されています）')
      : account?.paused ? localizedError('PLAN_LIMIT_REACHED')
      : account?.error ? localizedError(account.error)
      : account?.planEnabled ? t('MacでChatGPTに接続済み') : t('Macの「外部サービス」でChatGPTに接続できます。');
    if (!local) {
      element('server-status').textContent = plan ? t('ChatGPTプランの利用枠を共有します。API従量課金へは自動で切り替えません。') : t('月間予算 {budget} / 使用 {spent} / 予約 {reserved}（UTC月）', {
        budget: money(status.budgetUsd), spent: money(status.spentUsd), reserved: money(status.reservedUsd)
      }) + (status.blocked ? t(' · 使用量未確定のため停止中') : '');
      if (announce) element('notice').textContent = plan ? element('account-status').textContent : status.apiReady ? t('接続できました。OpenAI APIキーはサーバーに設定済みです（翻訳はまだ実行していません）。') : t('接続できました。サーバーのOpenAI APIキーは未設定です。');
    }
  } catch (e) {
    if (current !== prefs) return;
    macState(!current.paired || (e instanceof Error && ['AUTH_FAILED','ORIGIN_DENIED'].includes(e.message)) ? 'unpaired' : 'offline');
    element('account-status').textContent = t('Macアプリに接続してください。');
    element('manage-usage').hidden = true;
    modelOptions([], prefs.model);
    if (announce) showError(e);
  } finally { if (checking === current) checking = undefined; }
}
element('engine').addEventListener('change', syncEngineFields);
element('save').addEventListener('click', async () => {
  try {
    const settings = { engine: element<HTMLSelectElement>('engine').value, model: element<HTMLSelectElement>('model').value || prefs.model, targetLanguage: element<HTMLSelectElement>('language').value, viewMode: element<HTMLSelectElement>('view-mode').value, excludedHosts: element<HTMLTextAreaElement>('excluded').value.split('\n').map(h => h.trim().toLowerCase()).filter(Boolean), consent: element<HTMLInputElement>('consent').checked };
    await message({ type: 'UI_SAVE', settings });
    element('notice').textContent = t('設定を保存しました。'); await load(); await connection();
  } catch (e) { showError(e); }
});
element('test').addEventListener('click', () => { void connection(true); });
element('reset').addEventListener('click', async () => { try { await message({ type: 'UI_RESET' }); element('notice').textContent = t('接続設定を解除しました。'); await load(); await connection(); } catch (e) { showError(e); } });
// Returning from the native settings window should discover a new or switched account.
window.addEventListener('focus', () => { if (prefs?.paired && !pairing) void connection(); });
const languagePicker = element<HTMLSelectElement>('interface-language');
const updateDocumentLanguage = bindDocumentInterface();
function applyInterfaceLanguage(value: unknown) {
  setInterfaceLanguage(value);
  updateDocumentLanguage();
  languagePicker.replaceChildren(...Object.entries(UI_LANGUAGES).map(([code, name]) =>
    new Option(code === 'system' ? t(name) : name, code)));
  languagePicker.value = validUiLanguage(value);
}
languagePicker.addEventListener('change', async () => {
  languagePicker.disabled = true;
  try { await chrome.storage.local.set({ [UI_LANGUAGE_KEY]: languagePicker.value }); }
  catch (error) { showError(error); }
  finally { languagePicker.disabled = false; }
});
chrome.storage.onChanged.addListener((changes, area) => {
  if (area !== 'local' || !changes[UI_LANGUAGE_KEY]) return;
  applyInterfaceLanguage(changes[UI_LANGUAGE_KEY].newValue);
  element('notice').textContent = t('表示言語を保存しました。');
  syncEngineFields();
  if (prefs) void connection();
});
void readInterfaceLanguage().then(value => {
  applyInterfaceLanguage(value);
  languagePicker.disabled = false;
  return load();
}).then(() => connection()).catch(showError);
