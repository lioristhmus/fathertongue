import { z } from 'zod';

// This interface is private to the extension's file player. Do not accept
// service IDs, URLs, file paths, media bytes or an audio-capture command.
const time = z.number().min(0).max(86_400);
const Cue = z.strictObject({
  start: time, end: time, text: z.string().min(1).max(700)
}).refine(c => c.end > c.start && !!c.text.trim());
const session = z.uuid();
const revision = z.number().int().nonnegative();
const stop = z.strictObject({ action: z.literal('stop'), session, time: time.optional(), revision: revision.optional() });
export const DubMessage = z.discriminatedUnion('action', [
  z.strictObject({
    action: z.literal('localFile'), authorized: z.literal(true),
    session, revision, time, playing: z.boolean(), rate: z.number().min(0.1).max(4),
    duration: z.number().positive().max(86_400),
    saveNotes: z.boolean(),
    fileKey: z.string().regex(/^[0-9a-f]{64}$/).optional(),
    noteName: z.string().max(96).regex(/^[^\p{Cc}/\\]*$/u).optional(),
    cues: z.array(Cue).max(20)
  }),
  stop
]).refine(m => m.action === 'stop' || (
  (m.saveNotes ? !!m.fileKey : m.fileKey === undefined && m.noteName === undefined) &&
  m.time <= m.duration && m.cues.every((cue, i) => cue.end <= m.duration &&
    (i === 0 || m.cues[i-1]!.start < cue.start) &&
    cue.end > m.time - 0.25 && cue.start < m.time + 45)
));
// Deliberately separate from the file protocol. A page can never submit a
// file window. At most one current utterance, no backlog, even at 2x.
export const LiveMessage = z.discriminatedUnion('action', [
  z.strictObject({
    action: z.literal('visibleCaption'), service: z.enum(['youtube', 'x']),
    session, revision, time, playing: z.boolean(), rate: z.number().min(0.1).max(4),
    duration: z.number().positive().max(86_400), cues: z.array(Cue).max(1),
    saveNotes: z.boolean(), videoId: z.string().optional(),
    mediaIndex: z.number().int().min(1).max(4).optional(),
    noteName: z.string().max(120).regex(/^[^\p{Cc}]*$/u).optional()
  }), stop
]).refine(m => m.action === 'stop' || (
  m.time <= m.duration && m.cues.every(c => m.playing && c.start <= m.time && m.time < c.end && c.end <= m.duration) &&
  (!m.saveNotes ? m.videoId === undefined && m.mediaIndex === undefined && m.noteName === undefined
    : m.service === 'youtube' ? !!m.videoId && /^[A-Za-z0-9_-]{11}$/.test(m.videoId) && m.mediaIndex === undefined
    : !!m.videoId && /^[0-9]{1,22}$/.test(m.videoId) && m.mediaIndex !== undefined && m.noteName === undefined)
));
export type LiveMessage = z.infer<typeof LiveMessage>;
export type DubMessage = z.infer<typeof DubMessage>;
export type DubCue = z.infer<typeof Cue>;
export type DubStatus = {
  saving?: boolean; seekTime?: number; translationCached?: boolean; waiting: boolean;
  start?: number; voiceMode?: 'system' | 'supertonic'; originalVolume?: number;
};
