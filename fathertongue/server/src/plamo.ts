import { spawn } from 'node:child_process';
import type { ChildProcessByStdio } from 'node:child_process';
import { existsSync, readFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { createInterface } from 'node:readline';
import type { Readable, Writable } from 'node:stream';
import { z } from 'zod';
import { AppError, PLAMO_DEFAULT, isPlamoModel } from '../../shared/protocol.ts';
import { inlineParts } from '../../shared/inline.ts';
import type { JobInput, PlamoModel } from '../../shared/protocol.ts';
import type { Translator } from './openai.ts';

const support = join(homedir(), 'Library/Application Support/fathertongue');
const snapshots = {
  'plamo-3-translate-0.8b-local': 'models--pfnet--plamo-3-translate-0.8b-MLX-4bit/snapshots/1e4243070fec9e40810240f894b60a86c792fc10',
  'plamo-3-translate-2b-local': 'models--pfnet--plamo-3-translate-2b-MLX-4bit/snapshots/b37bcfc26711a619f4e58abafc77262a8425483c'
} satisfies Record<PlamoModel, string>;
// Match the per-snapshot agreement saved by ModelLicense.swift. This check also
// covers Laya's automatic routes and existing third-party Hugging Face caches.
function approved(model: PlamoModel): boolean {
  const [repo, revision] = snapshots[model].slice('models--'.length).split('/snapshots/');
  try {
    const file = join(support, 'Model Agreements', `${repo}@${revision}.txt`);
    return readFileSync(file, 'utf8') === 'plamo-2026-11-17-v1';
  } catch { return false; }
}
// The old .ready file was empty. Only reuse that installation if every
// weight file's local Hub metadata identifies the reviewed snapshot.
function matchesSnapshot(model: PlamoModel, local: string, files: string[]) {
  const revision = snapshots[model].split('/snapshots/')[1];
  try {
    const value = readFileSync(join(local, '.ready'), 'utf8');
    if (value) return value === revision;
    return files.every(file => readFileSync(join(local, '.cache/huggingface/download',
      file + '.metadata'), 'utf8').split(/\r?\n/, 1)[0] === revision);
  } catch { return false; }
}
// Resolve on demand so a model installed from the Mac catalog is immediately available.
function resources(model: PlamoModel) {
  if (!approved(model)) return undefined;
  const local = join(support, 'Translation Models', model === PLAMO_DEFAULT ? 'plamo08' : 'plamo2');
  const gemma = join(support, 'TranslateGemma 4B');
  const files = model === PLAMO_DEFAULT ? ['model.safetensors'] : [1, 2, 3].map(n => `model-0000${n}-of-00003.safetensors`);
  const python = [
    join(support, 'PLaMo Runtime/bin/python'),
    ...(existsSync(join(gemma, 'plamo-ready')) ? [join(gemma, 'runtime/bin/python')] : []),
    join(homedir(), '.local/share/uv/tools/plamo-translate/bin/python')
  ].find(path => existsSync(path));
  const checkpoint = [
    ...(matchesSnapshot(model, local, files) ? [local] : []),
    join(homedir(), '.cache/huggingface/hub', snapshots[model])
  ].find(path => ['config.json', 'tokenizer.jsonl', 'tokenizer_config.json', 'tokenization_plamo.py',
    'modeling_plamo_mlx.py', 'chat_template.jinja', ...files,
    ...(files.length > 1 ? ['model.safetensors.index.json'] : [])].every(file => existsSync(join(path, file))));
  return python && checkpoint ? { python, checkpoint } : undefined;
}
const Reply = z.array(z.string().trim().min(1).max(32_000)).max(8).nullable();
type Worker = { model: PlamoModel; child: ChildProcessByStdio<Writable, Readable, null>; lines: ReturnType<typeof createInterface>; closed: Promise<void> };

export class PlamoTranslator implements Translator {
  readonly mode = 'local';
  private worker?: Worker;
  private readonly script: string;
  constructor(script: string) { this.script = script; }

  ready(model: string = PLAMO_DEFAULT) {
    if (!isPlamoModel(model) || process.platform !== 'darwin' || process.arch !== 'arm64') return false;
    return existsSync(this.script) && resources(model) !== undefined;
  }
  unavailable() { return 'PLAMO_NOT_READY'; }
  async count(): Promise<number> { throw new AppError('PLAMO_UNSUPPORTED'); }

  private startWorker(model: PlamoModel) {
    const paths = resources(model);
    if (!paths) throw new AppError('PLAMO_NOT_READY', 503, true);
    const child = spawn('/usr/bin/sandbox-exec', ['-p', '(version 1) (allow default) (deny network*)', paths.python, '-I', '-B', '-u', this.script, paths.checkpoint], {
      stdio: ['pipe', 'pipe', 'ignore'],
      env: { HOME: homedir(), PATH: '/usr/bin:/bin', HF_HUB_OFFLINE: '1', TRANSFORMERS_OFFLINE: '1', HF_HUB_DISABLE_TELEMETRY: '1', PYTHONDONTWRITEBYTECODE: '1' }
    });
    const lines = createInterface({ input: child.stdout, terminal: false });
    const closed = new Promise<void>(resolve => child.once('close', resolve));
    const worker = { model, child, lines, closed };
    this.worker = worker;
    child.on('error', () => child.kill());
    child.stdin.on('error', () => child.kill());
    child.once('close', () => { if (this.worker === worker) this.worker = undefined; lines.close(); });
    return worker;
  }

  async translate(input: JobInput, signal: AbortSignal) {
    if (!isPlamoModel(input.model)) throw new AppError('MODEL_UNAVAILABLE', 400, true);
    signal.throwIfAborted();
    if (!approved(input.model)) throw new AppError('PLAMO_NOT_READY', 503, true);
    if (this.worker && this.worker.model !== input.model) {
      this.worker.child.kill('SIGKILL');
      await this.worker.closed;
    }
    signal.throwIfAborted();
    const { child, lines } = this.worker ?? this.startWorker(input.model);
    const output = await new Promise<z.infer<typeof Reply>>((resolve, reject) => {
      const cleanup = () => {
        signal.removeEventListener('abort', abort);
        lines.off('line', reply); child.off('close', closed);
      };
      const closed = () => { cleanup(); reject(new AppError('PLAMO_FAILED', 503, true)); };
      const abort = () => { child.kill('SIGKILL'); };
      const reply = (line: string) => {
        if (signal.aborted) return;
        cleanup();
        try { resolve(Reply.parse(JSON.parse(line))); }
        catch { child.kill('SIGKILL'); reject(new AppError('PLAMO_FAILED', 503, true)); }
      };
      signal.addEventListener('abort', abort, { once: true });
      child.once('close', closed);
      lines.once('line', reply);
      child.stdin.write(JSON.stringify(input.segments.map(s => s.text)) + '\n');
    });
    signal.throwIfAborted();
    if (!output || output.length !== input.segments.length || output.some((text, i) => {
      const source = input.segments[i]!.text;
      if (!/<ft\d+>/.test(source)) return /<\/?ft\d+>/.test(text);
      const original = inlineParts(source, source);
      const parts = inlineParts(source, text);
      return !original || !parts || original.some((part, i) => (part === '[code]' || part === '[math]') && part !== parts[i]);
    })) throw new AppError('OUTPUT_INVALID');
    return { valid: true, translations: output.map((text, i) => ({ id: input.segments[i]!.id, text })), cost: 0n, inputTokens: 0, outputTokens: 0 };
  }

  close() { this.worker?.child.kill('SIGKILL'); }
}
