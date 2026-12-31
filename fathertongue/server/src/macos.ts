import { execFile } from 'node:child_process';
import { constants, accessSync } from 'node:fs';
import { homedir } from 'node:os';
import { z } from 'zod';
import { AppError } from '../../shared/protocol.ts';
import type { JobInput } from '../../shared/protocol.ts';
import { inlineOrder, inlineParts } from '../../shared/inline.ts';

const Part = z.strictObject({ id: z.number().int().nonnegative(), text: z.string().max(32_000) });
const Reply = z.strictObject({ ready: z.boolean().optional(), segments: z.array(z.array(Part)).max(8).optional(), error: z.enum(['MACOS_LANGUAGE_NOT_INSTALLED', 'MACOS_TRANSLATION_FAILED']).optional() });

export class MacOSTranslator {
  private lastStatus?: { until: number; ready: Promise<boolean> };
  constructor(private readonly executable: string) {}

  ready() {
    if (process.platform !== 'darwin') return false;
    try { accessSync(this.executable, constants.X_OK); return true; }
    catch { return false; }
  }

  available() {
    if (!this.ready()) return Promise.resolve(false);
    if (!this.lastStatus || this.lastStatus.until <= Date.now()) {
      const ready = this.run({ target: 'ja' }, AbortSignal.timeout(4_000)).then(reply => reply.ready === true, () => false);
      this.lastStatus = { until: Date.now() + 15_000, ready };
    }
    return this.lastStatus.ready;
  }

  private run(input: object, signal: AbortSignal) {
    signal.throwIfAborted();
    return new Promise<z.infer<typeof Reply>>((resolve, reject) => {
      const child = execFile(this.executable, [], { signal, maxBuffer: 512 * 1024, env: { HOME: homedir(), PATH: '/usr/bin:/bin' } }, (error, stdout) => {
        if (error) { reject(new AppError('MACOS_TRANSLATION_FAILED', 503, true)); return; }
        try { resolve(Reply.parse(JSON.parse(stdout))); }
        catch { reject(new AppError('MACOS_TRANSLATION_FAILED', 503, true)); }
      });
      child.stdin?.on('error', () => child.kill());
      child.stdin?.end(JSON.stringify(input));
    });
  }

  async translate(input: JobInput, signal: AbortSignal) {
    const segments = input.segments.map(segment => {
      const ids = inlineOrder(segment.text);
      const parts = inlineParts(segment.text, segment.text);
      if (!parts || ids.some((id, index) => id !== index)) throw new AppError('INVALID_REQUEST');
      return { parts: parts.map((text, id) => ({ id, text })), tagged: ids.length > 0, sourceLanguage: segment.sourceLanguage, pinnedParts: segment.pinnedParts };
    });
    const reply = await this.run({ target: input.targetLanguage, segments: segments.map(({ parts, sourceLanguage, pinnedParts }) => ({ parts, sourceLanguage, pinnedParts })) }, signal);
    if (reply.error) throw new AppError(reply.error, 503, true);
    if (reply.segments?.length !== segments.length) throw new AppError('OUTPUT_INVALID');
    const translations = reply.segments.map((output, i) => {
      const { parts, tagged } = segments[i]!;
      if (output.length !== parts.length || new Set(output.map(part => part.id)).size !== parts.length || output.some(part => !parts[part.id] || /<\/?ft\d+>/.test(part.text) || ['[code]', '[math]'].includes(parts[part.id]!.text) && part.text !== parts[part.id]!.text)) throw new AppError('OUTPUT_INVALID');
      const text = tagged ? output.map(p => `<ft${p.id}>${p.text}</ft${p.id}>`).join('') : output[0]!.text;
      if (!text.trim() || text.length > 32_000) throw new AppError('OUTPUT_INVALID');
      return { id: input.segments[i]!.id, text };
    });
    return { valid: true, translations, cost: 0n, inputTokens: 0, outputTokens: 0 };
  }
}
