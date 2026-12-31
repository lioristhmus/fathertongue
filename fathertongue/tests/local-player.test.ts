import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { DisplayedCaption, RollingCaption, YouTubeBreak, newWords } from '../extension/src/current-caption.ts';
import { DubMessage, LiveMessage } from '../shared/local-player.ts';
import { noteKey, parseSubtitles, subtitleWindow, maxSubtitleBytes } from '../extension/src/subtitles.ts';

const cue = { start: 1, end: 4, text: 'A test.' };
const sample = { action: 'localFile', authorized: true, saveNotes: false, session: crypto.randomUUID(),
  time: 1, revision: 0, rate: 2, playing: true, duration: 120, cues: [cue] };
const fileKey = '4'.repeat(64);

test('the file player stays isolated and no site content script is installed by default', async () => {
  const manifest = JSON.parse(await readFile('extension/manifest.json', 'utf8'));
  assert.equal(manifest.content_scripts, undefined);
  assert.equal(manifest.web_accessible_resources, undefined);
  assert.deepEqual(manifest.host_permissions, ['http://127.0.0.1:49321/*']);
  assert.match(manifest.content_security_policy.extension_pages, /media-src blob:/);
  const player = await readFile('extension/player.html', 'utf8');
  assert.match(player, /connect-src 'none'/);
  assert.doesNotMatch(player, /<track|<iframe|autoplay| checked\b/i);
});

test('only local subtitle sessions with explicit authority and explicit storage choice', () => {
  assert.ok(DubMessage.safeParse(sample).success);
  assert.ok(DubMessage.safeParse({ ...sample, fileKey, saveNotes: true, noteName: '音声テスト' }).success);
  assert.ok(DubMessage.safeParse({ action: 'stop', session: sample.session }).success);
  for (const change of [
    { action: 'audioStart' }, { action: 'audioPing' }, { action: 'sample' }, { videoId: 'FTdemo_0001' },
    { postId: '234' }, { videoTitle: 'post' }, { url: 'https://example.org' }, { pid: 23 }, { audio: '123' },
    { noteName: 'name' }, { fileKey }, { saveNotes: true }, { saveNotes: undefined }, { authorized: false },
    { authorized: undefined }, { saveNotes: true, fileKey: '../x' }, { saveNotes: true, fileKey, noteName: '/test' },
    { cues: [{ ...cue, text: ' ' }] }, { cues: [cue, cue] }, { cues: [{ ...cue, start: 50, end: 51 }] },
    { time: 121 }, { time: 20 }, { rate: 5 }, { cues: [{ ...cue, end: 121 }] }
  ]) assert.equal(DubMessage.safeParse({ ...sample, ...change }).success, false, JSON.stringify(change));
});

test('UTF-8 SRT, multibyte text, CRLF, tags, duplicate timestamps and overlaps', () => {
  const rows = parseSubtitles('\ufeff1\r\n00:00:00,000 --> 00:00:03,000\r\n<i>朝</i>\r\nです。\r\n\r\n2\r\n00:00:00,000 --> 00:00:02,000\r\nمرحبا\r\n\r\n3\r\n00:00:02,000 --> 00:00:04,000\r\nHi', 3);
  assert.deepEqual(rows, [{ start: 0, end: 2, text: '朝 です。 مرحبا' }, { start: 2, end: 3, text: 'Hi' }]);
});
test('WebVTT ignores styles and comments. Subtitle text never becomes HTML', () => {
  const text = 'WEBVTT\n\nNOTE skip\n\nSTYLE\n::cue{color:red}\n\nid\n00:01.000 --> 00:04.000 align:start\n<v A>one &amp; two<img src="x"></v>';
  assert.deepEqual(parseSubtitles(text, 90), [{ start: 1, end: 4, text: 'one & two' }]);
});
test('invalid, oversized, empty and out-of-range subtitle data are rejected', () => {
  for (const input of ['WEBVTT', 'https://example.org', 'x'.repeat(maxSubtitleBytes+1), '00:02.000 --> 00:01.000\nx',
    '00:00.000 --> 00:02.000\n' + 'a'.repeat(701), '00:01.000 --> 00:02.000\nx\0', '00:61.000 --> 01:02.000\nx',
    '01:01.000 --> 01:02.000\nx', '00:02.000 --> 00:04.000\nx\n\n00:01.000 --> 00:03.000\ny']) {
    assert.throws(() => parseSubtitles(input, 60), /SUBTITLES/);
  }
});
test('bounded lookahead follows jumps in both directions at double speed', () => {
  const cues = Array.from({ length: 201 }, (_, i) => ({ ...cue, start: i * 2, end: i * 2 + 1 }));
  for (const time of [1, 230, 400, 2, 124]) {
    const window = subtitleWindow(cues, time);
    assert.ok(window.length <= 20);
    assert.equal(window[0]!.start, Math.floor(time / 2) * 2);
    assert.ok(DubMessage.safeParse({ ...sample, time, duration: 401, cues: window }).success);
  }
});
test('notebooks distinguish changed subtitles and media without using paths or names', async () => {
  const key = (name: string, content: string, text: string) => noteKey(new File([content], name), new TextEncoder().encode(text).buffer, 45);
  const id = await key('first.mp4', 'media', '字幕');
  assert.match(id, /^[a-f0-9]{64}$/);
  assert.equal(id, await key('second.mp4', 'media', '字幕'));
  assert.notEqual(id, await key('first.mp4', 'medib', '字幕'));
  assert.notEqual(id, await key('first.mp4', 'media', 'other'));
});

