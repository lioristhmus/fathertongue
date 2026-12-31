import { bindDocumentInterface, interfaceLocale, localizedError, readInterfaceLanguage, setInterfaceLanguage, t, UI_LANGUAGE_KEY } from './i18n.ts';
import { element, message, showError, money } from './ui.ts';
import { AUTO_ORIGINS, AppError, LAYA_PLAN_PREFIX, LAYA_MODEL, LAYA_NAME, MACOS_MODEL, MACOS_MODEL_NAME, PLAMO_MODELS, TARGET_LANGUAGES, isLocalModel, isPlamoModel, siteOrigins } from '../../shared/protocol.ts';
import { activityLabel, activityOf } from './translation-state.ts';
import { errors } from './dub-errors.ts';
import type { CaptionState } from './live-controller.ts';
import type { Preferences } from '../../shared/protocol.ts';

type Model = { slug: string; display_name: string; available?: boolean };
type CloudStatus = {
  models: Model[]; authMode: 'chatgpt' | 'api'; apiReady: boolean; blocked?: boolean;
  chatgpt?: { signedIn: boolean; planEnabled: boolean; error?: string; paused?: boolean };
  spentUsd?: string; budgetUsd?: string; reservedUsd?: string;
};
const localModels: Model[] = [
  { slug: LAYA_MODEL, display_name: LAYA_NAME },
  { slug: MACOS_MODEL, display_name: MACOS_MODEL_NAME },
  ...Object.entries(PLAMO_MODELS).map(([slug, display_name]) => ({ slug, display_name }))
];
const actions = ['translate', 'additional', 'selection'] as const;
let prefs: Preferences & { paired: boolean };
let selectedModel = '';
let localStatus: Model[] | undefined;
let cloudStatus: CloudStatus | undefined;
let checking = false;
let modelSaving = false;
let starting = false;
let autoSaving = false;
let host = '';
let savedSiteModel: string | null = null;
let retryAt: number | undefined;
const select = element<HTMLSelectElement>('model');
const language = element<HTMLSelectElement>('language');
const saveDefault = element<HTMLButtonElement>('save-default');
const saveSite = element<HTMLButtonElement>('save-site-model');
const clearSite = element<HTMLButtonElement>('clear-site-model');
const defaultModel = () => prefs.engine === 'laya' ? LAYA_MODEL : prefs.engine === 'macos' ? MACOS_MODEL : prefs.engine === 'plamo' ? prefs.plamoModel : prefs.model;
const targetLanguage = () => isPlamoModel(selectedModel) ? 'ja' : language.value;
const ready = (model: string) => isLocalModel(model) ? !!localStatus?.some(item => item.slug === model && item.available)
  : !!cloudStatus?.apiReady && !cloudStatus.blocked && cloudStatus.models.some(item => item.slug === model);
const matchesDefault = () => selectedModel === defaultModel() && (isPlamoModel(selectedModel) || targetLanguage() === prefs.targetLanguage);

