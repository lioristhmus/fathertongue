import { createServer } from 'node:http';
import type { IncomingMessage } from 'node:http';
import { AppError, JobInput, JobQuery, LIMITS, LAYA_NAME, LAYA_MODEL, LAYA_PLAN_PREFIX, MACOS_MODEL, MACOS_MODEL_NAME, MODELS, PLAMO_MODELS } from '../../shared/protocol.ts';
import { PairRequest, type pairing } from './bridge.ts';
import { authenticate, extensionOrigin, originCheck } from './auth.ts';
import type { AuthConfig } from './config.ts';
import { PORT } from './config.ts';
import { Jobs } from './jobs.ts';
import { z } from 'zod';
import { ChatGPT } from './chatgpt.ts';
import { DubMessage, LiveMessage } from '../../shared/local-player.ts';
import { sendToListeningApp } from './local-player.ts';

async function body(req: IncomingMessage) {
  if (req.headers['content-type']?.split(';')[0]?.trim() !== 'application/json' || req.headers['content-encoding']) throw new AppError('INVALID_REQUEST');
  const limit = LIMITS.bodyBytes;
  const declared = Number(req.headers['content-length'] ?? 0);
  if (!Number.isFinite(declared) || declared > limit) throw new AppError('PAYLOAD_TOO_LARGE', 413);
  const chunks: Buffer[] = [];
  let length = 0;
  for await (const chunk of req) {
    length += chunk.length;
    if (length > limit) throw new AppError('PAYLOAD_TOO_LARGE', 413);
    chunks.push(chunk);
  }
  try { return JSON.parse(Buffer.concat(chunks).toString('utf8')); } catch { throw new AppError('INVALID_REQUEST'); }
}
export function createApp(auth: AuthConfig | undefined, jobs: Jobs, options: { pair?: ReturnType<typeof pairing>; port?: number; chatgpt?: ChatGPT; local?: Jobs; macosAvailable?: () => Promise<boolean>; onPageTranslated?: () => void; changingAccount?: () => boolean } = {}) {
  const failures: number[] = [];
  const server = createServer({ maxHeaderSize: 8192, requestTimeout: 10_000, headersTimeout: 5_000, connectionsCheckingInterval: 1000 }, async (req, res) => {
    res.setHeader('Content-Type', 'application/json; charset=utf-8');
    res.setHeader('Cache-Control', 'no-store');
    res.setHeader('X-Content-Type-Options', 'nosniff');
    const port = options.port ?? (server.address() as { port: number } | null)?.port ?? PORT;
    try {
      const now = Date.now();
      while (failures[0] !== undefined && failures[0] < now - 60_000) failures.shift();
      if (failures.length >= 60) throw new AppError('AUTH_RATE_LIMIT', 429);
      const pair = req.url === '/v1/pair' && options.pair;
      const id = pair ? extensionOrigin(req, port) : originCheck(req, auth, port);
      if (req.method === 'OPTIONS') {
        const headers = (req.headers['access-control-request-headers'] ?? '').toLowerCase().split(',').map(s => s.trim()).filter(Boolean);
        if (req.headers['access-control-request-method'] !== 'POST' || headers.some(h => !['authorization', 'content-type'].includes(h))) throw new AppError('ORIGIN_DENIED', 403);
        res.writeHead(204, { 'Access-Control-Allow-Origin': req.headers.origin!, 'Access-Control-Allow-Methods': 'POST', 'Access-Control-Allow-Headers': 'Authorization, Content-Type', Vary: 'Origin' }); res.end(); return;
      }
      if (pair) {
        if (req.method !== 'POST') throw new AppError('METHOD_NOT_ALLOWED', 405);
        const request = PairRequest.parse(await body(req));
        if (request.extensionId !== id) throw new AppError('ORIGIN_DENIED', 403);
        res.setHeader('Access-Control-Allow-Origin', req.headers.origin!);
        res.setTimeout(60_000);
        const abort = new AbortController();
        res.once('close', () => abort.abort());
        auth = await pair(auth, request, abort.signal);
        res.end(JSON.stringify({ paired: true }));
        return;
      }
      if (!auth) throw new AppError('AUTH_FAILED', 401);
      authenticate(req, auth, port);
      if (req.method !== 'POST') throw new AppError('METHOD_NOT_ALLOWED', 405);
      res.setHeader('Access-Control-Allow-Origin', req.headers.origin!); res.setHeader('Vary', 'Origin');
      const data = await body(req);
      res.setTimeout(45_000);
      let result: unknown;
      const chatgpt = options.chatgpt;
      if (req.url === '/v1/status') {
        z.strictObject({}).parse(data);
        let models: { slug: string; display_name: string }[] = MODELS.map(slug => ({ slug, display_name: slug }));
        if (chatgpt) {
          try {
            models = await chatgpt.models();
            if (options.local?.translator.ready(LAYA_MODEL)) {
              models = [...models, ...models.filter(m => m.slug.length + LAYA_PLAN_PREFIX.length <= 128)
                .map(m => ({ slug: LAYA_PLAN_PREFIX + m.slug, display_name: 'Laya → ChatGPT · ' + m.display_name }))];
            }
          }
          catch (e) { models = []; chatgpt.lastError = e instanceof AppError ? e.code : 'CHATGPT_MODELS_UNAVAILABLE'; }
        }
        result = { authMode: chatgpt ? 'chatgpt' : 'api', apiReady: jobs.translator.ready(), models, chatgpt: chatgpt?.browserStatus(), limits: LIMITS, pricesCheckedAt: '2026-10-23', ...jobs.budget.summary(), active: !!(jobs.current || options.local?.current) };
      }
      else if (req.url === '/v1/local/file-dub') result = await sendToListeningApp(DubMessage.parse(data));
      else if (req.url === '/v1/local/live-dub') result = await sendToListeningApp(LiveMessage.parse(data));
      else if (req.url === '/v1/local/usage/page') {
        z.strictObject({}).parse(data);
        options.onPageTranslated?.();
        result = {};
      }
      else if (req.url?.startsWith('/v1/local/') && options.local) {
        const local = options.local;
        if (req.url === '/v1/local/status') {
          z.strictObject({}).parse(data);
          const models = Object.entries(PLAMO_MODELS).map(([slug, display_name]) => ({ slug, display_name, available: local.translator.ready(slug) }));
          const macos = options.macosAvailable && { slug: MACOS_MODEL, display_name: MACOS_MODEL_NAME, available: await options.macosAvailable() };
          const laya = { slug: LAYA_MODEL, display_name: LAYA_NAME, available: local.translator.ready(LAYA_MODEL) };
          result = { authMode: 'plamo', models, macos, laya };
        } else if (req.url === '/v1/local/jobs') {
          if (jobs.current) throw new AppError('SERVER_BUSY', 409);
          result = await local.start(JobInput.parse(data)); res.statusCode = 202;
        } else if (req.url === '/v1/local/jobs/result') result = local.result(JobQuery.parse(data).requestId);
        else if (req.url === '/v1/local/jobs/cancel') result = local.cancel(JobQuery.parse(data).requestId);
        else throw new AppError('NOT_FOUND', 404);
      }
      else if (req.url === '/v1/jobs') {
        if (options.changingAccount?.() || options.local?.current) throw new AppError('SERVER_BUSY', 409);
        if (chatgpt) {
          const { generation, input } = z.strictObject({ generation: z.string().uuid(), input: JobInput }).parse(data);
          if (generation !== chatgpt.generation) throw new AppError('CHATGPT_ACCOUNT_CHANGED', 409);
          result = await jobs.start(input);
        } else result = await jobs.start(JobInput.parse(data));
        res.statusCode = 202;
      }
      else if (req.url === '/v1/jobs/result') result = jobs.result(JobQuery.parse(data).requestId);
      else if (req.url === '/v1/jobs/cancel') result = jobs.cancel(JobQuery.parse(data).requestId);
      else throw new AppError('NOT_FOUND', 404);
      res.end(JSON.stringify(result));
    } catch (e) {
      const error = e instanceof AppError ? e : e instanceof z.ZodError ? new AppError('INVALID_REQUEST') : new AppError('INTERNAL_ERROR', 500);
      if (['AUTH_FAILED', 'ORIGIN_DENIED', 'HOST_DENIED'].includes(error.code)) failures.push(Date.now());
      res.statusCode = error.status; res.setHeader('Connection', 'close');
      res.end(JSON.stringify({ error: error.code, ...(error.retryAt ? { retryAt: error.retryAt } : {}) }));
      req.resume();
    }
  });
  server.maxConnections = 32;
  server.keepAliveTimeout = 5000;
  server.setTimeout(10_000, socket => socket.destroy());
  return server;
}