test('a new timed cue cannot carry acquisition settings, paths or service IDs', () => {
  for (const extra of [{ url: 'https://example.org' }, { postId: '123' }, { path: 'private.vtt' }]) {
    assert.equal(DubMessage.safeParse({ ...sample, cues: [{ ...cue, ...extra }] }).success, false);
  }
  for (const change of [{ authorized: false }, { fileKey }, { saveNotes: true }, { postId: '123' }]) {
    assert.equal(DubMessage.safeParse({ action: 'stop', session: sample.session, ...change }).success, false);
  }
  assert.throws(() => parseSubtitles('WEBVTT\n\n00:00.000 --> 00:03.200\nHi!', 86_401), /SUBTITLES/);
});

test('live dubbing accepts only the current cue and cannot attach identity without consent', () => {
  const live = { action: 'visibleCaption', service: 'youtube', session: crypto.randomUUID(), revision: 1,
    time: 1, rate: 2, duration: 120, playing: true, saveNotes: false, cues: [cue] };
  const youtube = { ...live, videoId: 'FTdemo_0001', noteName: '動画', saveNotes: true };
  const x = { ...live, service: 'x', videoId: '1234', mediaIndex: 1, saveNotes: true };
  for (const value of [live, youtube, x, { ...live, playing: false, cues: [] }]) {
    assert.ok(LiveMessage.safeParse(value).success);
    assert.equal(DubMessage.safeParse(value).success, false);
  }
  for (const bad of [sample, { ...x, mediaIndex: 5 }, { ...x, videoId: 'post' }, { ...x, noteName: 'private' },
      { ...youtube, mediaIndex: 1 }, { ...youtube, saveNotes: false }, { ...youtube, videoId: 'example' },
      ...[{ videoId: 'FTdemo_0001' }, { mediaIndex: 1 }, { noteName: 'private' }, { saveNotes: true },
        { saveNotes: undefined }, { fileKey }, { url: 'https://example.org' }, { playing: false },
        { cues: [cue, cue] }, { time: 0.99 }, { time: 4 }, { duration: 2 }, { service: 'other' },
        { cues: [{ ...cue, text: 'x'.repeat(701) }] }].map(change => ({ ...live, ...change }))]) {
    assert.equal(LiveMessage.safeParse(bad).success, false, JSON.stringify(bad));
  }
});

test('rolling captions suppress repeats and stale text on a seek, without pre-reading', () => {
  const d = new DisplayedCaption();
  assert.equal(d.sample('Hello', 1, 30), undefined);
  assert.equal(d.sample('Hello there.', 1.2, 30)?.text, 'Hello there.');
  assert.equal(d.sample('Hello there. Welcome.', 1.8, 30)?.text, 'Welcome.');
  d.reset('Hello there. Welcome.');
  assert.equal(d.sample('Hello there. Welcome.', 25, 30), undefined);
  assert.equal(d.sample('After seek.', 25.1, 30)?.text, 'After seek.');
  assert.equal(d.sample('', 26, 30), undefined);
  assert.equal(newWords('First line next line', 'next line more'), 'more');
  assert.equal(newWords('今日は良い天気', '良い天気ですね'), 'ですね');
  assert.equal(newWords('واحد اثنان', 'واحد اثنان ثلاثة'), 'ثلاثة');
  assert.equal(newWords('오늘은', '오늘은 흐려요'), '흐려요');
});