function renderModels() {
  const local = localModels.map(model => ({ ...model, display_name: t(model.display_name), available: ready(model.slug) }));
  const cloud = cloudStatus?.models.filter(model => !isLocalModel(model.slug)).map(model => ({ ...model, available: ready(model.slug) })) ?? [];
  if (selectedModel.startsWith(LAYA_PLAN_PREFIX) && !cloud.some(m => m.slug === selectedModel)) cloud.push({ slug: selectedModel, display_name: 'Laya → ChatGPT', available: false });
  if (cloud.length && selectedModel !== savedSiteModel && !isLocalModel(selectedModel) && !cloud.some(item => item.slug === selectedModel)) selectedModel = cloud[0]!.slug;
  if (savedSiteModel && !isLocalModel(savedSiteModel) && !cloud.some(item => item.slug === savedSiteModel)) {
    cloud.push({ slug: savedSiteModel, display_name: savedSiteModel, available: false });
  }
  const remoteName = cloudStatus?.authMode === 'api' ? t('OpenAI API（従量課金）') : 'ChatGPT';
  const groups = [
    { name: t('Mac内で翻訳'), models: local },
    { name: remoteName, models: cloud.length ? cloud : [{ slug: isLocalModel(selectedModel) ? '' : selectedModel, display_name: t('Macの「外部サービス」で接続'), available: false }] }
  ];
  const signature = JSON.stringify(groups);
  if (select.dataset.models !== signature) {
    select.replaceChildren(...groups.map(({ name, models }) => {
      const group = document.createElement('optgroup');
      group.label = name;
      for (const model of models) {
        const option = new Option(model.display_name + (model.available ? '' : t('（利用不可）')), model.slug);
        option.disabled = !model.available;
        group.append(option);
      }
      return group;
    }));
    select.dataset.models = signature;
  }
  select.value = selectedModel;
  select.disabled = modelSaving || ![...local, ...cloud].some(model => model.available);
  const displayName = (slug: string) => [...local, ...cloud].find(model => model.slug === slug)?.display_name ?? slug;
  element('default-model').textContent = t('既定は {model}', { model: displayName(defaultModel()) });
  element('site-model-controls').hidden = !host;
  element('site-model').textContent = savedSiteModel ? t('サイトの既定 · {model}', { model: displayName(savedSiteModel) }) : `${host} · ${t('全体の既定')}`;
  saveSite.disabled = modelSaving || selectedModel === savedSiteModel || !ready(selectedModel);
  clearSite.disabled = modelSaving;
  clearSite.hidden = !savedSiteModel;
  const localSelected = isLocalModel(selectedModel);
  language.closest('label')!.hidden = isPlamoModel(selectedModel);
  language.disabled = modelSaving;
  saveDefault.disabled = modelSaving || !ready(selectedModel) || matchesDefault();
  const plan = cloudStatus?.authMode === 'chatgpt';
  element('manage-usage').hidden = localSelected || !plan;
  element('services').hidden = localSelected || !plan || !!cloudStatus?.chatgpt?.planEnabled;
  const selectedName = [...local, ...cloud].find(model => model.slug === selectedModel)?.display_name ?? remoteName;
  const connection = element('connection');
  if (localSelected) {
    connection.textContent = ready(selectedModel) ? `${selectedName} · ${t('Mac内で翻訳')}` : localizedError(selectedModel === LAYA_MODEL ? 'LAYA_NOT_READY' : selectedModel === MACOS_MODEL ? 'MACOS_NOT_READY' : 'PLAMO_NOT_READY');
    element('usage').textContent = '';
  } else {
    connection.textContent = !cloudStatus ? t('○ OpenAIの接続を確認してください。')
      : plan ? cloudStatus.chatgpt?.planEnabled ? `● ${t('Using ChatGPT plan')}` : cloudStatus.chatgpt?.signedIn ? t('○ ChatGPTプラン利用の許可待ち') : t('○ ChatGPTログイン待ち')
      : cloudStatus.apiReady ? t('● API従量課金') : t('○ APIキー未設定');
    const status = cloudStatus?.blocked ? 'USAGE_UNKNOWN' : cloudStatus?.chatgpt?.paused ? 'PLAN_LIMIT_REACHED'
      : cloudStatus?.chatgpt?.error || (!prefs.consent ? 'CONSENT_REQUIRED' : '');
    if (status) connection.textContent += ` · ${localizedError(status)}`;
    element('usage').textContent = selectedModel.startsWith(LAYA_PLAN_PREFIX) ? t('専門文と判定した部分だけをChatGPTに送信します。') : plan || !cloudStatus ? t('翻訳を開始すると本文をOpenAIへ送信します。')
      : t('本文をOpenAIへ送信します。当月 {spent} / {budget} · 予約 {reserved}', {
          spent: money(cloudStatus.spentUsd), budget: money(cloudStatus.budgetUsd), reserved: money(cloudStatus.reservedUsd)
        });
  }
}

