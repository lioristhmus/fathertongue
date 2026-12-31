import { homedir } from 'node:os';
import { join } from 'node:path';
import { z } from 'zod';
import { AppError } from '../../shared/protocol.ts';

export const PORT = 49321;
export const stateDirectory = () => process.env.FATHERTONGUE_STATE_DIR ?? join(homedir(), '.config', 'fathertongue');
const TokenHash = z.string().regex(/^[0-9a-f]{64}$/);
const ExtensionId = z.string().regex(/^[a-p]{32}$/);
export const Client = z.strictObject({ extensionId: ExtensionId, tokenHash: TokenHash, client: z.string().uuid() });
export const AuthConfig = z.strictObject({
  extensionId: ExtensionId.optional(), tokenHash: TokenHash.optional(),
  additionalTokenHashes: z.array(TokenHash).max(4).optional(),
  clients: z.array(Client).max(8).optional()
}).refine(a => a.extensionId ? !!a.tokenHash : !a.tokenHash && !a.additionalTokenHashes && !!a.clients?.length);
export type AuthConfig = z.infer<typeof AuthConfig>;
export function budgetAmount(value = process.env.FATHERTONGUE_BUDGET_USD ?? '5', allowZero = false) {
  if (!/^\d+(?:\.\d{1,9})?$/.test(value)) throw new AppError('INVALID_BUDGET');
  const [whole, fraction = ''] = value.split('.');
  const amount = BigInt(whole!) * 1_000_000_000n + BigInt(fraction.padEnd(9, '0'));
  if (amount < 0n || !allowZero && amount === 0n || amount > 1_000_000_000_000n) throw new AppError('INVALID_BUDGET');
  return amount;
}
export const dollars = (nano: bigint) => `${nano / 1_000_000_000n}.${(nano % 1_000_000_000n).toString().padStart(9, '0')}`;
export function authMode() {
  const value = process.env.FATHERTONGUE_AUTH_MODE ?? 'chatgpt';
  if (value !== 'chatgpt' && value !== 'api') throw new AppError('INVALID_AUTH_MODE');
  return value;
}
// Standard, short context, global endpoint. nano-USD per token. Checked 2026-10-23.
export const RATES = {
  'gpt-6-luna': { input: 100n, cached: 10n, output: 500n, maximumInput: 250n },
  'gpt-6.1-sol': { input: 2000n, cached: 100n, output: 10_000n, maximumInput: 5000n }
};
export function apiRate(model: string) {
  if (!Object.hasOwn(RATES, model)) throw new AppError('MODEL_UNAVAILABLE', 400, true);
  return RATES[model as keyof typeof RATES];
}
