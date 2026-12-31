import assert from 'node:assert/strict';
import test from 'node:test';
import { runInNewContext } from 'node:vm';
import { buildSync } from 'esbuild';

import type { LiveController } from '../extension/src/live-controller.ts';
import type { LiveMessage } from '../shared/local-player.ts';
import { defaults } from '../shared/protocol.ts';

// Run the real isolated-world entry point with a deterministic video clock.
// No browser account, site network requests, actual playback or user settings.
const script = buildSync({ entryPoints: ['extension/src/captions.ts'], format: 'iife',
  bundle: true, write: false }).outputFiles[0]!.text;
type Packet = { type: string; ad?: boolean; data?: {
  time: number; duration: number; playing: boolean; revision: number; cues: {text: string}[];
} };
type Callback = (message: unknown) => void;
function signal() {
  const subscriptions = new Set<Callback>();
  return {
    addListener(f: Callback) { subscriptions.add(f); },
    removeListener(f: Callback) { subscriptions.delete(f); },
    send(message: unknown) { for (const f of [...subscriptions]) f(message); }
  };
}

function scene(preroll = false) {
  const location = { href: 'https://www.youtube.com/watch?v=FTdemo_0001' };
  let now = 0, ad = preroll, text = 'Opening.', tick = () => {};
  const visible = { checkVisibility: () => true,
    getBoundingClientRect: () => ({ left: 0, top: 0, right: 320, bottom: 180 }) };
  const captions = { querySelectorAll(selector: string) {
    assert.equal(ad, false, 'ad text must never be inspected');
    return selector === '.ytp-caption-segment' ? [{ ...visible, innerText: text, closest: () => null }] : [];
  }};
  const shell = {
    id: 'movie_player', isConnected: true, matches: () => ad,
    querySelector(s: string): unknown {
      if (s.startsWith('video')) return current;
      return s === '.ytp-caption-window-container' ? captions : null;
    }
  };
  const video = (src: string) => Object.assign(new EventTarget(), visible, {
    paused: false, ended: false, isConnected: true, currentTime: 12, currentSrc: src,
    playbackRate: 2, volume: 0.7, seeking: false, duration: 120, readyState: 4,
    textTracks: Object.assign(new EventTarget(), { length: 0 }),
    closest: (selector: string) => selector.startsWith('#movie_player') ? shell : null,
  });
  let current = video('initial');
  const onConnect = signal(), onMessage = signal(), history: Packet[] = [];
  const window = Object.assign(new EventTarget(), {
    setInterval(f: () => void) { tick = f; return 1; },
    clearInterval() { tick = () => {}; }
  });
  Object.defineProperty(window, 'top', { value: window });
  runInNewContext(script, { window, location, innerWidth: 320, innerHeight: 180, AbortController, URL,
    performance: { now: () => now }, chrome: { runtime: { id: 'local', onConnect } },
    document: { querySelectorAll: () => [current], querySelector: () => null },
    MutationObserver: class { observe() {} disconnect() {} }
  });
  onConnect.send({ name: 'FT_CURRENT_CAPTION', sender: { id: 'local' }, onMessage,
    onDisconnect: signal(), postMessage: (m: Packet) => history.push(structuredClone(m)) });
  onMessage.send({ type: 'begin', url: location.href, service: 'youtube', saveNotes: true });
  return {
    location, history, last: () => history.at(-1)!, video: () => current,
    sample(elapsed: number, isAd: boolean, display: string) { now += elapsed; ad = isAd; text = display; tick(); },
    replace() { current.isConnected = false; current = video('replacement'); },
    reply(revision: number) {
      onMessage.send({ type: 'reply', revision, status: { start: 12, originalVolume: 0.1, seekTime: 75 } });
    },
    mix() { onMessage.send({ type: 'reply', revision: 0, status: { start: 12, originalVolume: 0.1 } }); }
  };
}

test('mid-roll restores the mix, freezes the clock and reattaches only to stable content', () => {
  const p = scene();
  assert.equal(p.last().data?.cues[0]?.text, 'Opening.');
  p.mix();
  assert.equal(p.video().volume, 0.1);
  p.video().duration = 15;
  p.video().currentTime = 0;
  p.sample(100, true, 'Commercial.');
  assert.equal(p.video().volume, 0.7);
  p.reply(0);
  assert.equal(p.video().currentTime, 0);
  p.video().currentTime = 7;
  p.sample(7000, true, 'Commercial.');
  for (const msg of p.history.slice(1)) {
    assert.equal(msg.ad, true);
    assert.deepEqual(msg.data, { revision: 1, time: 12, duration: 120, playing: false,
      cues: [], rate: 2, videoId: 'FTdemo_0001' });
  }
  p.replace();
  p.sample(8100, false, 'After the break.');
  assert.equal(p.last().ad, true);
  p.sample(250, false, 'After the break.');
  assert.equal(p.last().data?.cues[0]?.text, 'After the break.');
  assert.equal(p.last().data?.revision, 2);
  assert.equal(p.video().playbackRate, 2);
  assert.equal(p.video().volume, 0.7);
  p.reply(0);
  assert.equal(p.video().currentTime, 12);
});

