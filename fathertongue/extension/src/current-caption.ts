import type { DubCue } from '../../shared/local-player.ts';

// Chrome exposes only the active subset here. Never enable a disabled track,
// inspect its full cue list or follow a URL embedded in subtitle markup.
export function showingTrack(video: HTMLVideoElement) {
  return Array.from(video.textTracks).find(t => t.mode === 'showing' &&
    (t.kind === 'subtitles' || t.kind === 'captions'));
}

export function activeCue(track: TextTrack, time: number, duration: number): DubCue | undefined {
  const active = track.activeCues;
  if (!active) return;
  for (let i = active.length - 1; i >= 0; i--) {
    const item = active[i];
    if (!(item instanceof VTTCue) || !(item.startTime <= time && time < item.endTime)) continue;
    const text = (item.getCueAsHTML().textContent || '').replace(/\s+/gu, ' ').trim();
    if (text && text.length <= 700) return { start: Math.max(0, item.startTime), end: Math.min(duration, item.endTime), text };
  }
}

// Auto captions often keep the last line and append a few more words. Retain
// one display only, and speak only a suffix that is still on the screen.
export function newWords(previous: string, display: string) {
  if (!previous || !display) return display;
  if (previous === display || previous.endsWith(' ' + display)) return '';
  if (display.startsWith(previous + ' ')) return display.slice(previous.length + 1);
  const words = display.split(' ');
  for (let i = words.length - 1; i > 0; i--) {
    const prefix = words.slice(0, i).join(' ');
    if (previous.endsWith(' ' + prefix) && (i > 1 || prefix.length >= 4)) return words.slice(i).join(' ');
  }
  // Scripts without spaces can roll by a few characters.
  for (let n = Math.min(display.length - 1, previous.length); n >= 3; n--) {
    const prefix = display.slice(0, n);
    if (/[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Thai}]/u.test(prefix) &&
        previous.endsWith(prefix)) return display.slice(n).trim();
  }
  return display;
}

export class DisplayedCaption {
  private last = '';
  private display = '';
  private observed = 0;
  private changed = 0;
  private current?: DubCue;
  private stale = '';

  reset(stale = '') {
    this.last = this.display = '';
    this.current = undefined;
    this.stale = stale;
  }

  // YouTube's drawn captions have no public timestamps. Measure from the
  // player clock, not wall time. A short settling window joins rolling words.
  sample(display: string, time: number, duration: number): DubCue | undefined {
    if (!display || display.length > 700) { this.reset(); return; }
    if (display === this.stale) return;
    this.stale = '';
    if (this.display !== display) {
      if (!this.display || this.last === this.display) this.observed = time;
      this.display = display;
      this.changed = time;
      this.current = undefined;
    }
    if (display !== this.last && (time - this.changed >= 0.20 || time - this.observed >= 1.6 ||
        /[.!?…。！？]$/u.test(display))) {
      const text = newWords(this.last, display);
      this.last = display;
      const start = Math.min(time, this.observed);
      if (text) this.current = { start, end: Math.min(duration, start + 4), text };
    }
    return this.current && this.current.start <= time && time < this.current.end ? this.current : undefined;
  }
}

// A YouTube roll-up can briefly show three lines during the transition.
// The penultimate line is complete. The last one is still being written.
// A quiet or final line can also be spoken while it remains on screen.
export class RollingCaption {
  private head = '';
  private draft = '';
  private spokenDraft = '';
  private changed = 0;
  private current?: DubCue;
  private stale = '';

  reset(stale = '') {
    this.head = this.draft = this.spokenDraft = '';
    this.current = undefined;
    this.stale = stale;
  }

  sample(lines: string[], time: number, duration: number, rate = 1): DubCue | undefined {
    const display = lines.join('\n');
    if (!display || display.length > 700) { this.reset(); return; }
    if (display === this.stale) return;
    this.stale = '';
    const head = lines.at(-2) ?? '', draft = lines.at(-1)!;
    let text = '';
    if (head !== this.head) {
      text = newWords(this.spokenDraft, head);
      this.spokenDraft = '';
      this.head = head;
      this.changed = time;
    }
    if (draft !== this.draft) {
      this.draft = draft;
      this.changed = time;
    }
    // At high playback rates the player can batch several words into
    // one paint. Don't infer silence from a short gap between paints.
    const settled = time - this.changed >= Math.max(1, rate) * (/[.!?…。！？]$/u.test(draft) ? 0.35 : 1.6);
    if (!text && draft !== this.spokenDraft && (settled || duration - time < 0.6)) {
      text = newWords(this.spokenDraft, draft);
      this.spokenDraft = draft;
    }
    if (text && time < duration) this.current = { start: time, end: Math.min(time + 4, duration), text };
    const cue = this.current;
    if (cue && cue.start <= time && time < cue.end && lines.some(line => line.includes(cue.text))) return cue;
  }
}

// The media element may be emptied before the player displays its ad
// marker. Only a confirmed break can authorize a source replacement.
export class YouTubeBreak {
  private began?: number;
  private lastAd?: number;
  private stableSince?: number;
  get holding() { return this.began !== undefined; }

  step(now: number, ad: boolean, changed: boolean, ready: boolean) {
    if (!ad && !changed && !this.holding) return 'content';
    this.began ??= now;
    if (now - this.began > 600_000) return 'end';
    if (ad) this.lastAd = now;
    if (this.lastAd === undefined) return now - this.began <= 2200 ? 'hold' : 'end';
    if (now - this.lastAd > 15_000) return 'end';
    if (ad || !ready) {
      this.stableSince = undefined;
      return 'hold';
    }
    // Keep ad metadata and the retiring video node out of the next sample.
    this.stableSince ??= now;
    if (now - this.stableSince < 200) return 'hold';
    this.began = this.lastAd = this.stableSince = undefined;
    return 'resume';
  }
}