test('caption observer has no network, background track, download or transcript acquisition path', async () => {
  const sources = await Promise.all(['captions','current-caption'].map(name => readFile('extension/src/' + name + '.ts', 'utf8')));
  assert.doesNotMatch(sources.join('\n'), /fetch\(|XMLHttpRequest|\.cues\b|\.mode\s*=(?!=)|\.click\(|\.play\(|\.pause\(|\.playbackRate\s*=(?!=)|\.captureStream\(|\.innerHTML|\.outerHTML/);
});

test('a roll-up speaks each complete line once across a three-line paint', () => {
  const r = new RollingCaption();
  assert.equal(r.sample(['We'], 1, 90), undefined);
  assert.equal(r.sample(['We have arrived'], 1.3, 90), undefined);
  const cue = r.sample(['We have arrived', 'at'], 1.5, 90);
  assert.equal(cue?.text, 'We have arrived');
  assert.deepEqual(r.sample(['We have arrived', 'at the station'], 1.7, 90), cue);
  const second = r.sample(['We have arrived', 'at the station', 'now'], 2, 90);
  assert.equal(second?.text, 'at the station');
  assert.deepEqual(r.sample(['at the station', 'now'], 2.1, 90), second);
  assert.equal(r.sample(['at the station', 'now.'], 2.2, 90)?.text, 'at the station');
  assert.equal(r.sample(['at the station', 'now.'], 2.7, 90)?.text, 'now.');
  assert.equal(r.sample(['now.', 'Hello'], 2.9, 90)?.start, 2.7);
  r.reset('now.\nHello');
  assert.equal(r.sample(['now.', 'Hello'], 30, 90), undefined);
  assert.equal(r.sample(['では次に', '進みます。'], 30.1, 90)?.text, 'では次に');
  assert.equal(r.sample([], 30.2, 90), undefined);
});

test('fast roll-ups wait across slow paints and never speak hidden or unbounded text', () => {
  const r = new RollingCaption();
  assert.equal(r.sample(['A complete line', 'waiting'], 1, 30, 2)?.text, 'A complete line');
  assert.equal(r.sample(['A complete line', 'waiting'], 3.5, 30, 2)?.text, 'A complete line');
  assert.equal(r.sample(['waiting here now', 'OK'], 3.6, 30, 2)?.text, 'waiting here now');
  assert.equal(r.sample(['x'.repeat(701)], 12, 30), undefined);
  assert.equal(r.sample(['Fin'], 29.6, 30)?.end, 30);
  assert.equal(r.sample(['Fin'], 30, 30), undefined);
});

test('a pre-roll needs ready content and a stable ad-free interval', () => {
  const b = new YouTubeBreak();
  assert.equal(b.step(0, true, false, true), 'hold');
  assert.equal(b.step(15000, true, true, false), 'hold');
  assert.equal(b.step(15100, false, true, true), 'hold');
  assert.equal(b.step(15200, true, true, true), 'hold'); // second ad
  assert.equal(b.step(15300, false, true, false), 'hold');
  assert.equal(b.step(16000, false, true, true), 'hold');
  assert.equal(b.step(16200, false, true, true), 'resume');
  assert.equal(b.holding, false);
  assert.equal(b.step(16250, false, false, true), 'content');
});

test('only a confirmed mid-roll can replace the source of a session', () => {
  const b = new YouTubeBreak();
  assert.equal(b.step(0, false, false, true), 'content');
  assert.equal(b.step(1, false, true, false), 'hold'); // emptied before player class changes
  assert.equal(b.step(301, true, true, false), 'hold');
  assert.equal(b.step(3900, false, true, true), 'hold');
  assert.equal(b.step(4100, false, true, false), 'hold'); // old node detached
  assert.equal(b.step(5400, false, true, true), 'hold');
  assert.equal(b.step(5650, false, true, true), 'resume');
  assert.equal(b.step(5700, false, true, false), 'hold');
  assert.equal(b.step(8100, false, true, true), 'end'); // cannot reuse last ad's confirmation
});

test('a missing main video, unknown source or stuck ad times out', () => {
  const b = new YouTubeBreak();
  assert.equal(b.step(0, true, true, false), 'hold');
  assert.equal(b.step(15001, false, true, false), 'end');
  const next = new YouTubeBreak();
  assert.equal(next.step(1, false, true, true), 'hold');
  assert.equal(next.step(3000, false, false, true), 'end');
  const stuck = new YouTubeBreak();
  assert.equal(stuck.step(1, true, true, false), 'hold');
  assert.equal(stuck.step(600002, true, true, false), 'end');
});
