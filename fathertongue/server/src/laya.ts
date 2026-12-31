import { spawn } from 'node:child_process';
import { existsSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { createInterface } from 'node:readline';
import { AppError, isLocalModel, LAYA_PLAN_PREFIX, MACOS_MODEL, PLAMO_DEFAULT } from '../../shared/protocol.ts';
import type { JobInput } from '../../shared/protocol.ts';
import type { Translator, TranslationResponse } from './openai.ts';

const root = join(homedir(), 'Library/Application Support/fathertongue/Laya Multilingual');
const python = join(root, 'runtime/bin/python');
const worker = process.env.FATHERTONGUE_LAYA_WORKER ?? '/Applications/fathertongue.app/Contents/Resources/laya-worker.py';
export type Tier = 'everyday' | 'general' | 'specialist';

// Jobs serializes requests. Keep only the classifier in memory between pages.
export class Laya {
  private active?: ReturnType<typeof this.start>;
  private idle?: NodeJS.Timeout;

  ready() {
    return [worker, python, join(root, '.ready'), join(root, 'model/model.safetensors'),
      join(root, 'model/tokenizer/tokenizer.json')].every(existsSync);
  }
  private start() {
    const child = spawn('/usr/bin/sandbox-exec', ['-p', '(version 1) (allow default) (deny network*)',
      python, '-I', '-B', '-u', worker, join(root, 'model')], {
      stdio: ['pipe', 'pipe', 'ignore'],
      env: { HOME: homedir(), PATH: '/usr/bin:/bin', HF_HUB_OFFLINE: '1', HF_HUB_DISABLE_TELEMETRY: '1' }
    });
    const lines = createInterface({ input: child.stdout, terminal: false });
    child.on('error', () => child.kill());
    child.stdin.on('error', () => child.kill());
    child.once('close', () => {
      if (this.active?.child === child) this.active = undefined;
      lines.close();
    });
    return { child, lines };
  }
  close() {
    clearTimeout(this.idle);
    this.active?.child.kill();
    this.active = undefined;
  }
  async classify(text: string, signal: AbortSignal): Promise<Tier> {
    signal.throwIfAborted();
    clearTimeout(this.idle);
    const { child, lines } = this.active ??= this.start();
    const timeout = AbortSignal.any([signal, AbortSignal.timeout(10_000)]);
    try {
      return await new Promise<Tier>((resolve, reject) => {
        const cleanup = () => {
          timeout.removeEventListener('abort', fail);
          lines.off('line', reply);
          child.off('close', fail);
        };
        const fail = () => {
          cleanup();
          this.close();
          reject(new AppError('LAYA_NOT_READY', 503, true));
        };
        const reply = (line: string) => {
          cleanup();
          try {
            const tier = JSON.parse(line)?.text;
            if (tier === 'everyday' || tier === 'general' || tier === 'specialist') return resolve(tier);
          } catch { /* Stop the classifier on a malformed reply. */ }
          fail();
        };
        timeout.addEventListener('abort', fail, { once: true });
        child.once('close', fail);
        lines.once('line', reply);
        child.stdin.write(JSON.stringify({ text: text.slice(0, 1200) }) + '\n');
      });
    } finally {
      this.idle = setTimeout(() => this.close(), 180_000).unref();
    }
  }
}

export async function routePage(input: JobInput, signal: AbortSignal, laya: Pick<Laya, 'classify'>,
  apple: Pick<Translator, 'translate'>, plamo: Pick<Translator, 'ready' | 'translate'>, plan?: Translator): Promise<TranslationResponse> {
  const remote = input.model.startsWith(LAYA_PLAN_PREFIX) ? input.model.slice(LAYA_PLAN_PREFIX.length) : '';
  if (remote && isLocalModel(remote)) throw new AppError('MODEL_UNAVAILABLE', 400, true);
  if (remote && plan?.mode !== 'chatgpt') throw new AppError('PLAN_UNSUPPORTED', 400, true);
  const groups = new Map<string, JobInput['segments']>();
  for (const segment of input.segments) {
    const text = segment.text.replace(/<\/?ft\d+>/g, ' ').trim();
    const tier = text ? await laya.classify(text, signal) : 'everyday';
    const english = segment.sourceLanguage ? /^en(-|$)/i.test(segment.sourceLanguage)
      : /\b(the|is|on|to|for|and|are|we|this|in|of|was|with|that|it|an|from)\b/i.test(text);
    let model: string = MACOS_MODEL;
    if (remote && tier === 'specialist') model = remote;
    else if (tier !== 'everyday' && english && input.targetLanguage === 'ja' && !segment.pinnedParts?.length) {
      const preferred = tier === 'specialist' ? 'plamo-3-translate-2b-local' : PLAMO_DEFAULT;
      if (plamo.ready(preferred)) model = preferred;
      else if (plamo.ready(PLAMO_DEFAULT)) model = PLAMO_DEFAULT;
    }
    const group = groups.get(model) ?? [];
    group.push(segment);
    groups.set(model, group);
  }
  const output = new Map<string, string>();
  let inputTokens = 0, outputTokens = 0;
  // Submit at most one plan request, after all local work has succeeded.
  for (const [model, segments] of [...groups].sort(([a], [b]) => Number(a === remote) - Number(b === remote))) {
    signal.throwIfAborted();
    const provider = model === remote ? plan! : model === MACOS_MODEL ? apple : plamo;
    const result = await provider.translate({ ...input, model, segments }, signal);
    if (!result.valid || result.translations?.length !== segments.length) throw new AppError('OUTPUT_INVALID');
    for (const { id, text } of result.translations) output.set(id, text);
    inputTokens += result.inputTokens;
    outputTokens += result.outputTokens;
  }
  const translations = input.segments.map(({ id }) => ({ id, text: output.get(id)! }));
  if (translations.some(t => !t.text)) throw new AppError('OUTPUT_INVALID');
  return { valid: true, translations, cost: 0n, inputTokens, outputTokens };
}