const liveButton = element<HTMLButtonElement>('captions-toggle');
const liveSave = element<HTMLInputElement>('captions-save');
let captionBusy = false, active = false, captionError = '';
function renderCaptions(state?: CaptionState) {
  element('captions').hidden = !state;
  if (!state || (!state.active && active)) liveSave.checked = false;
  if (!state) captionError = '';
  active = !!state?.active;
  if (!state) return;
  if (active) liveSave.checked = !!state.saveNotes;
  liveSave.disabled = active || captionBusy;
  liveButton.disabled = captionBusy || (!active && !prefs.paired);
  liveButton.textContent = t(active ? '吹き替えを停止' : '吹き替えを開始');
  const status = element('captions-status');
  const error = captionError || state.error;
  const label = state.unavailable ? '保存は停止中です。' :
    !active ? '動画の字幕をオンにしてください。表示中の字幕だけをMacで翻訳します。' :
    state.phase === 'ad' ? '広告が終わると吹き替えを再開します。' :
    state.phase === 'speaking' ? '吹き替え中' : state.phase === 'preparing' ? '音声を準備中…' :
    state.phase === 'paused' ? '一時停止中' : '字幕を待っています。動画を再生し、字幕をオンにしてください。';
  const text = error ? (errors[error] ? t(errors[error]!) : localizedError(error)) : t(label);
  status.dataset.error = String(!!error || !!state.unavailable);
  if (status.textContent !== text) status.textContent = text;
}
liveButton.addEventListener('click', async () => {
  if (captionBusy) return;
  captionBusy = liveSave.disabled = liveButton.disabled = true;
  captionError = '';
  try {
    const reply = await message<CaptionState>({ type: 'UI_CAPTIONS', action: active ? 'stop' : 'start',
      saveNotes: !active && liveSave.checked });
    renderCaptions(reply);
  } catch (e) {
    liveSave.checked = false;
    captionError = e instanceof AppError ? e.code : 'CONNECTION_FAILED';
  } finally {
    captionBusy = false;
    await refresh();
  }
});

async function refresh() {
  if (!prefs) return;
  try {
    const state = await message({ type: 'UI_ACTION', action: 'state' });
    const same = state.model === selectedModel && state.targetLanguage === targetLanguage();
    const activity = activityOf(state);
    const blocked = state.allowed === false;
    if (!captionBusy) renderCaptions(blocked ? undefined : state.captions);
    const busy = !!(state.running || state.watching || state.stopping);
    const hasTranslation = (state.done ?? 0) > 0 && !state.selectionText;
    const main = element<HTMLButtonElement>('translate');
    const stop = element<HTMLButtonElement>('stop');
    const toggle = element<HTMLButtonElement>('toggle');
    const label = element('page-status');
    const progress = element('progress');
    const title = starting ? t('翻訳を準備中…') : blocked ? t('翻訳できないページ') : state.stopping ? t('停止中…') : t(activityLabel[activity]);
    const segments = interfaceLocale() === 'ja' ? `${state.done ?? 0} 区間の訳文`
      : t('翻訳区間数', { count: state.done ?? 0 });
    const detail = blocked ? t('ページや除外設定を確認してください。')
      : state.model && !same ? t('選んだモデル・言語で翻訳し直せます。')
      : host === 'x.com' && state.watching && !state.running && !state.done && !state.error
        ? t('今の画面に翻訳対象の投稿はありません。スクロールすると続きを翻訳します。')
      : state.watching ? `${state.running ? t('翻訳中') : t('スクロール待機')} · ${segments}`
      : hasTranslation ? segments
      : t('画面に入った文章から翻訳します。');
    if (label.textContent !== title) label.textContent = title;
    if (progress.textContent !== detail) progress.textContent = detail;
    label.closest<HTMLElement>('.page-card')!.dataset.activity = activity;
    main.hidden = busy && (same || state.stopping);
    main.textContent = hasTranslation && !same ? t('選んだ設定で翻訳') : t('このページを翻訳');
    stop.hidden = !busy;
    toggle.hidden = !hasTranslation || blocked;
    toggle.textContent = state.hidden ? t('訳文を表示') : state.viewMode === 'bilingual' ? t('訳文を非表示') : t('原文を表示');
    element<HTMLButtonElement>('remove').disabled = !hasTranslation || blocked;
    if (same && state.retryAt) retryAt = state.retryAt;
    const waiting = !!retryAt && retryAt > Date.now();
    element('retry').textContent = waiting ? t('{time}以降に手動で再試行できます。', { time: new Date(retryAt!).toLocaleTimeString(interfaceLocale()) }) : '';
    for (const id of actions) element<HTMLButtonElement>(id).disabled = state.allowed === false || waiting || !!(state.running && same) || !!state.stopping || starting || modelSaving || !ready(selectedModel) || (!isLocalModel(selectedModel) && !prefs.consent);
    element<HTMLButtonElement>('stop').disabled = (!state.running && !state.watching) || !!state.stopping;
    if (same && state.error) element('notice').textContent = localizedError(state.error);
    element('selection-result').hidden = !state.selectionText;
    element('selection-result').textContent = state.selectionText ?? '';
  } catch { /* A page can close while the popup is open. */ }
}

