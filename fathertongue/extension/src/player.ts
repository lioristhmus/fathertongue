import { errors } from './dub-errors.ts';
import { bindDocumentInterface, localizedError, readInterfaceLanguage, setInterfaceLanguage, t, UI_LANGUAGE_KEY } from './i18n.ts';
import { element, message } from './ui.ts';
import { maxSubtitleBytes, noteKey, parseSubtitles, subtitleWindow } from './subtitles.ts';
import type { DubCue, DubMessage, DubStatus } from '../../shared/local-player.ts';

const video = element<HTMLVideoElement>('video');
const file = element<HTMLInputElement>('media');
const subtitles = element<HTMLInputElement>('subtitles');
const rights = element<HTMLInputElement>('rights');
const save = element<HTMLInputElement>('save');
const name = element<HTMLInputElement>('name');
const inputs = element<HTMLFieldSetElement>('inputs');
const start = element<HTMLButtonElement>('start');
const stop = element<HTMLButtonElement>('stop');
const localize = bindDocumentInterface();
type Session = {
  id: string; revision: number; cues: DubCue[]; fileKey?: string; noteName?: string;
  volume: number; muted: boolean; mix?: number;
  port?: chrome.runtime.Port; sending?: boolean; pending?: boolean;
};
let session: Session | undefined;
let resource: string | undefined;
let status = '', failure = '';
let settling = Promise.resolve();

function setText(id: string, text: string) {
  const field = element(id);
  if (field.textContent !== text) field.textContent = text;
}

function render() {
  const active = !!session;
  inputs.disabled = active;
  start.hidden = active;
  stop.hidden = !active;
  start.disabled = !rights.checked || !file.files?.length || !subtitles.files?.length ||
    video.readyState < 1 || !!video.error || !Number.isFinite(video.duration) || video.duration <= 0 || video.duration > 86_400;
  element('notes').hidden = !save.checked;
  setText('state', status ? t(status) : '');
  setText('notice', failure ? (errors[failure] ? t(errors[failure]!) : localizedError(failure)) : '');
}
function optionsChanged() {
  rights.checked = save.checked = false;
  name.value = '';
  failure = status = '';
  render();
}

function send(data: DubMessage) {
  return message<DubStatus>({ type: 'LOCAL_FILE_DUB', message: data });
}

function finish(error = '') {
  const previous = session;
  session = undefined;
  if (previous) {
    previous.port?.disconnect();
    if (previous.port) {
      settling = send({ action: 'stop', session: previous.id, revision: previous.revision,
        time: video.currentTime }).then(() => undefined, () => undefined);
    }
    video.volume = previous.volume;
    video.muted = previous.muted;
    previous.cues = [];
  }
  setText('caption', '');
  optionsChanged();
  failure = error;
  render();
}

async function update(current: Session) {
  if (session !== current || !current.port) return;
  if (current.sending) { current.pending = true; return; }
  current.sending = true;
  const { revision, fileKey, noteName } = current;
  const time = video.currentTime;
  const cues = subtitleWindow(current.cues, time);
  setText('caption', cues.find(c => c.start <= time && c.end > time)?.text ?? '');
  try {
    const reply = await send({ action: 'localFile', authorized: true, session: current.id, revision,
      time, playing: !video.paused && !video.seeking && video.readyState >= 3, rate: video.playbackRate,
      duration: video.duration, saveNotes: !!fileKey, ...(fileKey ? { fileKey, noteName } : {}), cues });
    if (session !== current || current.revision !== revision) return;
    if (reply.seekTime !== undefined && !video.seeking && Number.isFinite(reply.seekTime)
        && reply.seekTime >= 0 && reply.seekTime <= video.duration) video.currentTime = reply.seekTime;
    const mix = reply.originalVolume;
    if (mix !== undefined && mix !== current.mix && mix >= 0 && mix <= 1) {
      video.volume = mix;
      video.muted = current.muted || mix === 0;
      current.mix = mix;
    }
    status = video.paused ? '一時停止中' : reply.waiting ? '音声を準備中…' : '吹き替え中';
    render();
  } catch (e) {
    if (session === current) finish(e instanceof Error ? e.message : 'CONNECTION_FAILED');
  } finally {
    current.sending = false;
    if (current.pending) { current.pending = false; void update(current); }
  }
}

async function begin() {
  const media = file.files?.[0], source = subtitles.files?.[0];
  if (session || !media || !source || !rights.checked || start.disabled) return;
  const current: Session = { id: crypto.randomUUID(), revision: 0, cues: [], volume: video.volume, muted: video.muted };
  session = current;
  failure = '';
  status = '音声を準備中…';
  render();
  try {
    if (!/\.(srt|vtt)$/i.test(source.name) || source.size > maxSubtitleBytes) throw new Error('SUBTITLES');
    const bytes = await source.arrayBuffer();
    if (session !== current) return;
    current.cues = parseSubtitles(new TextDecoder('utf-8', { fatal: true }).decode(bytes), video.duration);
    if (save.checked) {
      current.fileKey = await noteKey(media, bytes, video.duration);
      current.noteName = name.value.replace(/[\p{Cc}/\\]/gu, ' ').trim();
    }
  } catch {
    if (session === current) finish('SUBTITLES');
    return;
  }
  await settling;
  if (session !== current) return;
  if (video.ended) video.currentTime = 0;
  try { current.port = chrome.runtime.connect({ name: 'LOCAL_FILE_CLOCK' }); }
  catch { finish('CONNECTION_FAILED'); return; }
  current.port.onMessage.addListener(() => void update(current));
  current.port.onDisconnect.addListener(() => {
    if (session === current) finish('CONNECTION_FAILED');
  });
  await update(current);
  if (session === current && video.paused) {
    try { await video.play(); } catch { /* Native play control remains available. */ }
  }
}

file.addEventListener('change', () => {
  if (resource) URL.revokeObjectURL(resource);
  video.removeAttribute('src');
  const media = file.files?.[0];
  resource = media ? URL.createObjectURL(media) : undefined;
  if (resource) video.src = resource;
  video.load();
  optionsChanged();
});
subtitles.addEventListener('change', optionsChanged);
rights.addEventListener('change', render);
save.addEventListener('change', render);
video.addEventListener('loadedmetadata', () => {
  if (!Number.isFinite(video.duration) || video.duration <= 0 || video.duration > 86_400) finish('VIDEO');
  else render();
});
video.addEventListener('error', () => finish('VIDEO'));
video.addEventListener('ended', () => finish());
for (const event of ['seeking', 'seeked', 'playing', 'pause', 'waiting', 'ratechange']) {
  video.addEventListener(event, () => {
    if (!session?.port) return;
    if (event === 'seeking') session.revision++;
    void update(session);
  });
}
start.addEventListener('click', () => void begin());
stop.addEventListener('click', () => finish());
element('settings').addEventListener('click', () => void chrome.runtime.openOptionsPage());
window.addEventListener('pagehide', () => {
  finish();
  video.pause();
  if (resource) URL.revokeObjectURL(resource);
  resource = undefined;
  file.value = subtitles.value = '';
  video.removeAttribute('src');
  video.load();
});
async function language() {
  setInterfaceLanguage(await readInterfaceLanguage());
  localize();
  render();
}
chrome.storage.onChanged.addListener((changes, area) => {
  if (area === 'local' && changes[UI_LANGUAGE_KEY]) void language();
});
optionsChanged();
void language();
