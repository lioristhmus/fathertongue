import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { readPrivate } from './storage.ts';
import { AuthConfig, authMode, budgetAmount, PORT, stateDirectory } from './config.ts';
import { nativePlan } from './native-plan.ts';
import { ChatGPT } from './chatgpt.ts';
import { ChatGPTTranslator } from './plan.ts';
import { Budget } from './budget.ts';
import { Jobs } from './jobs.ts';
import { OpenAITranslator } from './openai.ts';
import { createApp } from './http.ts';
import { macBridge, pairing } from './bridge.ts';
import { lock } from './lock.ts';
import { Laya, routePage } from "./laya.ts";
import { AppError, LAYA_MODEL, LAYA_PLAN_PREFIX, MACOS_MODEL } from '../../shared/protocol.ts';
import { PlamoTranslator } from './plamo.ts';
import { MacOSTranslator } from './macos.ts';

let unlock: (() => Promise<void>) | undefined;
try {
  const directory = stateDirectory();
  const embedded = process.argv[2] === '--mac-app';
  unlock = await lock(directory, embedded);
  const saved = await readPrivate(join(directory, 'auth.json')).catch(error => {
    if (embedded && error.code === 'ENOENT') return undefined;
    throw error;
  });
  const auth = saved === undefined ? undefined : AuthConfig.parse(saved);
  const mode = authMode();
  const chatgpt = mode === 'chatgpt' ? await ChatGPT.load(directory) : undefined;
  const budget = await Budget.load(directory, mode === 'chatgpt' ? 0n : budgetAmount(), mode);
  const laya = new Laya();
  const plan = chatgpt && new ChatGPTTranslator(chatgpt);
  const plamo = new PlamoTranslator(fileURLToPath(new URL('./plamo-worker.py', import.meta.url)));
  const macos = new MacOSTranslator(fileURLToPath(new URL(embedded ? '../../MacOS/fathertongue-translate' : './macos-worker', import.meta.url)));
  const jobs = new Jobs(budget, plan ? {
    mode: 'chatgpt',
    ready: () => plan.ready(),
    unavailable: () => plan.unavailable(),
    count: () => plan.count(),
    translate: (input, signal) => input.model.startsWith(LAYA_PLAN_PREFIX)
      ? routePage(input, signal, laya, macos, plamo, plan) : plan.translate(input, signal)
  } : new OpenAITranslator(process.env.OPENAI_API_KEY));
  const local = new Jobs(Budget.local(), {
    mode: 'local',
    ready: model => model === LAYA_MODEL ? laya.ready() && macos.ready() : model === MACOS_MODEL ? macos.ready() : plamo.ready(model),
    unavailable: model => model === LAYA_MODEL ? 'LAYA_NOT_READY' : model === MACOS_MODEL ? 'MACOS_NOT_READY' : plamo.unavailable(),
    count: () => plamo.count(),
    translate: (input, signal) => input.model === LAYA_MODEL ? routePage(input, signal, laya, macos, plamo) : (input.model === MACOS_MODEL ? macos : plamo).translate(input, signal)
  });
  const native = embedded && plan ? nativePlan(plan, () => !!jobs.current) : undefined;
  const pair = embedded ? pairing(directory, macBridge(() => { void stop(); }, native?.receive)) : undefined;
  const server = createApp(auth, jobs, {
    pair, port: PORT, changingAccount: native?.changing, chatgpt, local, macosAvailable: () => macos.available(),
    onPageTranslated: embedded ? () => console.log('PAGE_TRANSLATED') : undefined
  });

  const started = () => console.log(embedded ? 'READY' : `fathertongue: http://127.0.0.1:${PORT} / ${chatgpt ? 'ChatGPTプラン（Macアプリの外部サービスで管理）' : `API ${jobs.translator.ready() ? '設定済み' : '未設定'}`}`);
  let stopping = false;
  const stop = async () => {
    if (stopping) return; stopping = true;
    if (jobs.current) jobs.cancel(jobs.current.id);
    if (local.current) local.cancel(local.current.id);
    laya.close();
    plamo.close();
    native?.stop();
    chatgpt?.close();
    server.close(); server.closeIdleConnections();
    const deadline = Date.now() + 3000;
    while ((jobs.current || local.current) && Date.now() < deadline) await new Promise(r => setTimeout(r, 30));
    // Running reservations persist before dispatch; hard exits are recovered as unknown.
    await unlock?.(); process.exit(0);
  };
  // npm and the terminal may both forward SIGINT; keep repeated signals inside the shutdown guard.
  process.on('SIGINT', stop); process.on('SIGTERM', stop);
  await new Promise<void>((resolve, reject) => { server.once('error', reject); server.listen(PORT, '127.0.0.1', resolve); });
  started();
} catch (e) {
  await unlock?.();
  const code = e instanceof AppError ? e.code : (e as NodeJS.ErrnoException).code;
  if (process.argv[2] === '--mac-app' && (code === 'CHATGPT_STATE_UNREADABLE' || code === 'CHATGPT_STATE_UNWRITABLE')) {
    // Only fixed error keys cross the native pipe. Never forward file paths or account data.
    process.stdout.write(code + '\n', () => process.exit(1));
  } else {
    console.error(`fathertongue: ${code ?? 'START_FAILED'}。READMEの設定・復旧手順を確認してください。`);
    if (process.argv[2] === '--mac-app') process.exit(code === 'SERVER_LOCKED' || code === 'EADDRINUSE' ? 2 : 1);
    process.exitCode = 1;
  }
}