element('pair').addEventListener('click', () => chrome.runtime.openOptionsPage());
async function connection() {
  if (!prefs || checking) return;
  checking = true;
  const update = () => { renderModels(); void refresh(); };
  try {
    await Promise.all([
      message<{ models: Model[] }>({ type: 'UI_STATUS', scope: 'local' }).then(status => { localStatus = status.models;
        element('mac-link').hidden = true;
      }, e => {
        localStatus = undefined;
        const offline = e.message === 'CONNECTION_FAILED';
        element('mac-link').hidden = false;
        element('launch').hidden = !offline;
        element('pair').hidden = offline;
      }).then(update),
      message<CloudStatus>({ type: 'UI_STATUS', scope: 'cloud' }).then(status => { cloudStatus = status; }, () => { cloudStatus = undefined; }).then(update)
    ]);
  } finally { checking = false; }
}

async function refreshAuto() {
  const state = await message<{ host: string; siteModel: string | null; model: string; enabled: boolean; mode: string; targetLanguage: string }>({ type: 'UI_AUTO_STATE' });
  host = state.host;
  savedSiteModel = state.siteModel;
  const model = localModels.find(model => model.slug === state.model);
  element('auto-model').textContent = `${t('自動翻訳')} · ${t(model?.display_name ?? MACOS_MODEL_NAME)}`;
  element('auto-host').textContent = host;
  element('auto-host').title = host;
  const global = element<HTMLSelectElement>('auto-global');
  const site = element<HTMLSelectElement>('auto-site');
  global.value = state.enabled ? 'on' : 'off';
  site.value = state.mode;
  global.disabled = false;
  site.disabled = !host;
  const autoLanguage = element<HTMLSelectElement>('auto-language');
  autoLanguage.value = state.targetLanguage;
  autoLanguage.disabled = false;
  autoLanguage.title = isPlamoModel(state.model) ? t('PLaMoで翻訳するサイトは日本語です。') : '';
}

const updateDocumentLanguage = bindDocumentInterface();
function applyInterfaceLanguage(value: unknown) {
  setInterfaceLanguage(value);
  updateDocumentLanguage();
}

async function init() {
  applyInterfaceLanguage(await readInterfaceLanguage());
  prefs = await message({ type: 'UI_SETTINGS' });
  for (const control of [language, element<HTMLSelectElement>('auto-language')]) {
    control.replaceChildren(...Object.entries(TARGET_LANGUAGES).map(([code, title]) => new Option(title, code)));
  }
  await refreshAuto().catch(showError);
  selectedModel = savedSiteModel ?? defaultModel();
  language.value = prefs.targetLanguage;
  element<HTMLSelectElement>('view-mode').value = prefs.viewMode;
  renderModels();
  await Promise.all([refresh(), connection()]);
}

