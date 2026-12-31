import { randomBytes } from 'node:crypto';
import { join } from 'node:path';
import { AuthConfig, stateDirectory, budgetAmount } from './config.ts';
import { readPrivate, writePrivate } from './storage.ts';
import { digest } from './auth.ts';
import { Budget } from './budget.ts';
import { lock } from './lock.ts';
import { AppError, Id } from '../../shared/protocol.ts';

const args = process.argv.slice(2);
const option = (name: string) => args.indexOf(name) >= 0 ? args[args.indexOf(name) + 1] : undefined;
let unlock: (() => Promise<void>) | undefined;
try {
  const directory = stateDirectory();
  if (args.includes('--audio')) throw new AppError('COMMAND_UNAVAILABLE');
  unlock = await lock(directory);
  if (args[0] === 'pair') {
    const extensionId = option('--extension-id');
    if (!extensionId || !/^[a-p]{32}$/.test(extensionId)) throw new AppError('EXTENSION_ID_REQUIRED');
    const path = join(directory, 'auth.json');
    const token = randomBytes(32).toString('base64url');
    if (args.includes('--add')) {
      const existing = AuthConfig.parse(await readPrivate(path));
      if (existing.extensionId !== extensionId) throw new AppError('EXTENSION_ID_MISMATCH');
      if ((existing.additionalTokenHashes?.length ?? 0) >= 4) throw new AppError('PAIRING_LIMIT');
      await writePrivate(path, { ...existing, additionalTokenHashes: [...(existing.additionalTokenHashes ?? []), digest(token)] });
    } else {
      await writePrivate(path, AuthConfig.parse({ extensionId, tokenHash: digest(token) }));
    }
    console.log(`拡張の設定画面へ次の接続トークンを貼り付けてください（再表示できません）。\n${token}\n保存先: ${directory}/auth.json（ダイジェストのみ）`);
  } else if (args[0] === 'reconcile') {
    const id = Id.parse(option('--request-id'));
    const cost = option('--cost-usd');
    if (cost === undefined || !/^\d+(?:\.\d{1,9})?$/.test(cost)) throw new AppError('COST_REQUIRED');
    const ledger = await Budget.load(directory, budgetAmount());
    await ledger.reconcile(id, budgetAmount(cost, true));
    console.log('指定ジョブの費用を記録しました。サーバーを再起動してください。');
  } else if (args[0] === 'usage') {
    const ledger = await Budget.load(directory, budgetAmount());
    console.log(JSON.stringify({ ...ledger.summary(), unsettled: Object.entries(ledger.data.entries).filter(([, e]) => e.state === 'unknown').map(([requestId, e]) => ({ requestId, model: e.model, at: e.at, reservedNanoUsd: e.reserved })) }, null, 2));
  } else throw new AppError('USAGE: pair --extension-id ID [--add] | usage | reconcile --request-id ID --cost-usd AMOUNT');
} catch (e) { console.error(e instanceof AppError ? e.code : '設定を保存できません。引数・権限・サーバー停止状態を確認してください。'); process.exitCode = 1; }
finally { await unlock?.(); }
