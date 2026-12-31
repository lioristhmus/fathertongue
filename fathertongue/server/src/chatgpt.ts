import { randomBytes, randomUUID, createHash, timingSafeEqual } from 'node:crypto';
import { createServer } from 'node:http';
import type { Server } from 'node:http';
import { join } from 'node:path';
import { createRemoteJWKSet, customFetch, jwtVerify } from 'jose';
import { z } from 'zod';
import { AppError, Model } from '../../shared/protocol.ts';
import { readPrivate, writePrivate } from './storage.ts';

const ISSUER = 'https://auth.openai.com';
const RESOURCE = 'https://api.openai.com/v1';
const PERMISSION = 'chatgpt.tokens.use.direct';
const SCOPES = `openid profile email offline_access resource.invoke ${PERMISSION}`;
export const ClientId = z.string().regex(/^oaiapp_[A-Za-z0-9_-]+$/).max(256);
const Tokens = z.object({ access_token: z.string().min(1).max(32_768), refresh_token: z.string().min(1).max(32_768), id_token: z.string().min(1).max(32_768), token_type: z.literal('Bearer'), expires_in: z.number().int().positive().max(86400), scope: z.string().max(4096) });
const SavedTokens = Tokens.extend({ expiresAt: z.number().positive() });
const Account = z.object({ clientId: ClientId, subject: z.string().min(1).max(512), email: z.string().max(320).optional(), tokens: SavedTokens.optional(), welcomed: z.boolean().default(false) });
const Stored = z.object({ version: z.literal(1), hostId: z.string().uuid(), active: ClientId.optional(), pendingClientId: ClientId.optional(), accounts: z.array(Account).max(10) });
type Account = z.infer<typeof Account>;
type Pending = { state: string; nonce: string; verifier: string; redirect: string; clientId?: string; account?: Account; server: Server; timer: NodeJS.Timeout; consumed: boolean };
export type PlanModel = { slug: string; display_name: string };
export type Diagnostic = { status?: number; code?: string; param?: string; requestId?: string; shape: 'error' | 'detail' | 'other' };