for (const action of [...actions, 'stop', 'toggle', 'remove']) {
  element(action).addEventListener('click', async () => {
    const translate = actions.some(id => id === action);
    if (translate && starting) return;
    const choice = translate ? { translation: { model: selectedModel, targetLanguage: targetLanguage() } } : {};
    element('notice').textContent = '';
    if (translate) {
      starting = true;
      element('page-status').textContent = t('翻訳を準備中…');
      for (const id of actions) element<HTMLButtonElement>(id).disabled = true;
    }
    try { await message({ type: 'UI_ACTION', action, ...choice }); }
    catch (e) { if (e instanceof AppError) retryAt = e.retryAt; showError(e); }
    finally { if (translate) starting = false; await refresh(); }
  });
}
element('view-mode').addEventListener('change', async () => {
  try { await message({ type: 'UI_VIEW', viewMode: element<HTMLSelectElement>('view-mode').value }); await refresh(); } catch (e) { showError(e); }
});
for (const control of [select, language]) control.addEventListener('change', () => {
  selectedModel = select.value;
  retryAt = undefined;
  element('notice').textContent = '';
  renderModels();
  void refresh();
});
saveDefault.addEventListener('click', async () => {
  if (modelSaving || matchesDefault()) return;
  modelSaving = true;
  const model = selectedModel;
  const target = targetLanguage();
  renderModels();
  try {
    await message({ type: 'UI_DEFAULTS', model, targetLanguage: target });
    prefs = await message({ type: 'UI_SETTINGS' });
    element('notice').textContent = t('既定の翻訳モデルを保存しました。');
    await refreshAuto();
  } catch (e) { showError(e); }
  finally { modelSaving = false; renderModels(); await refresh(); }
});
async function changeSiteModel(model: string | null) {
  if (modelSaving || !host) return;
  modelSaving = true;
  renderModels();
  try {
    await message({ type: 'UI_SITE_MODEL', host, model });
    await refreshAuto();
    selectedModel = savedSiteModel ?? defaultModel();
    retryAt = undefined;
    element('notice').textContent = model === null ? t('全体の既定モデルに戻しました。') : t('このサイトの翻訳モデルを保存しました。');
  } catch (e) { showError(e); }
  finally { modelSaving = false; renderModels(); await refresh(); }
}
saveSite.addEventListener('click', () => { void changeSiteModel(selectedModel); });
clearSite.addEventListener('click', () => { void changeSiteModel(null); });
for (const id of ['auto-global', 'auto-site']) element(id).addEventListener('change', async () => {
  if (autoSaving) return;
  autoSaving = true;
  const mode = element<HTMLSelectElement>(id).value;
  const global = id === 'auto-global';
  element<HTMLSelectElement>('auto-global').disabled = true;
  element<HTMLSelectElement>('auto-site').disabled = true;
  try {
    if (mode === 'on' && !await chrome.permissions.request({ origins: global ? AUTO_ORIGINS : siteOrigins(host) })) throw new AppError('AUTO_PERMISSION_REQUIRED');
    await message(global ? { type: 'UI_AUTO_GLOBAL', enabled: mode === 'on' } : { type: 'UI_AUTO_SITE', host, mode });
    element('notice').textContent = t('自動翻訳の設定を保存しました。');
  } catch (e) { showError(e); }
  finally {
    autoSaving = false;
    await refreshAuto().catch(showError);
    await refresh();
  }
});
element('auto-language').addEventListener('change', async () => {
  if (autoSaving) return;
  autoSaving = true;
  const control = element<HTMLSelectElement>('auto-language');
  control.disabled = true;
  try {
    await message({ type: 'UI_AUTO_LANGUAGE', language: control.value });
    element('notice').textContent = t('自動翻訳の翻訳先を保存しました。');
  } catch (e) { showError(e); }
  finally { autoSaving = false; await refreshAuto().catch(showError); await refresh(); }
});
element('player').addEventListener('click', () => {
  void chrome.tabs.create({ url: chrome.runtime.getURL('player.html') });
});
element('settings').addEventListener('click', () => chrome.runtime.openOptionsPage());
chrome.storage.onChanged.addListener((changes, area) => {
  if (area !== 'local' || !changes[UI_LANGUAGE_KEY]) return;
  applyInterfaceLanguage(changes[UI_LANGUAGE_KEY].newValue);
  if (!prefs) return;
  element('notice').textContent = '';
  renderModels();
  void refreshAuto().catch(showError);
  void refresh();
});
void init().catch(showError);
setInterval(() => { void refresh(); }, 1000);
setInterval(() => { void connection(); }, 5000);