test('a pre-roll sends no media clock and navigating during an ad ends the session', () => {
  const p = scene(true);
  assert.deepEqual(p.last(), { type: 'break' });
  p.sample(4000, true, 'Commercial.');
  assert.ok(p.history.every(m => m.type === 'break' && !m.data));
  p.sample(100, false, 'Main.');
  p.sample(250, false, 'Main.');
  assert.equal(p.last().data?.cues[0]?.text, 'Main.');
  p.sample(8000, true, 'Commercial.');
  p.location.href = 'https://www.youtube.com/watch?v=FTdemo_0002';
  p.sample(250, false, 'A different video.');
  assert.equal(p.last().type, 'end');
  const count = p.history.length;
  p.sample(250, false, 'A different video.');
  assert.equal(p.history.length, count);
});

test('successive seeks cancel stale captions and replies without moving the player', () => {
  const p = scene();
  p.mix();
  for (const t of [90, 40, 15]) {
    const v = p.video();
    v.currentTime = t;
    v.seeking = true;
    v.dispatchEvent(new Event('seeking'));
    assert.equal(v.volume, 0.7);
    assert.equal(p.last().data?.playing, false);
    p.reply(0);
    assert.equal(v.currentTime, t);
    v.seeking = false;
    v.dispatchEvent(new Event('seeked'));
    assert.deepEqual(p.last().data?.cues, []);
  }
  p.sample(100, false, 'New position.');
  assert.equal(p.last().data?.revision, 3);
  assert.equal(p.last().data?.cues[0]?.text, 'New position.');
});

test('a seek during a slow request coalesces into one fresh reading and never sends the intervening cues', async () => {
  const tab = { id: 7, active: true, url: 'https://www.youtube.com/watch?v=FTdemo_0001' } as chrome.tabs.Tab;
  const messages: { type: string }[] = [], calls: LiveMessage[] = [];
  const port = { onMessage: signal(), onDisconnect: signal(), disconnect() {},
    postMessage(m: { type: string }) { messages.push(m); } };
  const worker = buildSync({ entryPoints: ['extension/src/live-controller.ts'], format: 'iife',
    globalName: 'controller', bundle: true, write: false }).outputFiles[0]!.text;
  const Controller: typeof LiveController = runInNewContext(worker + '\ncontroller.LiveController', {
    URL, crypto, setInterval, clearInterval, TextEncoder, TextDecoder,
    chrome: {
      scripting: { executeScript: async () => [{ documentId: 'document' }] },
      tabs: { get: async () => tab, connect: () => port },
      action: { setBadgeText: async () => {} }
    }
  });
  let release!: () => void;
  const gate = new Promise<void>(resolve => { release = resolve; });
  const controller = new Controller(async m => {
    calls.push(m);
    if (calls.length === 1) await gate;
    return { waiting: false };
  });
  const send = (revision: number, time: number) => port.onMessage.send({ type: 'sample', data: {
    revision, time, rate: 2, duration: 120, playing: true,
    cues: [{ start: time, end: time + 1, text: 'Current.' }]
  } });
  try {
    const state = await controller.start(tab, { ...defaults, token: 'test' }, false);
    port.onMessage.send({ type: 'break' });
    assert.equal(state.phase, 'ad');
    assert.equal(calls.length, 0);
    send(1, 10);
    send(2, 40);
    send(3, 85);
    assert.equal(calls.length, 1);
    release();
    await new Promise(resolve => setImmediate(resolve));
    assert.deepEqual(messages.map(m => m.type), ['begin', 'reply', 'resample']);
    assert.equal(calls.length, 1);
    send(4, 60);
    await new Promise(resolve => setImmediate(resolve));
    assert.deepEqual(calls.map(m => m.time), [10, 60]);
  } finally {
    release();
    await controller.stop(7);
  }
  assert.equal(calls.at(-1)?.action, 'stop');
});
