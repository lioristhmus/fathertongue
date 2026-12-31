import { activeCue, DisplayedCaption, RollingCaption, showingTrack, YouTubeBreak } from './current-caption.ts';
import type { DubStatus } from '../../shared/local-player.ts';

type Service = 'youtube' | 'x';
type Begin = { type: 'begin'; service: Service; url: string; saveNotes: boolean };
type Reply = { type: 'reply'; revision: number; status: DubStatus };
const player = (v: HTMLVideoElement) => v.closest('#movie_player, .html5-video-player');
const adSelector = '.ad-showing, .ad-interrupting';
function area(element: Element) {
  if (element.closest('[hidden], [aria-hidden=true]') ||
      !element.checkVisibility({ checkOpacity: true, checkVisibilityCSS: true })) return 0;
  const r = element.getBoundingClientRect();
  return Math.max(0, Math.min(innerWidth, r.right) - Math.max(0, r.left)) *
    Math.max(0, Math.min(innerHeight, r.bottom) - Math.max(0, r.top));
}

function selectedVideo(service: Service) {
  const selector = service === 'youtube' ? '#movie_player video, .html5-video-player video' : 'video';
  return Array.from(document.querySelectorAll<HTMLVideoElement>(selector))
    .filter(v => area(v) > 0 && (!v.ended || (service === 'youtube' && player(v)?.matches(adSelector))))
    .sort((a, b) => Number(a.paused) - Number(b.paused) || area(b) - area(a))[0];
}

// Keep quoted videos and replies separate from the outer post. In the
// current X layout the timestamp link may contain text instead of <time>.
const postScope = 'article, [data-testid="tweet"], div[role="link"]';
const permalink = /^\/(?:\w{1,15}|i\/web)\/status\/(\d{1,22})(?:\/video\/([1-4]))?\/?$/;
function post(v: HTMLVideoElement) {
  const group = v.closest(postScope);
  if (!group) {
    const match = permalink.exec(location.pathname);
    if (match) return { videoId: match[1]!, mediaIndex: Number(match[2] || 1) };
    return;
  }
  const links = group.querySelectorAll<HTMLAnchorElement>('a[href*="/status/"]');
  const owners = new Set<string>();
  const indices = new Set<number>();
  for (const link of links) {
    if (link.origin !== location.origin || link.closest(postScope) !== group ||
        link.closest('[data-testid="tweetText"], [dir="auto"][lang], [contenteditable="true"]')) continue;
    const isTimestamp = link.querySelector('time') || link.parentElement?.matches('.inline-flex.w-fit');
    const isQuote = group.matches('div[role="link"]') && link.parentElement === group;
    if (!isTimestamp && !isQuote) continue;
    const match = permalink.exec(link.pathname);
    if (match) {
      owners.add(match[1]!);
      if (match[2]) indices.add(Number(match[2]));
    }
  }
  if (owners.size !== 1 || indices.size > 1) return;
  const videos = [...group.querySelectorAll('video')].filter(item => item.closest(postScope) === group);
  const mediaIndex = (videos.length === 1 ? [...indices][0] : undefined) ?? videos.indexOf(v) + 1;
  if (mediaIndex > 0 && mediaIndex <= 4) return { videoId: [...owners][0]!, mediaIndex };
}

function youtubeID() {
  const url = new URL(location.href);
  const id = url.pathname === '/watch' ? url.searchParams.get('v') :
    url.pathname.match(/^\/(?:shorts|live)\/([\w-]{11})(?:\/|$)/)?.[1];
  return id && /^[\w-]{11}$/.test(id) ? id : undefined;
}

function drawn(container: Element) {
  // Read the visible caption spans only, never the watch page's transcript.
  const spans = container.querySelectorAll<HTMLElement>('.ytp-caption-segment');
  return Array.from(spans).filter(el => area(el) > 0).map(el => el.innerText.trim()).filter(Boolean)
    .join(' ').replace(/\s+/gu, ' ').trim();
}

