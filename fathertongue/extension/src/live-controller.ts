import { LiveMessage, type DubStatus } from '../../shared/local-player.ts';
import { AppError, allowedPage, videoSite, type Preferences } from '../../shared/protocol.ts';

type Phase = 'ad' | 'waiting' | 'paused' | 'preparing' | 'speaking';
export type CaptionState = { active: boolean; phase?: Phase; saveNotes?: boolean; error?: string; unavailable?: boolean };
type Live = {
  id: number; url: string; session: string; token: string; service: 'youtube' | 'x'; port: chrome.runtime.Port;
  state: CaptionState; started: boolean; sending: boolean; refresh: boolean; lastSeen: number; watchdog: ReturnType<typeof setInterval>;
};

// No saved preference for recording. One explicit click authorizes one
// video in the current document. Only this worker creates a native session.
export class LiveController {
  private live?: Live;
  private failure = new Map<number, string>();
  private closing = Promise.resolve();
  private opening = false;
  constructor(private send: (data: LiveMessage, token: string) => Promise<DubStatus>) {}

  state(tab: chrome.tabs.Tab): CaptionState | undefined {
    if (!videoSite(tab.url ?? '')) return;
    if (this.live && tab.id === this.live.id && tab.url === this.live.url) return this.live.state;
    return { active: false, error: this.failure.get(tab.id!) };
  }

  async start(tab: chrome.tabs.Tab, prefs: Preferences, saveNotes: boolean) {
    const { id, url } = tab, service = videoSite(url ?? '');
    if (!id || !url || !service || tab.incognito || !allowedPage(url, prefs.excludedHosts)) throw new AppError('PAGE_EXCLUDED');
    if (!prefs.token) throw new AppError('NOT_PAIRED');
    if (this.live || this.opening) throw new AppError('DUB_BUSY');
    this.opening = true;
    try {
      await this.closing;
      const [frame] = await chrome.scripting.executeScript({ target: { tabId: id, frameIds: [0] }, files: ['captions.js'] });
      const current = await chrome.tabs.get(id);
      if (!frame?.documentId || !current.active || current.url !== url) throw new AppError('PAGE_EXCLUDED');
      const port = chrome.tabs.connect(id, { name: 'FT_CURRENT_CAPTION', documentId: frame.documentId });
      this.failure.delete(id);
      const live: Live = {
        id, url, session: crypto.randomUUID(), token: prefs.token, service, port,
        state: { active: true, phase: 'waiting', saveNotes }, started: false, sending: false, refresh: false, lastSeen: Date.now(),
        watchdog: setInterval(() => {
          if (Date.now() - live.lastSeen > 4500) void this.stop(id, 'DUB_ENDED');
        }, 2000)
      };
      this.live = live;
      port.onDisconnect.addListener(() => { if (this.live === live) void this.stop(id); });
      port.onMessage.addListener(msg => {
        if (this.live !== live) return;
        if (msg.type === 'end') { void this.stop(id, msg.error); return; }
        if (msg.type === 'break' && service === 'youtube' && !live.started) {
          live.lastSeen = Date.now();
          live.state.phase = 'ad';
        }
        if (msg.type === 'sample') void this.tick(live, msg.data, msg.warm === true, msg.ad === true);
      });
      void chrome.action.setBadgeText({ tabId: id, text: 'CC' }).catch(() => undefined);
      port.postMessage({ type: 'begin', url, service, saveNotes });
      return live.state;
    } finally { this.opening = false; }
  }

  private async tick(live: Live, data: unknown, warm: boolean, ad: boolean) {
    live.lastSeen = Date.now();
    // A seek or short cue can arrive during an in-flight response. Ask for
    // a fresh sample on completion rather than queuing stale caption data.
    if (live.sending) { live.refresh = true; return; }
    const { service, session, token, state } = live;
    const opening = !live.started;
    live.sending = true;
    try {
      const m = LiveMessage.parse({ ...(data as object), action: 'visibleCaption', session, service, saveNotes: state.saveNotes });
      if (m.action === 'stop') return;
      state.phase = ad ? 'ad' : !m.playing ? 'paused' : m.cues.length ? 'preparing' : 'waiting';
      if (!live.started && !m.cues.length && !(warm && m.playing)) return;
      live.started = true;
      const status = await this.send(m, token);
      if (this.live !== live) return;
      if (m.playing) state.phase = status.start !== undefined ? 'speaking' : status.waiting ? 'preparing' : 'waiting';
      state.unavailable = state.saveNotes && status.saving === false;
      live.port.postMessage({ type: 'reply', revision: m.revision, status });
    } catch (error) {
      // Starting the local audio engine may outlast the socket timeout.
      // Allow exactly one fresh player sample, never replay a stale caption.
      if (opening && live.started && error instanceof AppError && error.code === 'DUB_APP_UNAVAILABLE') return;
      if (this.live === live) void this.stop(live.id, error instanceof AppError ? error.code : 'INVALID_REQUEST');
    } finally {
      live.sending = false;
      if (live.refresh && this.live === live) {
        live.refresh = false;
        try { live.port.postMessage({ type: 'resample' }); }
        catch { void this.stop(live.id); }
      }
    }
  }

  changed(next?: Preferences) {
    const live = this.live;
    if (live && (!next || next.token !== live.token || !allowedPage(live.url, next.excludedHosts ?? []))) void this.stop(live.id);
  }

  stop(id: number, error?: string) {
    this.failure.delete(id);
    const live = this.live;
    if (!live || live.id !== id) return this.closing;
    this.live = undefined;
    if (error) this.failure.set(id, error);
    clearInterval(live.watchdog);
    live.port.disconnect();
    void chrome.action.setBadgeText({ tabId: id, text: '' }).catch(() => undefined);
    if (live.started) this.closing = this.send({ action: 'stop', session: live.session }, live.token).then(() => {}, () => {});
    return this.closing;
  }
}