export class ChatGPT {
  private data: z.infer<typeof Stored>;
  private directory: string;
  readonly network: typeof fetch;
  private pending?: Pending;
  private changes: Promise<unknown> = Promise.resolve();
  private discovery?: { jwks_uri: string; revocation_endpoint: string };
  private jwks?: ReturnType<typeof createRemoteJWKSet>;
  private catalog?: { clientId: string; at: number; models: PlanModel[] };
  lastError?: string;
  diagnostic?: Diagnostic;
  paused = false;
  // A non-identifying generation for in-flight work. Never expose account IDs over HTTP.
  generation: string = randomUUID();
  private broken = false;
  constructor(directory: string, data: z.infer<typeof Stored>, network: typeof fetch) { this.directory = directory; this.data = data; this.network = network; }
  static async load(directory: string, network: typeof fetch = fetch) {
    let data: z.infer<typeof Stored>;
    try { data = Stored.parse(await readPrivate(join(directory, 'chatgpt.json'))); }
    catch (e) { if ((e as NodeJS.ErrnoException).code !== 'ENOENT') throw new AppError('CHATGPT_STATE_UNREADABLE'); data = { version: 1, hostId: randomUUID(), accounts: [] }; }
    if (new Set(data.accounts.map(a => a.clientId)).size !== data.accounts.length || data.active && !data.accounts.some(a => a.clientId === data.active)) throw new AppError('CHATGPT_STATE_UNREADABLE');
    const session = new ChatGPT(directory, data, network);
    await session.save();
    return session;
  }
  private async save() { try { await writePrivate(join(this.directory, 'chatgpt.json'), this.data); } catch { this.broken = true; throw new AppError('CHATGPT_STATE_UNWRITABLE'); } }
  private exclusive<T>(fn: () => Promise<T>): Promise<T> {
    const operation = this.changes.catch(() => undefined).then(fn);
    this.changes = operation;
    return operation;
  }
  private active() { return this.data.accounts.find(a => a.clientId === this.data.active); }
  private permitted(account = this.active()) { return !!account?.tokens?.scope.split(' ').includes(PERMISSION); }
  ready() { return !this.broken && this.permitted() && !this.paused && !this.pending; }
  unavailable() { return this.broken ? 'CHATGPT_STATE_UNWRITABLE' : this.pending ? 'CHATGPT_SIGNIN_PENDING' : this.paused ? 'PLAN_LIMIT_REACHED' : this.active()?.tokens ? 'PLAN_PERMISSION_REQUIRED' : 'CHATGPT_SIGNIN_REQUIRED'; }
  browserStatus() {
    const { signedIn, planEnabled, pending, paused, error } = this.status();
    return { signedIn, planEnabled, pending, paused, error, generation: this.generation };
  }
  status() {
    const current = this.active();
    return { signedIn: !!current?.tokens, planEnabled: this.permitted(), activeClientId: current?.clientId, accounts: this.data.accounts.map((a, index) => ({ clientId: a.clientId, label: `${a.email ?? 'ChatGPT'} · ${index + 1}`, signedIn: !!a.tokens })), pending: !!this.pending, error: this.lastError, paused: this.paused, welcome: this.permitted() && !current?.welcomed, diagnostic: this.diagnostic };
  }
  private async request(url: string, init: RequestInit = {}) {
    return this.network(url, { ...init, redirect: 'error', signal: init.signal ? AbortSignal.any([init.signal, AbortSignal.timeout(15_000)]) : AbortSignal.timeout(15_000) });
  }
  private async configuration() {
    if (this.discovery) return this.discovery;
    const response = await this.request(`${ISSUER}/.well-known/openid-configuration`);
    if (!response.ok) throw new AppError('CHATGPT_AUTH_UNAVAILABLE');
    const value = z.object({ issuer: z.literal(ISSUER), jwks_uri: z.string().url(), revocation_endpoint: z.string().url() }).parse(await response.json());
    for (const endpoint of [value.jwks_uri, value.revocation_endpoint]) { const u = new URL(endpoint); if (u.origin !== ISSUER || u.username || u.password || u.hash) throw new AppError('CHATGPT_AUTH_UNAVAILABLE'); }
    this.discovery = value;
    this.jwks = createRemoteJWKSet(new URL(value.jwks_uri), { [customFetch]: (url, init) => this.request(String(url), init), timeoutDuration: 15_000 });
    return value;
  }
  async begin(clientId?: string, notice?: { success?: string; failure?: string }) {
    // Only the Mac supplies these UI strings. Return them as plain text on localhost.
    const success = notice?.success ?? 'Signed in to ChatGPT. Return to fathertongue settings.';
    const failure = notice?.failure ?? 'Couldn’t sign in to ChatGPT. Try again in fathertongue settings.';
    return this.exclusive(async () => {
      if (this.pending) throw new AppError('CHATGPT_SIGNIN_PENDING', 409);
      const account = clientId ? this.data.accounts.find(a => a.clientId === clientId) : undefined;
      if (clientId && !account) throw new AppError('INVALID_REQUEST');
      if (!account && this.data.accounts.length >= 10) throw new AppError('CHATGPT_ACCOUNT_LIMIT');
      const server = createServer({ maxHeaderSize: 8192, requestTimeout: 10_000, headersTimeout: 5000 }, (req, res) => {
        res.setHeader('Content-Type', 'text/plain; charset=utf-8');
        res.setHeader('Cache-Control', 'no-store'); res.setHeader('Referrer-Policy', 'no-referrer'); res.setHeader('Content-Security-Policy', "default-src 'none'; frame-ancestors 'none'"); res.setHeader('X-Content-Type-Options', 'nosniff');
        const pending = this.pending;
        const port = (server.address() as { port: number } | null)?.port;
        const url = new URL(req.url ?? '/', `http://127.0.0.1:${port}`);
        if (!pending || pending.server !== server || pending.consumed || req.method !== 'GET' || req.headers.host !== `127.0.0.1:${port}` || url.pathname !== '/auth/callback' || req.headers.origin || req.socket.remoteAddress !== '127.0.0.1') { res.writeHead(400); res.end(failure); return; }
        const state = url.searchParams.get('state') ?? '';
        if (url.searchParams.getAll('state').length !== 1 || Buffer.byteLength(state) !== Buffer.byteLength(pending.state) || !timingSafeEqual(Buffer.from(state), Buffer.from(pending.state))) { res.writeHead(400); res.end(failure); return; }
        pending.consumed = true;
        void this.exclusive(async () => {
          try {
            if (this.pending !== pending) throw new AppError('CHATGPT_SIGNIN_EXPIRED');
            if (url.searchParams.has('error')) throw new AppError('CHATGPT_SIGNIN_DECLINED');
            for (const key of ['code', 'client_id']) if (url.searchParams.getAll(key).length > 1) throw new AppError('CHATGPT_SIGNIN_INVALID');
            const code = url.searchParams.get('code');
            const issued = url.searchParams.get('client_id');
            const clientId = ClientId.parse(issued ?? pending.clientId);
            if (!code || code.length > 8192 || pending.clientId && clientId !== pending.clientId) throw new AppError('CHATGPT_SIGNIN_INVALID');
            let tokens;
            try { tokens = await this.exchange({ grant_type: 'authorization_code', client_id: clientId, code, code_verifier: pending.verifier, redirect_uri: pending.redirect, resource: RESOURCE }); }
            catch (e) { if (!pending.account && e instanceof AppError && e.code === 'CHATGPT_SIGNIN_REQUIRED') { this.data.pendingClientId = clientId; await this.save(); } throw e; }
            await this.configuration();
            const { payload } = await jwtVerify(tokens.id_token, this.jwks!, { issuer: ISSUER, audience: clientId, algorithms: ['RS256', 'ES256'], requiredClaims: ['sub', 'exp', 'iat'], clockTolerance: 5 });
            if (payload.nonce !== pending.nonce || typeof payload.sub !== 'string' || !payload.sub || pending.account && payload.sub !== pending.account.subject) throw new AppError('CHATGPT_SIGNIN_INVALID');
            const existing = this.data.accounts.find(a => a.clientId === clientId);
            if (existing && existing.subject !== payload.sub) throw new AppError('CHATGPT_SIGNIN_INVALID');
            const record: Account = { clientId, subject: payload.sub, email: typeof payload.email === 'string' ? payload.email.slice(0, 320) : undefined, tokens, welcomed: existing?.welcomed ?? false };
            if (existing) this.data.accounts[this.data.accounts.indexOf(existing)] = record; else this.data.accounts.push(record);
            this.data.active = clientId; this.catalog = undefined; this.generation = randomUUID(); this.paused = false;
            if (this.data.pendingClientId === clientId) delete this.data.pendingClientId;
            await this.save(); this.lastError = this.permitted() ? undefined : 'PLAN_PERMISSION_REQUIRED';
            res.end(success);
          } catch (e) {
            this.lastError = e instanceof AppError ? e.code : 'CHATGPT_SIGNIN_INVALID';
            res.writeHead(400); res.end(failure);
          } finally { this.closePending(); }
        });
      });
      server.maxConnections = 8; server.setTimeout(45_000, socket => socket.destroy());
      await new Promise<void>((resolve, reject) => { server.once('error', reject); server.listen(0, '127.0.0.1', resolve); });
      const client = account?.clientId ?? this.data.pendingClientId;
      const pending: Pending = { state: randomBytes(32).toString('base64url'), nonce: randomBytes(32).toString('base64url'), verifier: randomBytes(48).toString('base64url'), redirect: `http://127.0.0.1:${(server.address() as { port: number }).port}/auth/callback`, clientId: client, account, server, consumed: false, timer: setTimeout(() => { this.lastError = 'CHATGPT_SIGNIN_EXPIRED'; this.closePending(); }, 300_000).unref() };
      this.pending = pending; this.lastError = undefined;
      const url = new URL(`${ISSUER}/api/accounts/authorize`);
      url.search = new URLSearchParams({ client_id: client ?? 'dynamic_agent_client', ext_agent_host_id: `urn:uuid:${this.data.hostId}`, response_type: 'code', redirect_uri: pending.redirect, scope: SCOPES, resource: RESOURCE, state: pending.state, nonce: pending.nonce, code_challenge_method: 'S256', code_challenge: createHash('sha256').update(pending.verifier).digest('base64url'), ...(!client ? { agent_name_hint: 'fathertongue' } : {}), ...(account?.tokens?.id_token ? { id_token_hint: account.tokens.id_token } : {}), ...(account?.email ? { login_hint: account.email } : {}), ...(account && !this.permitted(account) ? { prompt: 'consent' } : {}) }).toString();
      return { authorizationUrl: url.href };
    });
  }
  private closePending() { if (this.pending) { clearTimeout(this.pending.timer); this.pending.server.close(); this.pending = undefined; } }
  close() { this.closePending(); }
  async cancelSignIn() { return this.exclusive(async () => { this.closePending(); return { cancelled: true }; }); }
  private async exchange(parameters: Record<string, string>) {
    const response = await this.request(`${ISSUER}/api/accounts/oauth/token`, { method: 'POST', headers: { 'Content-Type': 'application/x-www-form-urlencoded' }, body: new URLSearchParams(parameters) });
    const value = await response.json().catch(() => ({}));
    if (!response.ok) {
      const code = typeof value.error === 'string' ? value.error : value.error?.code;
      const terminal = ['invalid_grant', 'invalid_refresh_token', 'token_expired', 'refresh_token_expired', 'refresh_token_invalidated', 'refresh_token_reused'].includes(code);
      throw new AppError(terminal ? 'CHATGPT_SIGNIN_REQUIRED' : 'CHATGPT_AUTH_UNAVAILABLE', 503, true);
    }
    const tokens = Tokens.parse(value);
    return { ...tokens, expiresAt: Date.now() + tokens.expires_in * 1000 };
  }
  async accessToken() {
    return this.exclusive(async () => {
      if (this.broken) throw new AppError('CHATGPT_STATE_UNWRITABLE', 503, true);
      const account = this.active();
      if (!this.permitted(account) || !account?.tokens) throw new AppError(this.unavailable(), 401, true);
      if (account.tokens.expiresAt > Date.now() + 60_000) return account.tokens.access_token;
      try {
        const tokens = await this.exchange({ grant_type: 'refresh_token', client_id: account.clientId, refresh_token: account.tokens.refresh_token, resource: RESOURCE });
        await this.configuration();
        const { payload } = await jwtVerify(tokens.id_token, this.jwks!, { issuer: ISSUER, audience: account.clientId, algorithms: ['RS256', 'ES256'], requiredClaims: ['sub', 'exp', 'iat'], clockTolerance: 5 });
        if (payload.sub !== account.subject) throw new AppError('CHATGPT_SIGNIN_INVALID', 503, true);
        account.tokens = tokens; await this.save();
        if (!this.permitted(account)) throw new AppError('PLAN_PERMISSION_REQUIRED', 403, true);
        return tokens.access_token;
      } catch (e) {
        if (e instanceof AppError && e.code === 'CHATGPT_SIGNIN_REQUIRED') { delete account.tokens; this.catalog = undefined; this.generation = randomUUID(); await this.save(); }
        throw e instanceof AppError ? e : new AppError('CHATGPT_AUTH_UNAVAILABLE', 503, true);
      }
    });
  }
  async models(force = false): Promise<PlanModel[]> {
    if (!this.permitted()) return [];
    if (!force && this.catalog && this.catalog.clientId === this.data.active && this.catalog.at > Date.now() - 300_000) return this.catalog.models;
    const clientId = this.data.active!;
    const generation = this.generation;
    const token = await this.accessToken();
    const response = await this.request(`${RESOURCE}/models`, { headers: { Authorization: `Bearer ${token}` } });
    if (!response.ok) {
      const error = response.status === 401 ? 'CHATGPT_SIGNIN_REQUIRED' : 'CHATGPT_MODELS_UNAVAILABLE';
      if (generation === this.generation) this.lastError = error;
      throw new AppError(error, 503, true);
    }
    const value = z.object({ models: z.array(z.object({ slug: Model, display_name: z.string().min(1).max(200), visibility: z.string() })).max(500) }).parse(await response.json());
    if (generation !== this.generation || this.data.active !== clientId) throw new AppError('CHATGPT_ACCOUNT_CHANGED', 409, true);
    const models = value.models.filter(m => m.visibility === 'list').map(({ slug, display_name }) => ({ slug, display_name }));
    if (this.lastError === 'CHATGPT_MODELS_UNAVAILABLE' || this.lastError === 'CHATGPT_SIGNIN_REQUIRED') this.lastError = undefined;
    this.catalog = { clientId, at: Date.now(), models };
    return models;
  }
  async select(clientId: string) { return this.exclusive(async () => { if (this.pending) throw new AppError('CHATGPT_SIGNIN_PENDING'); if (!this.data.accounts.some(a => a.clientId === clientId)) throw new AppError('INVALID_REQUEST'); this.data.active = clientId; this.catalog = undefined; this.generation = randomUUID(); this.paused = false; this.lastError = undefined; await this.save(); return { selected: true }; }); }
  async welcome() { return this.exclusive(async () => { const account = this.active(); if (account) { account.welcomed = true; await this.save(); } return { saved: true }; }); }
  resume() { this.paused = false; this.lastError = undefined; return { resumed: true }; }
  async signOut() {
    return this.exclusive(async () => {
      this.closePending(); const account = this.active(); let revoked = !account?.tokens;
      if (account?.tokens) {
        try {
          const { revocation_endpoint } = await this.configuration();
          for (let attempt = 0; attempt < 2; attempt++) {
            try { const response = await this.request(revocation_endpoint, { method: 'POST', headers: { 'Content-Type': 'application/x-www-form-urlencoded' }, body: new URLSearchParams({ token: account.tokens.refresh_token, token_type_hint: 'refresh_token', client_id: account.clientId }) }); revoked = response.status === 200; if (revoked || response.status < 500) break; } catch { /* Clear locally even when remote revocation cannot be confirmed. */ }
            if (attempt === 0) await new Promise(resolve => setTimeout(resolve, 250));
          }
        } catch { /* Show the unconfirmed remote revocation to the user. */ }
        delete account.tokens; await this.save();
      }
      this.catalog = undefined; this.generation = randomUUID(); this.paused = false; this.lastError = revoked ? undefined : 'CHATGPT_REVOCATION_UNCONFIRMED';
      return { signedOut: true, revoked };
    });
  }
}