function start(port: chrome.runtime.Port, begin: Begin) {
  const selected = selectedVideo(begin.service);
  if (!selected || location.href !== begin.url) { port.postMessage({ type: 'end', error: 'NO_VIDEO' }); return; }
  let video: HTMLVideoElement = selected;
  const yt = begin.service === 'youtube';
  const shellAtStart = yt ? player(video) : null;
  const commercial = new YouTubeBreak();
  const owner = yt ? { videoId: youtubeID() } : post(video);
  if (begin.saveNotes && !owner?.videoId) { port.postMessage({ type: 'end', error: 'NO_OWNER' }); return; }
  const noteName = yt && begin.saveNotes ? document.querySelector<HTMLElement>('ytd-watch-metadata h1')
    ?.innerText.replace(/[\p{Cc}\p{Cf}]+/gu, ' ').trim().slice(0, 120).replace(/[\uD800-\uDBFF]$/, '') : undefined;
  const metadata = begin.saveNotes ? { ...owner, ...(noteName ? { noteName } : {}) } : {};
  const display = new DisplayedCaption();
  const rolling = new RollingCaption();
  // Timestamp on the player's paint, without waiting for the next clock
  // poll. Only watch the visible player's own caption container.
  let observed: Element | null = null;
  const observer = yt ? new MutationObserver(() => {
    if (!video.paused && !video.seeking) sample();
  }) : undefined;
  let listeners = new AbortController();
  const breakObserver = yt ? new MutationObserver(() => sample()) : undefined;
  let source = video.currentSrc;
  let lastTime = 0, lastRate = 1, lastHold = -Infinity;
  let duration = 0, revision = 0, lastTick = 0;
  let priorVolume: number | undefined, applied: number | undefined;
  let lastTrack: TextTrack | undefined, lastDrawn = '', hadCaptions = false;
  let closed = false, timer: number;

  function restore() {
    if (priorVolume !== undefined && video.volume === applied) video.volume = priorVolume;
    priorVolume = applied = undefined;
  }
  function dispose() {
    if (closed) return;
    closed = true;
    window.clearInterval(timer);
    observer?.disconnect();
    breakObserver?.disconnect();
    listeners.abort();
    window.removeEventListener('pagehide', closePage);
    restore();
  }
  function end(error?: string) {
    if (closed) return;
    dispose();
    try { port.postMessage({ type: 'end', error }); } catch { /* worker stopped */ }
  }
  function reset() {
    revision++;
    display.reset(lastDrawn);
    rolling.reset(lastDrawn);
    restore();
  }
  function suspend() {
    // Only report the last main-video clock. No ad text, time, or volume.
    if (lastTick - lastHold < 550) return;
    lastHold = lastTick;
    try {
      if (duration) port.postMessage({ type: 'sample', ad: true, data: {
        ...metadata, revision, time: lastTime, rate: lastRate, duration, playing: false, cues: []
      } });
      else port.postMessage({ type: 'break' });
    } catch { dispose(); }
  }
  function sample() {
    if (closed) return;
    lastTick = performance.now();
    if (location.href !== begin.url || (yt && youtubeID() !== owner?.videoId)) return end();
    const replaced = !video.isConnected || !!source && video.currentSrc !== source ||
      !!duration && (!Number.isFinite(video.duration) || Math.abs(duration - video.duration) > 0.25);
    if (yt && owner?.videoId && shellAtStart) {
      const shell = shellAtStart.isConnected ? shellAtStart :
        shellAtStart.id === 'movie_player' ? document.querySelector('#movie_player') : null;
      const ad = !!shell?.matches(adSelector);
      if (ad || replaced || commercial.holding) {
        const held = commercial.holding;
        const main = !ad && shell ? shell.querySelector<HTMLVideoElement>('video.html5-main-video') ??
          shell.querySelector<HTMLVideoElement>('video') : null;
        const ready = !!main && !!main.currentSrc && !main.ended && !main.seeking && main.readyState >= 2 &&
          Number.isFinite(main.duration) && main.duration > 0 &&
          (!duration || Math.abs(duration - main.duration) <= 0.25) && area(main) > 0;
        const action = commercial.step(lastTick, ad, replaced, ready);
        if (action === 'end') return end();
        if (!held) {
          reset();
          observer?.disconnect();
          observed = null;
          lastTrack?.removeEventListener('cuechange', sample);
          lastTrack = undefined;
          hadCaptions = false;
          lastHold = -Infinity;
        }
        if (action !== 'resume' || !main) return suspend();
        video = main;
        source = video.currentSrc;
        attach();
        reset();
      }
    } else if (replaced || (yt && player(video)?.matches(adSelector)) ||
               (!yt && JSON.stringify(post(video)) !== JSON.stringify(owner))) return end();
    const v = video;
    if (v.ended || !area(v)) return end();
    if (v.readyState < 1 && !duration) return;
    source ||= v.currentSrc;
    if (!Number.isFinite(v.duration) || v.duration <= 0 || v.duration > 86_400 ||
        v.playbackRate < 0.1 || v.playbackRate > 4) return end('VIDEO');
    if (duration && Math.abs(duration - v.duration) > 0.25) return end();
    duration ||= v.duration;
    const time = Math.max(0, Math.min(duration, v.currentTime));
    lastRate = v.playbackRate;
    lastTime = time;
    const playing = !v.paused && !v.seeking && v.readyState >= 3 && time < duration;
    const shell = yt ? player(v) : null;
    const disabled = !!shell?.querySelector('.ytp-subtitles-button[aria-pressed="false"]');
    const track = disabled ? undefined : showingTrack(v);
    const container = !disabled && !track && shell
      ? shell.querySelector('.ytp-caption-window-container') : null;
    if (observed !== container) {
      observer?.disconnect();
      observed = container;
      if (container) observer?.observe(container, { childList: true, characterData: true, subtree: true });
    }
    if (lastTrack !== track || (disabled && hadCaptions)) {
      lastTrack?.removeEventListener('cuechange', sample);
      track?.addEventListener('cuechange', sample, { signal: listeners.signal });
      reset();
      lastTrack = track;
      lastDrawn = '';
      hadCaptions = false;
    }
    let cue;
    if (playing && !disabled) {
      if (track) cue = activeCue(track, time, duration);
      else if (shell) {
        const lines = Array.from(container?.querySelectorAll('.ytp-caption-window-rollup .caption-visual-line') ?? [])
          .map(drawn).filter(Boolean);
        if (lines.length) {
          display.reset();
          lastDrawn = lines.join('\n');
          cue = rolling.sample(lines, time, duration, v.playbackRate);
        } else {
          rolling.reset();
          lastDrawn = container ? drawn(container) : '';
          cue = display.sample(lastDrawn, time, duration);
        }
      }
    }
    if (cue) hadCaptions = true;
    if (!playing || disabled || (!track && !shell)) restore();
    try {
      port.postMessage({ type: 'sample', warm: playing && !!(track || container), data: { ...metadata, revision, time, rate: v.playbackRate,
        duration, playing, cues: cue ? [cue] : [] } });
    } catch { dispose(); }
  }

  port.onDisconnect.addListener(dispose);
  port.onMessage.addListener((msg: Reply | { type: 'resample' }) => {
    if (msg.type === 'resample') { lastHold = -Infinity; sample(); return; }
    if (msg.type !== 'reply' || msg.revision !== revision || closed || commercial.holding) return;
    const { seekTime, originalVolume: mix, start } = msg.status;
    if (begin.saveNotes && seekTime !== undefined && seekTime >= 0 && seekTime < duration) {
      video.currentTime = seekTime;
      return;
    }
    if (start === undefined || video.paused || video.seeking || mix === undefined || !(mix >= 0 && mix <= 1)) {
      restore();
    } else if (!video.muted) {
      // Never raise a quiet player's volume or undo a manual volume change.
      if (video.volume !== applied) priorVolume = video.volume;
      applied = Math.min(priorVolume ?? video.volume, mix);
      if (video.volume !== applied) video.volume = applied;
    }
  });
  function attach() {
    listeners.abort();
    listeners = new AbortController();
    const options = { signal: listeners.signal };
    breakObserver?.disconnect();
    const shell = player(video);
    if (shell) breakObserver?.observe(shell, { attributes: true, attributeFilter: ['class'] });
    video.textTracks.addEventListener('change', sample, options);
    video.addEventListener('seeking', () => { if (!commercial.holding) reset(); sample(); }, options);
    for (const name of ['seeked', 'playing', 'ratechange', 'pause', 'waiting', 'ended', 'emptied', 'loadedmetadata']) {
      video.addEventListener(name, sample, options);
    }
    video.addEventListener('timeupdate', () => { if (performance.now() - lastTick > 100) sample(); }, options);
  }
  function closePage() { end(); }
  window.addEventListener('pagehide', closePage);
  attach();
  timer = window.setInterval(sample, 120);
  sample();
}

// Isolated world, top frame, injected only after the user clicks Start.
// No page message, DOM event, auto-translate setting or saved note can start it.
const scope = globalThis as typeof globalThis & { fathertongueCaptions?: boolean };
if (window === window.top && !scope.fathertongueCaptions) {
  scope.fathertongueCaptions = true;
  chrome.runtime.onConnect.addListener(port => {
    if (port.name !== 'FT_CURRENT_CAPTION' || port.sender?.id !== chrome.runtime.id) return;
    const receive = (msg: Begin) => {
      port.onMessage.removeListener(receive);
      if (msg.type === 'begin') start(port, msg);
    };
    port.onMessage.addListener(receive);
  });
}
