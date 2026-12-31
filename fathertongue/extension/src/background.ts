import { z } from 'zod';
import { toolbarIcon, refreshAppearance } from './toolbar-icon.ts';
import { openToolbar, prepareToolbar } from './toolbar.ts';
import { API_URL, AUTO_ORIGINS, AppError, DEFAULT_EXCLUDED, Id, JobInput, LIMITS, LAYA_MODEL, MACOS_MODEL, PreferencesUpdate, SiteAuto, ViewMode, restrictedService, allowedPage, chars, defaults, initialPreferences, isLocalModel, isPlamoModel, siteOrigins } from '../../shared/protocol.ts';
import type { Preferences, JobResult } from '../../shared/protocol.ts';
import { LiveController } from './live-controller.ts';
import { DubMessage } from '../../shared/local-player.ts';
import { Activity, activityLabel, activityOf } from './translation-state.ts';
import { readInterfaceLanguage, setInterfaceLanguage, t, UI_LANGUAGE_KEY, validUiLanguage, DEFAULT_UI_LANGUAGE } from './i18n.ts';

type Session = { generation?: string; sessionId: string; tabId: number; documentId: string; url: string; totalChars: number; activeJob?: string; model: Preferences['model']; targetLanguage: Preferences['targetLanguage']; automatic?: boolean; autoPaused?: boolean };
const Translation = z.strictObject({ model: JobInput.shape.model, targetLanguage: JobInput.shape.targetLanguage });
type Translation = z.infer<typeof Translation>;
const startup = Promise.all([
  chrome.storage.local.setAccessLevel({ accessLevel: 'TRUSTED_CONTEXTS' }),
  chrome.storage.session.setAccessLevel({ accessLevel: 'TRUSTED_CONTEXTS' })
]);
const UI = z.discriminatedUnion('type', [
  z.strictObject({ type: z.literal('UI_CAPTIONS'), action: z.enum(['start', 'stop']), saveNotes: z.boolean(), windowId: z.number().int().nonnegative().optional() }),
  z.strictObject({ type: z.literal('UI_SETTINGS') }), z.strictObject({ type: z.literal('UI_STATUS'), scope: z.enum(['local', 'cloud']).optional() }),
  z.strictObject({ type: z.literal('UI_PAIR'), token: z.string().regex(/^[\w-]{43}$/) }),
  z.strictObject({ type: z.literal('UI_SAVE'), settings: PreferencesUpdate }),
  z.strictObject({ type: z.literal('UI_DEFAULTS'), model: JobInput.shape.model, targetLanguage: JobInput.shape.targetLanguage, windowId: z.number().int().nonnegative().optional() }),
  z.strictObject({ type: z.literal('UI_SITE_MODEL'), host: z.string().max(253), model: JobInput.shape.model.nullable(), windowId: z.number().int().nonnegative().optional() }),
  z.strictObject({ type: z.literal('UI_AUTO_STATE'), windowId: z.number().int().nonnegative().optional() }),
  z.strictObject({ type: z.literal('UI_AUTO_LANGUAGE'), language: JobInput.shape.targetLanguage, windowId: z.number().int().nonnegative().optional() }),
  z.strictObject({ type: z.literal('UI_AUTO_GLOBAL'), enabled: z.boolean(), windowId: z.number().int().nonnegative().optional() }),
  z.strictObject({ type: z.literal('UI_AUTO_SITE'), host: z.string().max(253), mode: SiteAuto, windowId: z.number().int().nonnegative().optional() }),
  z.strictObject({ type: z.literal('UI_RESET') }),
  z.strictObject({ type: z.literal('UI_VIEW'), viewMode: ViewMode, windowId: z.number().int().nonnegative().optional() }),
  z.strictObject({ type: z.literal('UI_ACTION'), action: z.enum(['translate', 'additional', 'selection', 'state', 'stop', 'toggle', 'remove']), translation: Translation.optional(), windowId: z.number().int().nonnegative().optional() })
]);
const PageMessage = z.discriminatedUnion('type', [
  z.strictObject({ type: z.literal('PAGE_STATE'), sessionId: z.string().uuid(), activity: Activity }),
  z.strictObject({ type: z.literal('PAGE_TRANSLATED'), sessionId: z.string().uuid() }),
  z.strictObject({ type: z.literal('PAGE_JOB'), sessionId: z.string().uuid(), input: JobInput }),
  z.strictObject({ type: z.literal('PAGE_RESULT'), sessionId: z.string().uuid(), requestId: Id }),
  z.strictObject({ type: z.literal('PAGE_CANCEL'), sessionId: z.string().uuid(), requestId: Id })
]);
async function preferences(): Promise<Preferences> {
  const stored = (await chrome.storage.local.get('preferences')).preferences;
  if (!stored) return initialPreferences(chrome.i18n.getUILanguage());
  return { ...defaults, ...stored, excludedHosts: stored.excludedHosts ?? DEFAULT_EXCLUDED, plamoModel: isPlamoModel(stored.plamoModel) ? stored.plamoModel : defaults.plamoModel };
}
async function api(path: string, data: unknown, token: string) {
  if (!token) throw new AppError('NOT_PAIRED');
  let response: Response;
  try { response = await fetch(`${API_URL}${path}`, { method: 'POST', credentials: 'omit', redirect: 'error', headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${token}` }, body: JSON.stringify(data), signal: AbortSignal.timeout(path === '/v1/status' ? 45_000 : 10_000), cache: 'no-store' }); }
  catch { throw new AppError('CONNECTION_FAILED'); }
  let result;
  try { result = await response.json(); } catch { throw new AppError('CONNECTION_FAILED'); }
  if (!response.ok) throw new AppError(typeof result.error === 'string' ? result.error : 'CONNECTION_FAILED', response.status, false, Number.isSafeInteger(result.retryAt) ? result.retryAt : undefined);
  return result;
}
const captions = new LiveController((message, token) => api('/v1/local/live-dub', message, token));
const actionTitle = (activity: Activity) => `fathertongue · ${t(activityLabel[activity])}`;
let uiLanguage = validUiLanguage(DEFAULT_UI_LANGUAGE);
function applyInterfaceLanguage(value: unknown) {
  uiLanguage = validUiLanguage(value);
  setInterfaceLanguage(uiLanguage);
  return chrome.action.setTitle({ title: actionTitle('idle') });
}
const interfaceReady = readInterfaceLanguage().then(applyInterfaceLanguage).catch(() => undefined);

async function setAction(tabId: number, activity: Activity) {
  await interfaceReady;
  await Promise.all([
    toolbarIcon(tabId, activity),
    chrome.action.setTitle({ tabId, title: actionTitle(activity) })
  ]);
}
const key = (id: number) => `tab:${id}`;
const jobPath = (model: string) => isLocalModel(model) ? '/v1/local/jobs' : '/v1/jobs';
const siteModel = (prefs: Preferences, host: string) => Object.hasOwn(prefs.siteModels, host) ? prefs.siteModels[host]! : null;
function automaticTranslation(prefs: Preferences, host = ''): Translation {
  const saved = siteModel(prefs, host);
  const model = isLocalModel(saved) ? saved : prefs.engine === 'laya' ? LAYA_MODEL : prefs.engine === 'plamo' ? prefs.plamoModel : MACOS_MODEL;
  return { model, targetLanguage: isPlamoModel(model) ? 'ja' : prefs.autoTargetLanguage };
}
function translation(prefs: Preferences, host = ''): Translation {
  const model = siteModel(prefs, host) ?? (prefs.engine === 'openai' ? prefs.model : automaticTranslation(prefs).model);
  return { model, targetLanguage: isPlamoModel(model) ? 'ja' : prefs.targetLanguage };
}
const sameTranslation = (a: Translation, b: Translation) => a.model === b.model && a.targetLanguage === b.targetLanguage;
async function currentTab(windowId?: number) {
  const [tab] = await chrome.tabs.query({ active: true, ...(windowId === undefined ? { currentWindow: true } : { windowId }) });
  if (!tab?.id) throw new AppError('PAGE_EXCLUDED');
  return tab;
}
async function uiAction(action: string, prefs: Preferences, windowId?: number, choice?: Translation) {
  const tab = await currentTab(windowId);
  if (restrictedService(tab.url ?? '')) {
    if (action === 'state') return { running: false, allowed: false, restricted: true };
    throw new AppError('PAGE_EXCLUDED');
  }
  if (action === 'state') {
    const live = captions.state(tab);
    try { return { ...await chrome.tabs.sendMessage(tab.id!, { type: 'FT_STATE' }, { frameId: 0 }), captions: live, allowed: !tab.incognito && allowedPage(tab.url ?? '', prefs.excludedHosts) }; }
    catch { return { running: false, done: 0, extracted: 0, skipped: 0, hidden: false, captions: live, allowed: !tab.incognito && allowedPage(tab.url ?? '', prefs.excludedHosts) }; }
  }
  if (['stop', 'toggle', 'remove'].includes(action)) {
    if (action !== 'toggle') {
      const name = key(tab.id!);
      const session = (await chrome.storage.session.get(name))[name] as Session | undefined;
      if (session && session.url === tab.url) await chrome.storage.session.set({ [name]: { ...session, autoPaused: true } });
    }
    return chrome.tabs.sendMessage(tab.id!, { type: 'FT_CONTROL', action }, { frameId: 0 }).catch(() => ({}));
  }
  choice ??= translation(prefs, siteHost(tab.url, prefs));
  return startTranslation(tab, prefs, action, isPlamoModel(choice.model) ? { ...choice, targetLanguage: 'ja' } : choice);
}
const starting = new Map<number, Promise<unknown>>();
function startTranslation(tab: chrome.tabs.Tab, prefs: Preferences, action: string, choice: Translation, resumeAuto = false): Promise<unknown> {
  const id = tab.id!;
  const current = starting.get(id);
  if (current) return current.catch(() => undefined).then(async () => {
    // A completed navigation may have raced the previous page's startup.
    const now = await chrome.tabs.get(id);
    if (now.windowId !== tab.windowId || now.url !== tab.url || !now.active) return;
    if (action === 'auto') return maybeAuto(now, resumeAuto);
    return startTranslation(now, prefs, action, choice, resumeAuto);
  });
  const pending = startOnPage(tab, prefs, action, resumeAuto, choice).finally(() => starting.delete(id));
  starting.set(id, pending);
  return pending;
}
async function startOnPage(tab: chrome.tabs.Tab, prefs: Preferences, action: string, resumeAuto: boolean, choice: Translation) {
  if (!isLocalModel(choice.model) && !prefs.consent) throw new AppError('CONSENT_REQUIRED');
  if (!prefs.token) throw new AppError('NOT_PAIRED');
  if (tab.incognito || !allowedPage(tab.url ?? '', prefs.excludedHosts)) throw new AppError('PAGE_EXCLUDED');
  const name = key(tab.id!);
  let previous = (await chrome.storage.session.get(name))[name] as Session | undefined;
  const automatic = action === 'auto';
  // Freeze the Mac session for this page, including later scroll batches.
  let generation: string | undefined;
  if (!isLocalModel(choice.model)) {
    const status = await api('/v1/status', {}, prefs.token);
    if (status.authMode === 'chatgpt') {
      if (!status.apiReady) throw new AppError(status.chatgpt?.error ?? 'CHATGPT_SIGNIN_REQUIRED');
      generation = status.chatgpt?.generation;
    }
  }
  if (automatic && !resumeAuto && previous?.url === tab.url && previous?.autoPaused) return;
  const existingState = await chrome.tabs.sendMessage(tab.id!, { type: 'FT_STATE' }, { frameId: 0 }).catch(() => undefined);
  if (existingState?.stopping && !automatic) return existingState;
  if (existingState?.stopping || existingState?.running || existingState?.watching) {
    const same = previous && generation === previous.generation && sameTranslation(previous, choice);
    const keep = existingState.url === tab.url && previous?.url === tab.url &&
      (automatic ? !resumeAuto || previous?.automatic && same : existingState.running && same);
    if (!existingState.stopping && keep) return existingState;
    if (automatic || !same) {
      await chrome.tabs.sendMessage(tab.id!, { type: 'FT_CONTROL', action: 'stop' }, { frameId: 0 }).catch(() => undefined);
      previous = (await chrome.storage.session.get(name))[name] as Session | undefined;
    }
  }
  const currentTab = await chrome.tabs.get(tab.id!);
  if (currentTab.url !== tab.url || currentTab.windowId !== tab.windowId || !currentTab.active) throw new AppError('SESSION_INVALID');
  const injection = await chrome.scripting.executeScript({ target: { tabId: tab.id!, frameIds: [0] }, files: ['content.js'] });
  const documentId = injection[0]?.documentId;
  if (!documentId) throw new AppError('SESSION_INVALID');
  if (previous && (previous.documentId !== documentId || previous.url !== tab.url) && previous.activeJob) await api(`${jobPath(previous.model)}/cancel`, { requestId: previous.activeJob }, prefs.token).catch(() => undefined);
  const session: Session = previous?.documentId === documentId && previous.url === tab.url ? { ...previous } : { tabId: tab.id!, documentId, url: tab.url!, sessionId: crypto.randomUUID(), totalChars: 0, ...choice };
  if (session.activeJob) {
    try {
      const old = await api(`${jobPath(session.model)}/result`, { requestId: session.activeJob }, prefs.token) as JobResult;
      if (old.status === 'unknown' && old.error !== 'PLAN_RESPONSE_UNKNOWN') throw new AppError(old.error ?? 'USAGE_UNKNOWN');
      if (!['completed', 'failed', 'cancelled'].includes(old.status) && old.error !== 'PLAN_RESPONSE_UNKNOWN') throw new AppError('SERVER_BUSY');
      delete session.activeJob;
    } catch (e) {
      if (e instanceof AppError && (e.code === 'RESULT_EXPIRED' || (isLocalModel(session.model) && e.code === 'REQUEST_NOT_FOUND'))) delete session.activeJob;
      else throw e;
    }
  }
  Object.assign(session, choice, { generation, automatic, autoPaused: !automatic && !sameTranslation(choice, automaticTranslation(prefs, siteHost(tab.url, prefs))) });
  await chrome.storage.session.set({ [key(tab.id!)]: session });
  return chrome.tabs.sendMessage(tab.id!, { type: 'FT_START', url: session.url, action, sessionId: session.sessionId, model: session.model, targetLanguage: session.targetLanguage, viewMode: prefs.viewMode }, { documentId });
}
function siteHost(raw: string | undefined, prefs: Preferences) {
  if (!raw || !allowedPage(raw, prefs.excludedHosts)) return '';
  const host = new URL(raw).hostname;
  return /^[a-z\d.-]+$/.test(host) ? host : '';
}
function autoPolicy(host: string, prefs: Preferences) {
  return host && (Object.hasOwn(prefs.autoSites, host) ? prefs.autoSites[host] : prefs.autoTranslate);
}
function hasPageAccess(url: string, host: string) {
  return chrome.permissions.contains({ origins: [`${new URL(url).protocol}//${host}/*`] });
}
async function maybeAuto(tab: chrome.tabs.Tab, resume = false) {
  await startup;
  if (!tab.id || tab.incognito || !tab.active) return;
  // A load can finish between reading the tab and saving the site rule.
  // Recheck only that document's URL, never the newly active tab.
  if (resume && tab.status !== 'complete') {
    const current = await chrome.tabs.get(tab.id);
    if (!current.active || current.url !== tab.url || current.windowId !== tab.windowId) return;
    tab = current;
  }
  if (!tab.id || tab.status !== 'complete') return;
  if (tab.url?.startsWith('https://x.com/')) void prepareToolbar(tab).catch(() => undefined);
  const prefs = await preferences();
  const host = siteHost(tab.url, prefs);
  if (!prefs.token || !autoPolicy(host, prefs) || !await hasPageAccess(tab.url!, host)) return;
  await startTranslation(tab, prefs, 'auto', automaticTranslation(prefs, host), resume);
}
const mutations = new Map<number, Promise<unknown>>();
async function pageMessage(raw: unknown, sender: chrome.runtime.MessageSender, prefs: Preferences) {
  const message = PageMessage.parse(raw);
  const id = sender.tab?.id;
  if (id === undefined || sender.frameId !== 0 || sender.id !== chrome.runtime.id || sender.tab?.incognito) throw new AppError('SESSION_INVALID');
  if (message.type === 'PAGE_STATE' || message.type === 'PAGE_TRANSLATED') {
    const session = (await chrome.storage.session.get(key(id)))[key(id)] as Session | undefined;
    const tab = await chrome.tabs.get(id);
    if (!session || session.sessionId !== message.sessionId || session.documentId !== sender.documentId ||
        session.url !== tab.url || !allowedPage(tab.url ?? '', prefs.excludedHosts)) throw new AppError('SESSION_INVALID');
    if (message.type === 'PAGE_TRANSLATED') return api('/v1/local/usage/page', {}, prefs.token);
    await setAction(id, message.activity);
    return {};
  }
  const prior = mutations.get(id) ?? Promise.resolve();
  const next = prior.catch(() => undefined).then(async () => {
    const session = (await chrome.storage.session.get(key(id)))[key(id)] as Session | undefined;
    if (!session || session.sessionId !== message.sessionId || session.documentId !== sender.documentId) throw new AppError('SESSION_INVALID');
    // sender.url may retain the document's original URL after history.pushState.
    // Read the current trusted tab URL while still binding to the same documentId.
    const currentUrl = (await chrome.tabs.get(id)).url;
    const path = jobPath(session.model);
    const local = isLocalModel(session.model);
    if (message.type !== 'PAGE_CANCEL' && (session.url !== currentUrl || !allowedPage(currentUrl ?? '', prefs.excludedHosts) || (!local && !prefs.consent))) throw new AppError('SESSION_INVALID');
    if (message.type === 'PAGE_JOB') {
      if (session.automatic) {
        const host = siteHost(currentUrl, prefs);
        if (!sameTranslation(session, automaticTranslation(prefs, host)) || !autoPolicy(host, prefs) || session.autoPaused || !await hasPageAccess(currentUrl!, host)) throw new AppError('SESSION_INVALID');
      }
      if (session.activeJob) throw new AppError('SERVER_BUSY');
      if (message.input.model !== session.model || message.input.targetLanguage !== session.targetLanguage) throw new AppError('SESSION_INVALID');
      const count = message.input.segments.reduce((n, s) => n + chars(s.text), 0);
      if (session.totalChars + count > LIMITS.pageChars) throw new AppError('PAGE_LIMIT');
      session.totalChars += count; session.activeJob = message.input.requestId;
      await chrome.storage.session.set({ [key(id)]: session });
      try { return await api(path, !local && session.generation
        ? { generation: session.generation, input: message.input } : message.input, prefs.token); }
      catch (e) {
        if (e instanceof AppError && e.code !== 'CONNECTION_FAILED' && e.code !== 'REQUEST_ALREADY_ACCEPTED') { delete session.activeJob; await chrome.storage.session.set({ [key(id)]: session }); throw e; }
        // A lost POST is recovered by looking up the same id; never resend generation.
        return api(`${path}/result`, { requestId: message.input.requestId }, prefs.token);
      }
    }
    if (session.activeJob !== message.requestId) throw new AppError('SESSION_INVALID');
    if (message.type === 'PAGE_CANCEL') return api(`${path}/cancel`, { requestId: message.requestId }, prefs.token);
    const result = await api(`${path}/result`, { requestId: message.requestId }, prefs.token) as JobResult;
    if (['completed', 'failed', 'cancelled', 'unknown'].includes(result.status)) { delete session.activeJob; await chrome.storage.session.set({ [key(id)]: session }); }
    return result;
  });
  mutations.set(id, next);
  try { return await next; } finally { if (mutations.get(id) === next) mutations.delete(id); }
}
const preferenceMessages = new Set(['UI_PAIR', 'UI_VIEW', 'UI_DEFAULTS', 'UI_SITE_MODEL', 'UI_SAVE', 'UI_RESET', 'UI_AUTO_GLOBAL', 'UI_AUTO_SITE', 'UI_AUTO_LANGUAGE']);
let updatingPreferences: Promise<unknown> = Promise.resolve();
function fromPlayer(sender: chrome.runtime.MessageSender | undefined) {
  return sender?.id === chrome.runtime.id && sender.frameId === 0 &&
    !!sender.tab && !sender.tab.incognito && sender.url === chrome.runtime.getURL('player.html');
}
async function handle(raw: unknown, sender: chrome.runtime.MessageSender) {
  await startup;
  if (sender.id !== chrome.runtime.id) throw new AppError('SESSION_INVALID');
  if (typeof raw === 'object' && raw && 'type' in raw && raw.type === 'UI_INTERFACE_LANGUAGE') {
    await interfaceReady;
    return uiLanguage;
  }
  if (typeof raw === 'object' && raw && 'type' in raw && raw.type === 'LOCAL_FILE_DUB') {
    if (!fromPlayer(sender)) throw new AppError('SESSION_INVALID');
    const { message } = z.strictObject({ type: z.literal('LOCAL_FILE_DUB'), message: DubMessage }).parse(raw);
    return api('/v1/local/file-dub', message, (await preferences()).token);
  }
  const trusted = [chrome.runtime.getURL('popup.html'), chrome.runtime.getURL('options.html')].includes(sender.url ?? '');
  if (!trusted) return pageMessage(raw, sender, await preferences());
  const message = UI.parse(raw);
  if (message.type === 'UI_CAPTIONS' && (sender.id !== chrome.runtime.id || sender.url !== chrome.runtime.getURL('popup.html')))
    throw new AppError('SESSION_INVALID');
  const run = async () => handleUI(message, await preferences());
  if (!preferenceMessages.has(message.type)) return run();
  updatingPreferences = updatingPreferences.catch(() => undefined).then(run);
  return updatingPreferences;
}
async function handleUI(message: z.infer<typeof UI>, prefs: Preferences) {
  if (message.type === 'UI_CAPTIONS') {
    const tab = await currentTab(message.windowId);
    if (message.action === 'start') return captions.start(tab, prefs, message.saveNotes);
    await captions.stop(tab.id!);
    return { active: false };
  }
  if (message.type === 'UI_PAIR') {
    const { browserClient = crypto.randomUUID() } = await chrome.storage.local.get('browserClient');
    const bytes = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(message.token));
    const tokenHash = Array.from(new Uint8Array(bytes), n => n.toString(16).padStart(2, '0')).join('');
    let response: Response;
    try {
      response = await fetch(API_URL + '/v1/pair', { method: 'POST', credentials: 'omit', redirect: 'error',
        headers: { 'Content-Type': 'application/json' }, cache: 'no-store', signal: AbortSignal.timeout(60000),
        body: JSON.stringify({ extensionId: chrome.runtime.id, client: browserClient, tokenHash }) });
    } catch { throw new AppError('CONNECTION_FAILED'); }
    const value = await response.json();
    if (!response.ok || value.paired !== true) throw new AppError(value.error ?? 'PAIR_DENIED');
    await chrome.storage.local.set({ browserClient, preferences: { ...prefs, token: message.token } });
    return { paired: true };
  }
  if (message.type === 'UI_SETTINGS') return { ...prefs, token: undefined, paired: !!prefs.token, extensionId: chrome.runtime.id };
  if (message.type === 'UI_VIEW') {
    await chrome.storage.local.set({ preferences: { ...prefs, viewMode: message.viewMode } });
    const tab = await currentTab(message.windowId);
    return chrome.tabs.sendMessage(tab.id!, { type: 'FT_CONTROL', action: 'mode', viewMode: message.viewMode }, { frameId: 0 }).catch(() => ({ saved: true }));
  }
  if (message.type === 'UI_DEFAULTS') {
    const next: Preferences = message.model === LAYA_MODEL ? { ...prefs, engine: 'laya', targetLanguage: message.targetLanguage }
      : message.model === MACOS_MODEL ? { ...prefs, engine: 'macos', targetLanguage: message.targetLanguage }
      : isPlamoModel(message.model) ? { ...prefs, engine: 'plamo', plamoModel: message.model }
      : { ...prefs, engine: 'openai', model: message.model, targetLanguage: message.targetLanguage };
    if (!sameTranslation(translation(prefs), translation(next))) await saveModelPreferences(prefs, next, message.windowId);
    return { saved: true };
  }
  if (message.type === 'UI_SAVE') {
    await cancelSessions(prefs);
    await chrome.storage.local.set({ preferences: { ...prefs, ...message.settings, token: message.settings.token || prefs.token } }); return { saved: true };
  }
  if (message.type === 'UI_RESET') { await cancelSessions(prefs); await chrome.storage.local.set({ preferences: { ...prefs, token: '', consent: false } }); return { saved: true }; }
  if (message.type === 'UI_STATUS') {
    if (message.scope === 'cloud' || !message.scope && prefs.engine === 'openai') return api('/v1/status', {}, prefs.token);
    const status = await api('/v1/local/status', {}, prefs.token);
    return { ...status, authMode: 'local', models: [...status.models, ...(status.macos ? [status.macos] : []), ...(status.laya ? [status.laya] : [])], selectedModel: translation(prefs).model };
  }
  if (message.type === 'UI_AUTO_LANGUAGE') {
    const tab = await currentTab(message.windowId);
    await saveModelPreferences(prefs, { ...prefs, autoTargetLanguage: message.language }, tab.windowId);
    return { saved: true };
  }
  if (message.type === 'UI_AUTO_STATE' || message.type === 'UI_AUTO_GLOBAL' || message.type === 'UI_AUTO_SITE' || message.type === 'UI_SITE_MODEL') {
    const tab = await currentTab(message.windowId);
    const host = tab.incognito ? '' : siteHost(tab.url, prefs);
    if (message.type === 'UI_AUTO_STATE') return { host, siteModel: siteModel(prefs, host), model: automaticTranslation(prefs, host).model, enabled: prefs.autoTranslate, targetLanguage: prefs.autoTargetLanguage, mode: Object.hasOwn(prefs.autoSites, host) ? prefs.autoSites[host] ? 'on' : 'off' : 'inherit' };
    if (message.type === 'UI_SITE_MODEL') {
      if (!host || host !== message.host) throw new AppError('AUTO_SITE_CHANGED');
      const next = { ...prefs, siteModels: { ...prefs.siteModels } };
      if (message.model === null) delete next.siteModels[host];
      else next.siteModels[host] = message.model;
      if (siteModel(prefs, host) !== message.model) await saveModelPreferences(prefs, next, tab.windowId);
      return { saved: true };
    }
    const next = { ...prefs, autoSites: { ...prefs.autoSites } };
    if (message.type === 'UI_AUTO_GLOBAL') {
      if (message.enabled && !await chrome.permissions.contains({ origins: AUTO_ORIGINS })) throw new AppError('AUTO_PERMISSION_REQUIRED');
      next.autoTranslate = message.enabled;
    } else {
      if (!host || host !== message.host) throw new AppError('AUTO_SITE_CHANGED');
      if (message.mode === 'on' && !await chrome.permissions.contains({ origins: siteOrigins(host) })) throw new AppError('AUTO_PERMISSION_REQUIRED');
      if (message.mode === 'inherit') delete next.autoSites[host];
      else next.autoSites[host] = message.mode === 'on';
    }
    await chrome.storage.local.set({ preferences: next });
    await stopTextSessions(prefs, session => !!session.automatic && !autoPolicy(siteHost(session.url, next), next));
    if (autoPolicy(host, next)) void maybeAuto(tab, true).catch(() => undefined);
    return { saved: true };
  }
  return uiAction(message.action, prefs, message.windowId, message.translation);
}
async function saveModelPreferences(prefs: Preferences, next: Preferences, windowId?: number) {
  await chrome.storage.local.set({ preferences: next });
  if (!prefs.token) return;
  await stopTextSessions(prefs, session => {
    const host = siteHost(session.url, prefs);
    const resolve = session.automatic ? automaticTranslation : translation;
    const selected = resolve(next, host);
    return !sameTranslation(resolve(prefs, host), selected) && !sameTranslation(session, selected);
  });
  if (windowId !== undefined) void currentTab(windowId).then(tab => {
    const host = siteHost(tab.url, prefs);
    if (!sameTranslation(automaticTranslation(prefs, host), automaticTranslation(next, host))) return maybeAuto(tab, true);
  }).catch(() => undefined);
}
async function cancelSessions(prefs: Preferences) {
  if (!prefs.token) return;
  await stopTextSessions(prefs, () => true);
}
async function stopTextSessions(prefs: Preferences, match: (session: Session) => boolean) {
  const stored = await chrome.storage.session.get(null);
  for (const [name, session] of Object.entries(stored)) if (name.startsWith('tab:') && match(session)) {
    await chrome.tabs.sendMessage(session.tabId, { type: 'FT_CONTROL', action: 'stop' }, { documentId: session.documentId }).catch(() => undefined);
    if (session.activeJob) await api(`${jobPath(session.model)}/cancel`, { requestId: session.activeJob }, prefs.token).catch(() => undefined);
  }
}
chrome.storage.onChanged.addListener((changes, area) => {
  if (area === 'local' && changes.preferences) captions.changed(changes.preferences.newValue as Preferences | undefined);
  if (area !== 'local' || !changes[UI_LANGUAGE_KEY]) return;
  const value = validUiLanguage(changes[UI_LANGUAGE_KEY].newValue);
  void interfaceReady.then(async () => {
    await applyInterfaceLanguage(value);
    const tabs = await chrome.tabs.query({});
    if (uiLanguage !== value) return;
    await Promise.allSettled(tabs.map(async tab => {
      if (tab.id === undefined || tab.incognito) return;
      const state = await chrome.tabs.sendMessage(tab.id, { type: 'FT_INTERFACE_LANGUAGE', value }, { frameId: 0 }).catch(() => undefined);
      if (uiLanguage === value) await chrome.action.setTitle({ tabId: tab.id, title: actionTitle(activityOf(state ?? {})) });
    }));
  }).catch(() => undefined);
});
chrome.runtime.onMessage.addListener((message, sender, respond) => {
  if (sender.id === chrome.runtime.id && sender.url === chrome.runtime.getURL('appearance.html')) {
    if (message?.type !== 'TOOLBAR_THEME' || typeof message.dark !== 'boolean') return false;
    void refreshAppearance(message.dark).then(() => respond(true), () => respond(false));
    return true;
  }
  void handle(message, sender).then(data => respond({ ok: true, data }), e => respond({ ok: false, error: e instanceof AppError ? e.code : e instanceof z.ZodError ? 'INVALID_REQUEST' : 'CONNECTION_FAILED', ...(e instanceof AppError && e.retryAt ? { retryAt: e.retryAt } : {}) }));
  return true;
});
chrome.runtime.onConnect.addListener(port => {
  if (port.name !== 'LOCAL_FILE_CLOCK') return;
  if (!fromPlayer(port.sender)) { port.disconnect(); return; }
  // Keep position updates going for a background player without touching tab audio.
  const clock = setInterval(() => {
    try { port.postMessage('tick'); }
    catch { clearInterval(clock); }
  }, 180);
  port.onDisconnect.addListener(() => clearInterval(clock));
});
chrome.action.onClicked.addListener(tab => { void openToolbar(tab).catch(() => undefined); });
chrome.runtime.onInstalled.addListener(() => {
  void chrome.tabs.query({ active: true }).then(tabs => Promise.allSettled(tabs.map(prepareToolbar)));
});
chrome.commands.onCommand.addListener(command => {
  if (command === 'translate-page') void startup.then(preferences).then(p => uiAction('translate', p)).catch(() => undefined);
});
chrome.tabs.onUpdated.addListener((_id, change, tab) => {
  if (change.status === 'loading' || change.url) void captions.stop(_id);
  if (change.status === 'loading' || change.url) void setAction(tab.id!, 'idle').catch(() => undefined);
  if (change.status === 'complete' || change.url) void maybeAuto(tab).catch(() => undefined);
});
chrome.tabs.onActivated.addListener(({ tabId }) => {
  void chrome.tabs.get(tabId).then(tab => maybeAuto(tab)).catch(() => undefined);
});
chrome.runtime.onStartup.addListener(() => {
  void chrome.tabs.query({ active: true }).then(tabs => Promise.allSettled(tabs.map(tab => maybeAuto(tab))));
});
chrome.tabs.onRemoved.addListener(id => {
  void captions.stop(id);
  void startup.then(async () => {
    const session = (await chrome.storage.session.get(key(id)))[key(id)] as Session | undefined;
    if (session?.activeJob) await api(`${jobPath(session.model)}/cancel`, { requestId: session.activeJob }, (await preferences()).token).catch(() => undefined);
    await chrome.storage.session.remove(key(id));
  });
});
