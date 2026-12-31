import type { DubCue } from '../../shared/local-player.ts';

export const maxSubtitleBytes = 4 * 1024 * 1024;

function seconds(stamp: string) {
  const parts = /^(?:(\d{1,2}):)?([0-5]\d):([0-5]\d)[.,](\d{3})$/.exec(stamp);
  if (!parts) throw new Error('SUBTITLES');
  return Number(parts[1] ?? 0) * 3600 + Number(parts[2]) * 60 + Number(parts[3]) + Number(parts[4]) / 1000;
}

// Accept a bounded UTF-8 subset of SRT/WebVTT. No HTML parser, resources,
// embedded styles, scripts, remote tracks, scrolling transcript or URL input.
export function parseSubtitles(input: string, duration: number): DubCue[] {
  if (input.length > maxSubtitleBytes || input.includes('\0') || !Number.isFinite(duration)
      || duration <= 0 || duration > 86_400) throw new Error('SUBTITLES');
  const cues: DubCue[] = [];
  const entities: Record<string, string> = { amp: '&', lt: '<', gt: '>', nbsp: ' ', quot: '"', apos: "'" };
  for (const block of input.replace(/\r\n?/g, '\n').trim().split(/\n(?:[ \t]*\n)+/)) {
    const lines = block.split('\n');
    if (/^(?:WEBVTT|NOTE|STYLE|REGION)(?:\s|$)/.test(lines[0]!)) continue;
    const i = lines[0]?.includes('-->') ? 0 : 1;
    const timing = /^(\S+)[ \t]+-->[ \t]+(\S+)(?:[ \t].*)?$/.exec(lines[i]?.trim() ?? '');
    if (!timing) throw new Error('SUBTITLES');
    const start = seconds(timing[1]!);
    const end = Math.min(duration, seconds(timing[2]!));
    if (start >= duration) continue;
    const text = lines.slice(i + 1).join(' ').replace(/<[^<>\n]{1,512}>/g, '')
      .replace(/&(amp|lt|gt|nbsp|quot|apos);/g, (_, name: string) => entities[name]!)
      .replace(/\s+/g, ' ').trim();
    if (!text) continue;
    const previous = cues.at(-1);
    if (end <= start || previous && start < previous.start || text.length > 700) throw new Error('SUBTITLES');
    if (previous && previous.start === start) {
      previous.end = Math.max(previous.end, end);
      previous.text += ' ' + text;
      if (previous.text.length > 700) throw new Error('SUBTITLES');
    } else {
      if (previous) previous.end = Math.min(previous.end, start);
      cues.push({ start, end, text });
    }
    if (cues.length > 30_000) throw new Error('SUBTITLES');
  }
  if (!cues.length) throw new Error('SUBTITLES');
  return cues;
}

// Overlaps were clipped at the next start. Include the trailing fraction
// of a second as the clock crosses a boundary for watched-line accounting.
export function subtitleWindow(cues: readonly DubCue[], time: number): DubCue[] {
  let from = 0, to = cues.length;
  while (from < to) {
    const i = (from + to) >>> 1;
    if (cues[i]!.end <= time - 0.25) from = i + 1;
    else to = i;
  }
  return cues.slice(from, from + 20).filter(c => c.start < time + 45 && c.end > time - 0.25);
}

// Only compute this when the user wants persistence. The Mac receives a
// fingerprint, never the selected media, filename, path or file handle.
export async function noteKey(media: Blob, subtitles: ArrayBuffer, duration: number) {
  const size = 65536;
  const sample = new Blob([`v1:${media.size}:${Math.round(duration * 1000)}:`,
    media.slice(0, size), media.slice(Math.max(size, media.size - size)), subtitles]);
  const digest = await crypto.subtle.digest('SHA-256', await sample.arrayBuffer());
  return [...new Uint8Array(digest)].map(v => v.toString(16).padStart(2, '0')).join('');
}
