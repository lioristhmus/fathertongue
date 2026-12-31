import { join } from 'node:path';
import { z } from 'zod';
import { AppError, Id, Model, month } from '../../shared/protocol.ts';
import type { JobState } from '../../shared/protocol.ts';
import { readPrivate, writePrivate } from './storage.ts';
import { dollars } from './config.ts';

const Amount = z.string().regex(/^\d+$/);
const Entry = z.strictObject({ model: Model, at: z.string(), state: z.enum(['accepted', 'counting', 'running', 'completed', 'failed', 'cancelled', 'unknown']), reserved: Amount, cost: Amount });
const LedgerData = z.strictObject({ version: z.literal(1), spent: z.record(z.string().regex(/^\d{4}-\d{2}$/), Amount), entries: z.record(Id, Entry) });
export class Budget {
  path?: string;
  limit: bigint;
  data: z.infer<typeof LedgerData>;
  broken = false;
  private writes = Promise.resolve();
  mode: 'api' | 'chatgpt' | 'plamo';
  constructor(directory: string, limit: bigint, data: z.infer<typeof LedgerData>, mode: 'api' | 'chatgpt' | 'plamo' = 'api') { this.mode = mode; this.path = mode === 'plamo' ? undefined : join(directory, mode === 'api' ? 'usage.json' : 'chatgpt-usage.json'); this.limit = limit; this.data = data; }
  static local() { return new Budget('', 0n, { version: 1, entries: {}, spent: {} }, 'plamo'); }
  static async load(directory: string, limit: bigint, mode: 'api' | 'chatgpt' = 'api') {
    let data: z.infer<typeof LedgerData>;
    try { data = LedgerData.parse(await readPrivate(join(directory, mode === 'api' ? 'usage.json' : 'chatgpt-usage.json'))); }
    catch (e) { if ((e as NodeJS.ErrnoException).code !== 'ENOENT') throw new AppError('LEDGER_UNREADABLE'); data = { version: 1, spent: {}, entries: {} }; }
    const ledger = new Budget(directory, limit, data, mode);
    for (const [id, entry] of Object.entries(data.entries)) {
      if (entry.state === 'running') entry.state = 'unknown';
      if (entry.state === 'accepted' || entry.state === 'counting') entry.state = 'cancelled';
      if (id.slice(0, 7) !== month() && !['unknown', 'running'].includes(entry.state)) delete data.entries[id];
    }
    // History is metadata only; the current month and unsettled entries are never evicted.
    const months = Object.keys(data.spent).sort().reverse();
    for (const m of months.slice(24)) if (m !== month()) delete data.spent[m];
    await ledger.save();
    return ledger;
  }
  save() {
    const path = this.path;
    if (!path) return Promise.resolve();
    const snapshot = structuredClone(this.data);
    this.writes = this.writes.then(async () => { if (this.broken) throw new AppError('LEDGER_UNREADABLE'); await writePrivate(path, snapshot); }).catch(() => { this.broken = true; throw new AppError('LEDGER_UNWRITABLE'); });
    return this.writes;
  }
  blocked() { return this.broken || this.mode === 'api' && Object.values(this.data.entries).some(e => e.state === 'unknown'); }
  reserved() { return Object.values(this.data.entries).reduce((n, e) => n + BigInt(e.reserved), 0n); }
  spent() { return BigInt(this.data.spent[month()] ?? '0'); }
  summary() { return { month: month(), budgetUsd: dollars(this.limit), spentUsd: dollars(this.spent()), reservedUsd: dollars(this.reserved()), blocked: this.blocked() }; }
  async accept(id: string, model: z.infer<typeof Model>) {
    if (this.mode === 'plamo') {
      const cutoff = Date.now() - 300_000;
      for (const [key, entry] of Object.entries(this.data.entries)) if (Date.parse(entry.at) < cutoff) delete this.data.entries[key];
    }
    if (this.data.entries[id]) throw new AppError('REQUEST_ALREADY_ACCEPTED', 409);
    if (!id.startsWith(`${month()}:`)) throw new AppError('REQUEST_EXPIRED', 409);
    if (this.blocked()) throw new AppError('USAGE_UNKNOWN', 409);
    if (this.mode === 'api' && this.spent() + this.reserved() >= this.limit) throw new AppError('BUDGET_EXCEEDED', 429);
    if (Object.keys(this.data.entries).length >= 10_000) throw new AppError('REQUEST_LIMIT', 429);
    this.data.entries[id] = { model, at: new Date().toISOString(), state: 'accepted', reserved: '0', cost: '0' };
    await this.save();
  }
  async state(id: string, state: JobState) { this.data.entries[id]!.state = state; await this.save(); }
  async reserve(id: string, amount: bigint) {
    if (this.blocked()) throw new AppError('USAGE_UNKNOWN', 409);
    if (amount < 0n || this.spent() + this.reserved() + amount > this.limit) throw new AppError('BUDGET_EXCEEDED', 429);
    const entry = this.data.entries[id]!;
    entry.reserved = amount.toString(); entry.state = 'running';
    await this.save();
  }
  async settle(id: string, cost: bigint, state: JobState) {
    const entry = this.data.entries[id]!;
    if (cost < 0n || cost > BigInt(entry.reserved)) { await this.state(id, 'unknown'); throw new AppError('USAGE_UNKNOWN', 409); }
    await this.recordCost(id, cost, state);
  }
  async recordCost(id: string, cost: bigint, state: JobState) {
    const entry = this.data.entries[id]!;
    const m = id.slice(0, 7);
    this.data.spent[m] = (BigInt(this.data.spent[m] ?? '0') + cost).toString();
    entry.reserved = '0'; entry.cost = cost.toString(); entry.state = state;
    await this.save();
  }
  async reconcile(id: string, cost: bigint) {
    if (this.data.entries[id]?.state !== 'unknown' || cost < 0n) throw new AppError('RECONCILE_INVALID');
    await this.recordCost(id, cost, 'failed');
  }
}
