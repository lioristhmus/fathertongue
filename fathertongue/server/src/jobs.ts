import { AppError, LIMITS, isLocalModel, isPlamoModel } from '../../shared/protocol.ts';
import type { JobInput, JobResult } from '../../shared/protocol.ts';
import { Budget } from './budget.ts';
import { dollars, apiRate } from './config.ts';
import { provenRejection, upstreamError, retryTime } from './openai.ts';
import type { Translator } from './openai.ts';

export class Jobs {
  budget: Budget;
  translator: Translator;
  current: { id: string; controller: AbortController; cancelled: boolean } | undefined;
  results = new Map<string, { result: JobResult; at: number; size: number }>();
  starts: number[] = [];
  timeoutMs: number;
  constructor(budget: Budget, translator: Translator, timeoutMs = 60_000) { this.budget = budget; this.translator = translator; this.timeoutMs = timeoutMs; }
  async start(input: JobInput) {
    const local = this.translator.mode === 'local';
    if (local !== isLocalModel(input.model)) throw new AppError('MODEL_UNAVAILABLE', 400, true);
    if (isPlamoModel(input.model) && input.targetLanguage !== 'ja') throw new AppError('PLAMO_UNSUPPORTED', 400, true);
    if (!local && this.translator.mode !== 'chatgpt') apiRate(input.model);
    if (this.budget.data.entries[input.requestId]) throw new AppError('REQUEST_ALREADY_ACCEPTED', 409);
    if (this.current) throw new AppError('SERVER_BUSY', 429);
    if (!this.translator.ready(input.model)) throw new AppError(this.translator.unavailable?.(input.model) ?? 'API_KEY_REQUIRED', 503);
    this.starts = this.starts.filter(t => t > Date.now() - 60_000);
    if (!local && this.starts.length >= 20) throw new AppError('UPSTREAM_RATE_LIMITED', 429, true, this.starts[0]! + 60_000);
    const job = { id: input.requestId, controller: new AbortController(), cancelled: false };
    this.current = job;
    try { await this.budget.accept(input.requestId, input.model); }
    catch (e) { this.current = undefined; throw e; }
    if (!local) this.starts.push(Date.now());
    void this.run(input, job);
    return { requestId: input.requestId, status: 'accepted' };
  }
  private async run(input: JobInput, job: NonNullable<Jobs['current']>) {
    const timer = setTimeout(() => job.controller.abort(), this.timeoutMs);
    let dispatched = false;
    let result: JobResult = { requestId: input.requestId, status: 'counting' };
    try {
      await this.budget.state(job.id, 'counting');
      const billable = this.translator.mode !== 'chatgpt' && this.translator.mode !== 'local';
      let reservation = 0n;
      if (billable) {
        const tokens = await this.translator.count(input, job.controller.signal);
        if (!Number.isSafeInteger(tokens) || tokens < 1 || tokens > LIMITS.inputTokens) throw new AppError('INPUT_TOO_LARGE');
        const rate = apiRate(input.model);
        reservation = BigInt(tokens) * rate.maximumInput + BigInt(LIMITS.outputTokens) * rate.output;
      }
      job.controller.signal.throwIfAborted();
      await this.budget.reserve(job.id, reservation);
      job.controller.signal.throwIfAborted();
      dispatched = true;
      const response = await this.translator.translate(input, job.controller.signal);
      const status = job.cancelled ? 'cancelled' : response.valid ? 'completed' : 'failed';
      await this.budget.settle(job.id, response.cost, status);
      result = { requestId: job.id, status, ...(this.translator.mode === 'local' ? {} : { usage: { inputTokens: response.inputTokens, outputTokens: response.outputTokens } }), ...(billable ? { estimatedCostUsd: dollars(response.cost) } : {}), ...(status === 'completed' ? { translations: response.translations } : { error: status === 'failed' ? 'OUTPUT_INVALID' : undefined }) };
    } catch (e) {
      const retryAt = retryTime(e);
      const local = this.translator.mode === 'local';
      const uncertain = !local && dispatched && !provenRejection(e);
      const localError = isPlamoModel(input.model) ? job.controller.signal.aborted ? 'PLAMO_TIMEOUT' : 'PLAMO_FAILED' : 'MACOS_TRANSLATION_FAILED';
      const error = local ? e instanceof AppError && !job.controller.signal.aborted ? e.code : localError : uncertain ? this.translator.mode === 'chatgpt' ? 'PLAN_RESPONSE_UNKNOWN' : job.controller.signal.aborted ? 'UPSTREAM_TIMEOUT' : 'USAGE_UNKNOWN' : upstreamError(e);
      result = { requestId: job.id, ...(retryAt ? { retryAt } : {}), status: uncertain ? 'unknown' : job.cancelled ? 'cancelled' : 'failed', ...(!job.cancelled || !local ? { error } : {}) };
      try {
        if (uncertain) await this.budget.state(job.id, 'unknown');
        else await this.budget.settle(job.id, 0n, result.status);
      } catch { result = { requestId: job.id, status: 'unknown', error: 'USAGE_UNKNOWN' }; }
    } finally {
      clearTimeout(timer);
      this.prune();
      this.results.set(job.id, { result, at: Date.now(), size: Buffer.byteLength(JSON.stringify(result)) });
      if (this.current === job) this.current = undefined;
    }
  }
  prune() {
    let bytes = 0;
    for (const [id, item] of [...this.results].reverse()) {
      bytes += item.size;
      if (Date.now() - item.at > 300_000 || bytes > 10 * 1024 * 1024) this.results.delete(id);
    }
    while (this.results.size >= 20) this.results.delete(this.results.keys().next().value!);
  }
  result(id: string): JobResult {
    this.prune();
    const item = this.results.get(id);
    if (item) return item.result;
    const entry = this.budget.data.entries[id];
    if (!entry) throw new AppError('REQUEST_NOT_FOUND', 404);
    // The ledger enters a terminal state before its asynchronous save finishes.
    // Keep polling until run() publishes the in-memory result, rather than
    // misreporting that short settlement window as an expired result.
    if (this.current?.id === id) return { requestId: id, status: ['accepted', 'counting'].includes(entry.state) ? entry.state : 'running' };
    if (['accepted', 'counting', 'running', 'unknown'].includes(entry.state)) return { requestId: id, status: entry.state, ...(entry.state === 'unknown' ? { error: this.translator.mode === 'chatgpt' ? 'PLAN_RESPONSE_UNKNOWN' : 'USAGE_UNKNOWN' } : {}) };
    throw new AppError('RESULT_EXPIRED', 410);
  }
  cancel(id: string) { if (this.current?.id === id) { this.current.cancelled = true; this.current.controller.abort(); } return { cancelled: true }; }
}
