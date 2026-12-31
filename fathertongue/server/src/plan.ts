import OpenAI from 'openai';
import { retryAfter } from '../../shared/retry.ts';
import { AppError } from '../../shared/protocol.ts';
import type { JobInput } from '../../shared/protocol.ts';
import { ChatGPT } from './chatgpt.ts';
import { instructions, schema, validTranslations, providerInput, translationReasoning } from './openai.ts';
import type { Translator, TranslationResponse } from './openai.ts';

const errors: Record<string, string> = {
  subscription_sharing_usage_limit_exceeded: 'PLAN_LIMIT_REACHED',
  subscription_sharing_usage_unavailable: 'PLAN_USAGE_UNAVAILABLE',
  subscription_sharing_user_not_eligible: 'PLAN_NOT_ELIGIBLE',
  subscription_sharing_unsupported_capability: 'PLAN_UNSUPPORTED',
  subscription_sharing_route_not_supported: 'PLAN_UNSUPPORTED',
  subscription_sharing_invalid_user: 'CHATGPT_SIGNIN_REQUIRED',
  chatpass_v2_scope_not_authorized: 'PLAN_PERMISSION_REQUIRED',
  chatpass_v2_invalid_authorization_context: 'PLAN_PERMISSION_REQUIRED',
  subscription_sharing_user_unavailable: 'PLAN_USAGE_UNAVAILABLE'
};
export class ChatGPTTranslator implements Translator {
  readonly mode = 'chatgpt' as const;
  session: ChatGPT;
  constructor(session: ChatGPT) { this.session = session; }
  ready() { return this.session.ready(); }
  unavailable() { return this.session.unavailable(); }
  async count(): Promise<number> { throw new AppError('PLAN_UNSUPPORTED'); } // This route only supports /models and /responses.
  private failure(code: unknown, status?: number, param?: unknown, requestId?: string, shape: 'error' | 'detail' | 'other' = 'error', retryAt?: number) {
    const safe = (v: unknown) => typeof v === 'string' && /^[a-zA-Z0-9_.:-]{1,200}$/.test(v) ? v : undefined;
    this.session.diagnostic = { status, code: safe(code), param: safe(param), requestId: safe(requestId), shape };
    const error = typeof code === 'string' && errors[code] || (status === 401 ? 'CHATGPT_SIGNIN_REQUIRED' : status === 403 ? 'PLAN_NOT_ELIGIBLE' : status === 429 ? 'UPSTREAM_RATE_LIMITED' : status === 503 ? 'PLAN_USAGE_UNAVAILABLE' : 'PLAN_REQUEST_FAILED');
    this.session.lastError = error;
    if (error === 'PLAN_LIMIT_REACHED') this.session.paused = true;
    return new AppError(error, status ?? 503, true, retryAt);
  }
  async translate(input: JobInput, signal: AbortSignal): Promise<TranslationResponse> {
    const { output, bytes, status, requestId, inputTokens, outputTokens } = await this.complete(
      input.model, instructions, JSON.stringify(providerInput(input)), signal, schema(input));
    let translations;
    let reason = output ? 'not_json' : `empty_output_delta_${bytes}`;
    try {
      const parsed = JSON.parse(output);
      reason = 'segment_or_part_mapping_invalid';
      translations = validTranslations(input, parsed, issue => { reason = issue; });
    } catch { /* Never render malformed or partial output. */ }
    if (!translations) this.session.diagnostic = { status, code: 'OUTPUT_INVALID', param: reason, requestId, shape: 'other' };
    return { valid: !!translations, translations, cost: 0n, inputTokens, outputTokens };
  }

  // Native plain text and web segments share the same catalog, plan, cancellation
  // and streaming checks. Only the web page renderer needs an indexed schema.
  async complete(model: string, instructions: string, content: string, signal: AbortSignal, format?: ReturnType<typeof schema>) {
    const generation = this.session.generation;
    if (!this.ready()) throw new AppError(this.unavailable(), 503, true);
    const models = await this.session.models();
    if (!models.some(m => m.slug === model)) throw new AppError('MODEL_UNAVAILABLE', 400, true);
    const token = await this.session.accessToken();
    if (generation !== this.session.generation) throw new AppError('CHATGPT_ACCOUNT_CHANGED');
    signal.throwIfAborted();
    const client = new OpenAI({ apiKey: token, baseURL: 'https://api.openai.com/v1', maxRetries: 0, timeout: 60_000, logLevel: 'off', fetch: (url, init) => this.session.network(url, { ...init, redirect: 'error' }) });
    this.session.lastError = undefined; this.session.diagnostic = undefined;
    try {
      const { data: stream, response: http } = await client.responses.create({
        model, instructions, reasoning: translationReasoning(model),
        input: [{ role: 'user', content }],
        ...(format ? { text: { format: { type: 'json_schema' as const, name: 'translation', strict: true, schema: format } } } : {}),
        store: false, stream: true
      }, { signal }).withResponse();
      let bytes = 0;
      const parts = new Map<string, string>();
      for await (const event of stream) {
        if (event.type === 'response.output_text.delta' || event.type === 'response.output_text.done') {
          const key = `${event.output_index}:${event.content_index}`;
          const previous = parts.get(key) ?? '';
          const text = event.type === 'response.output_text.delta' ? previous + event.delta : event.text;
          bytes += Buffer.byteLength(text) - Buffer.byteLength(previous);
          if (bytes > 256_000 || !parts.has(key) && parts.size >= 64) { stream.controller.abort(); throw new AppError('PLAN_OUTPUT_TOO_LARGE'); }
          parts.set(key, text);
        }
        if (event.type === 'response.failed') throw this.failure(event.response.error?.code, http.status, undefined, http.headers.get('x-request-id') ?? undefined, 'error', retryAfter(http.headers.get('retry-after')));
        if (event.type === 'error') throw this.failure(event.code, http.status, event.param, http.headers.get('x-request-id') ?? undefined, 'error', retryAfter(http.headers.get('retry-after')));
        if (event.type === 'response.incomplete') throw new AppError('OUTPUT_INVALID');
        if (event.type === 'response.completed') {
          if (this.session.generation !== generation) throw new AppError('CHATGPT_ACCOUNT_CHANGED');
          signal.throwIfAborted();
          const finalText = event.response.output.filter(item => item.type === 'message').flatMap(item => item.content.filter(c => c.type === 'output_text').map(c => c.text)).join('');
          // Some plan streams omit text from the terminal envelope. Only use assembled
          // text after response.completed, with the same JSON and segment-ID checks.
          const output = finalText.trim() ? finalText : [...parts].sort(([a], [b]) => {
            const [ao, ac] = a.split(':').map(Number), [bo, bc] = b.split(':').map(Number);
            return ao! - bo! || ac! - bc!;
          }).map(([, text]) => text).join('');
          const usage = event.response.usage;
          return { output, bytes, status: http.status, requestId: http.headers.get('x-request-id') ?? undefined,
            inputTokens: usage?.input_tokens ?? 0, outputTokens: usage?.output_tokens ?? 0 };
        }
      }
      throw new AppError('PLAN_RESPONSE_UNKNOWN');
    } catch (e) {
      if (e instanceof OpenAI.APIError) {
        const value = e.error as { code?: unknown; param?: unknown; detail?: unknown } | undefined;
        throw this.failure(e.code ?? value?.code, e.status, e.param ?? value?.param, e.requestID ?? undefined, value?.detail ? 'detail' : value?.code ? 'error' : 'other', retryAfter(e.headers?.get('retry-after')));
      }
      throw e;
    }
  }
}
