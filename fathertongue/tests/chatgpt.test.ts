import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, rm, readFile, stat, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createHash } from 'node:crypto';
import { generateKeyPair, SignJWT, exportJWK } from 'jose';
import { nativePlan } from '../server/src/native-plan.ts';
import { ChatGPT } from '../server/src/chatgpt.ts';
import { ChatGPTTranslator } from '../server/src/plan.ts';
import { Budget } from '../server/src/budget.ts';
import { Jobs } from '../server/src/jobs.ts';
import { authMode } from '../server/src/config.ts';
import { requestId } from '../shared/protocol.ts';

const keys = await generateKeyPair('RS256');
const jwk = { ...await exportJWK(keys.publicKey), kid: 'test-key', alg: 'RS256', use: 'sig' };
const json = (value: unknown, status = 200) => new Response(JSON.stringify(value), { status, headers: { 'Content-Type': 'application/json' } });
const input = () => ({ requestId: requestId(), model: 'account-model', targetLanguage: 'ja' as const, segments: [{ id: 's0', text: 'Keep the source intact.' }] });
const finalResponse = { id: 'resp_test', object: 'response', model: 'account-model', status: 'completed', output: [{ type: 'message', role: 'assistant', content: [{ type: 'output_text', text: '{"translations":[{"id":"s0","text":"原文を保持してください。"}]}', annotations: [] }] }], usage: { input_tokens: 40, output_tokens: 20 } };
const sse = (events: unknown[]) => new Response(events.map(data => `data: ${JSON.stringify(data)}\n\n`).join(''), { headers: { 'Content-Type': 'text/event-stream', 'x-request-id': 'req_test' } });

async function fixture(fn: (f: Awaited<ReturnType<typeof makeFixture>>) => Promise<void>) {
  const f = await makeFixture();
  try { await fn(f); } finally { f.session.close(); await rm(f.directory, { recursive: true, force: true }); }
}
async function makeFixture() {
  const directory = await mkdtemp(join(tmpdir(), 'fathertongue-oauth-'));
  const state = { url: new URL('https://example.invalid'), scope: 'openid profile email offline_access resource.invoke chatgpt.tokens.use.direct', subject: 'subject-one', email: 'same@example.test', clientId: 'oaiapp_first', nonce: undefined as string | undefined, issuer: 'https://auth.openai.com', audience: undefined as string | undefined, expired: false, wrongKey: false, codeError: '', refreshError: '', refreshNetworkError: false, response: () => sse([{ type: 'response.completed', response: finalResponse }]) };
  const requests: { url: string; body: any; auth?: string | null }[] = [];
  const network: typeof fetch = async (value, init) => {
    const url = String(value);
    const body = init?.body instanceof URLSearchParams ? Object.fromEntries(init.body) : init?.body ? JSON.parse(String(init.body)) : undefined;
    requests.push({ url, body, auth: new Headers(init?.headers).get('authorization') });
    if (url.endsWith('/openid-configuration')) return json({ issuer: 'https://auth.openai.com', jwks_uri: 'https://auth.openai.com/.well-known/jwks.json', revocation_endpoint: 'https://auth.openai.com/revoke' });
    if (url.endsWith('/jwks.json')) return json({ keys: [jwk] });
    if (url.endsWith('/oauth/token')) {
      if (body.grant_type === 'authorization_code' && state.codeError) return json({ error: state.codeError }, 400);
      if (body.grant_type === 'refresh_token') {
        if (state.refreshNetworkError) throw new Error('network down');
        if (state.refreshError) return json({ error: state.refreshError }, 400);
        assert.equal(body.client_id, state.clientId); assert.equal(body.scope, undefined); assert.equal(body.resource, 'https://api.openai.com/v1');
      } else {
        assert.equal(body.redirect_uri, state.url.searchParams.get('redirect_uri'));
        assert.equal(createHash('sha256').update(body.code_verifier).digest('base64url'), state.url.searchParams.get('code_challenge'));
        assert.equal(body.client_id, state.clientId); assert.equal(body.client_secret, undefined);
      }
      const key = state.wrongKey ? (await generateKeyPair('RS256')).privateKey : keys.privateKey;
      const token = await new SignJWT({ nonce: state.nonce ?? state.url.searchParams.get('nonce'), email: state.email }).setProtectedHeader({ alg: 'RS256', kid: 'test-key' }).setIssuer(state.issuer).setAudience(state.audience ?? state.clientId).setSubject(state.subject).setIssuedAt().setExpirationTime(state.expired ? Math.floor(Date.now() / 1000) - 60 : '1h').sign(key);
      return json({ access_token: 'access-secret', refresh_token: body.grant_type === 'refresh_token' ? 'refresh-replacement' : 'refresh-secret', id_token: token, token_type: 'Bearer', expires_in: 3600, scope: state.scope });
    }
    if (url.endsWith('/models')) return json({ models: [{ slug: 'hidden-model', display_name: 'Hidden', visibility: 'hide' }, { slug: 'account-model', display_name: 'Account Model', visibility: 'list' }] });
    if (url.endsWith('/responses')) return state.response();
    if (url.endsWith('/revoke')) return new Response(null, { status: 200 });
    throw new Error(`Unexpected mock endpoint ${url}`);
  };
  const session = await ChatGPT.load(directory, network);
  const begin = async (clientId?: string) => { state.url = new URL((await session.begin(clientId)).authorizationUrl); return state.url; };
  const callback = async (overrides: Record<string, string> = {}) => {
    const url = new URL(state.url.searchParams.get('redirect_uri')!);
    url.search = new URLSearchParams({ code: 'one-time-code', state: state.url.searchParams.get('state')!, client_id: state.clientId, ...overrides }).toString();
    return fetch(url);
  };
  const login = async (clientId?: string) => { await begin(clientId); const response = await callback(); assert.equal(response.status, 200, await response.text()); };
  return { directory, state, session, requests, network, begin, callback, login };
}

test('ChatGPT is the default, even when an API key exists; API mode requires explicit opt-in', () => {
  const previous = process.env.FATHERTONGUE_AUTH_MODE;
  try { delete process.env.FATHERTONGUE_AUTH_MODE; assert.equal(authMode(), 'chatgpt'); process.env.FATHERTONGUE_AUTH_MODE = 'api'; assert.equal(authMode(), 'api'); process.env.FATHERTONGUE_AUTH_MODE = 'other'; assert.throws(authMode, /INVALID_AUTH_MODE/); }
  finally { if (previous === undefined) delete process.env.FATHERTONGUE_AUTH_MODE; else process.env.FATHERTONGUE_AUTH_MODE = previous; }
});
test('a confirmed plan rate limit retains Retry-After through the job result without retrying', async () => fixture(async f => {
  await f.login();
  f.state.response = () => new Response(JSON.stringify({ error: { code: 'rate_limit_exceeded', message: 'Try later' } }), { status: 429, headers: { 'Content-Type': 'application/json', 'Retry-After': '12' } });
  const budget = await Budget.load(f.directory, 0n, 'chatgpt');
  const jobs = new Jobs(budget, new ChatGPTTranslator(f.session));
  const job = input(); const before = Date.now();
  await jobs.start(job);
  while (jobs.current) await new Promise(r => setTimeout(r, 10));
  const result = jobs.result(job.requestId);
  assert.equal(result.status, 'failed'); assert.equal(result.error, 'UPSTREAM_RATE_LIMITED');
  assert.ok(result.retryAt! >= before + 12_000 && result.retryAt! <= Date.now() + 12_000);
  assert.equal(f.requests.filter(r => r.url.endsWith('/responses')).length, 1);
}));
test('dynamic registration uses PKCE, nonce, stable host, issued client ID and private server-only tokens', async () => fixture(async f => {
  const url = await f.begin();
  assert.equal(url.searchParams.get('client_id'), 'dynamic_agent_client'); assert.equal(url.searchParams.get('agent_name_hint'), 'fathertongue');
  assert.equal(f.session.ready(), false);
  assert.equal((await f.callback({ state: 'あ'.repeat(43) })).status, 400);
  assert.equal(f.requests.filter(r => r.url.endsWith('/oauth/token')).length, 0);
  assert.equal((await f.callback()).status, 200);
  assert.equal(f.session.ready(), true);
  const status = JSON.stringify(f.session.status()); assert.ok(!status.includes('secret')); assert.ok(!status.includes('id_token'));
  assert.equal((await stat(join(f.directory, 'chatgpt.json'))).mode & 0o777, 0o600);
  const reloaded = await ChatGPT.load(f.directory, f.network);
  try {
    const later = new URL((await reloaded.begin('oaiapp_first')).authorizationUrl);
    assert.equal(later.searchParams.get('client_id'), 'oaiapp_first'); assert.equal(later.searchParams.get('agent_name_hint'), null);
    assert.equal(later.searchParams.get('ext_agent_host_id'), url.searchParams.get('ext_agent_host_id'));
    assert.notEqual(later.searchParams.get('state'), url.searchParams.get('state'));
    assert.ok(later.searchParams.get('id_token_hint'));
  } finally { reloaded.close(); }
}));
test('Mac sign-in uses the UI language only for the local result, with plain text on success and failure', async () => fixture(async f => {
  const native = nativePlan(new ChatGPTTranslator(f.session), () => false);
  const success = 'Connexion réussie. Revenez aux réglages de fathertongue.';
  const failure = 'تعذّر تسجيل الدخول. عُد إلى إعدادات fathertongue.';
  const result = await native.execute({ id: crypto.randomUUID(), action: 'signin', success, failure }) as { authorizationUrl: string };
  f.state.url = new URL(result.authorizationUrl);
  assert.ok(!decodeURIComponent(result.authorizationUrl).includes(success));
  const rejected = await f.callback({ state: 'invalid' });
  assert.equal(rejected.status, 400);
  assert.match(rejected.headers.get('Content-Type')!, /^text\/plain/);
  assert.equal(await rejected.text(), failure);
  const accepted = await f.callback();
  assert.equal(accepted.status, 200);
  assert.match(accepted.headers.get('Content-Type')!, /^text\/plain/);
  assert.equal(await accepted.text(), success);
  assert.ok(f.session.ready());
  const next = await native.execute({ id: crypto.randomUUID(), action: 'signin', success, failure }) as { authorizationUrl: string };
  f.state.url = new URL(next.authorizationUrl);
  const declined = await f.callback({ error: 'access_denied' });
  assert.equal(declined.status, 400);
  assert.equal(await declined.text(), failure);
  assert.ok(f.session.ready());
}));

test('identity signature, issuer, audience, expiration and nonce are all verified before enabling inference', async () => {
  for (const invalid of [{ nonce: 'wrong' }, { issuer: 'https://evil.test' }, { audience: 'oaiapp_other' }, { expired: true }, { wrongKey: true }]) await fixture(async f => {
    Object.assign(f.state, invalid); await f.begin(); assert.equal((await f.callback()).status, 400); assert.equal(f.session.ready(), false); assert.equal(f.session.status().signedIn, false);
  });
});
test('declined consent and missing plan scope do not enable inference; reauthorization retains registration', async () => fixture(async f => {
  await f.begin(); assert.equal((await f.callback({ error: 'access_denied' })).status, 400); assert.equal(f.session.ready(), false);
  assert.equal(f.requests.filter(r => r.url.endsWith('/oauth/token')).length, 0);
  f.state.scope = 'openid profile email offline_access resource.invoke'; await f.login();
  assert.equal(f.session.status().signedIn, true); assert.equal(f.session.ready(), false);
  assert.deepEqual(await f.session.models(), []);
  const later = await f.begin('oaiapp_first'); assert.equal(later.searchParams.get('prompt'), 'consent');
  await f.session.cancelSignIn();
}));
test('reauthorization cannot change the registered client or verified subject', async () => fixture(async f => {
  await f.login(); await f.begin('oaiapp_first'); assert.equal((await f.callback({ client_id: 'oaiapp_other' })).status, 400);
  await f.begin('oaiapp_first'); f.state.subject = 'other-subject'; assert.equal((await f.callback()).status, 400);
  assert.equal(f.session.status().activeClientId, 'oaiapp_first'); assert.equal(f.session.status().signedIn, true);
}));
test('refreshes serialize, atomically rotate credentials, preserve transient failures and clear terminal failures', async () => fixture(async f => {
  await f.login(); f.session.close();
  const path = join(f.directory, 'chatgpt.json');
  const expire = async () => { const data = JSON.parse(await readFile(path, 'utf8')); data.accounts[0].tokens.expiresAt = Date.now() - 1; await writeFile(path, JSON.stringify(data), { mode: 0o600 }); return ChatGPT.load(f.directory, f.network); };
  const renewed = await expire();
  await Promise.all([renewed.accessToken(), renewed.accessToken(), renewed.accessToken()]);
  assert.equal(f.requests.filter(r => r.body?.grant_type === 'refresh_token').length, 1);
  assert.equal(JSON.parse(await readFile(path, 'utf8')).accounts[0].tokens.refresh_token, 'refresh-replacement');
  f.state.refreshNetworkError = true; const transient = await expire(); await assert.rejects(transient.accessToken(), /CHATGPT_AUTH_UNAVAILABLE/); assert.equal(transient.status().signedIn, true);
  f.state.refreshNetworkError = false; f.state.refreshError = 'invalid_grant'; const terminal = await expire(); await assert.rejects(terminal.accessToken(), /CHATGPT_SIGNIN_REQUIRED/); assert.equal(terminal.status().signedIn, false); assert.equal(terminal.status().activeClientId, 'oaiapp_first');
}));
test('accounts with identical email stay separate; logout revokes and preserves the registration', async () => fixture(async f => {
  await f.login(); f.state.clientId = 'oaiapp_second'; f.state.subject = 'subject-two'; await f.login();
  assert.equal(f.session.status().accounts.length, 2); assert.equal(f.session.status().activeClientId, 'oaiapp_second');
  await f.session.select('oaiapp_first'); assert.equal(f.session.status().activeClientId, 'oaiapp_first');
  await f.session.welcome(); assert.equal(f.session.status().welcome, false);
  const result = await f.session.signOut(); assert.equal(result.revoked, true); assert.equal(f.session.status().signedIn, false);
  const revoke = f.requests.find(r => r.url.endsWith('/revoke'))!; assert.equal(revoke.body.client_id, 'oaiapp_first'); assert.equal(revoke.body.token_type_hint, 'refresh_token');
  assert.equal(f.session.status().accounts.length, 2); assert.equal(f.session.status().accounts[1]!.signedIn, true);
  const next = await f.begin('oaiapp_first'); assert.equal(next.searchParams.get('id_token_hint'), null);
}));
test('plan translation uses the live visible catalog, public Responses SSE, supported fields and completed output only', async () => fixture(async f => {
  await f.login(); const translator = new ChatGPTTranslator(f.session);
  assert.deepEqual(await f.session.models(), [{ slug: 'account-model', display_name: 'Account Model' }]);
  await assert.rejects(translator.translate({ ...input(), model: 'hidden-model' }, new AbortController().signal), /MODEL_UNAVAILABLE/);
  const budget = await Budget.load(f.directory, 0n, 'chatgpt'); const jobs = new Jobs(budget, translator); const job = input();
  await jobs.start(job); while (jobs.current) await new Promise(r => setTimeout(r, 5));
  const result = jobs.result(job.requestId); assert.equal(result.status, 'completed'); assert.equal(result.estimatedCostUsd, undefined); assert.equal(budget.spent(), 0n);
  const sent = f.requests.find(r => r.url.endsWith('/responses'))!; assert.equal(sent.auth, 'Bearer access-secret'); assert.equal(sent.body.stream, true); assert.equal(sent.body.store, false); assert.ok(Array.isArray(sent.body.input));
  assert.equal(sent.body.reasoning, undefined); // Do not assume capabilities of an unknown catalog model.
  for (const field of ['max_output_tokens', 'service_tier', 'temperature', 'previous_response_id', 'prompt', 'tools']) assert.equal(sent.body[field], undefined);
  assert.ok(!f.requests.some(r => r.url.includes('input_tokens') || r.url.includes('backend-api')));
}));
test('ChatGPT translation explicitly uses the lowest supported effort for known GPT-6 models', async () => fixture(async f => {
  await f.login();
  const efforts = { 'gpt-6-luna': 'none', 'gpt-6-sol': 'none', 'gpt-6.1-sol': 'low', 'gpt-6-astra': 'low' };
  f.session.models = async () => Object.keys(efforts).map(slug => ({ slug, display_name: slug }));
  const translator = new ChatGPTTranslator(f.session);
  for (const [model, effort] of Object.entries(efforts)) {
    assert.equal((await translator.translate({ ...input(), model }, new AbortController().signal)).valid, true);
    assert.deepEqual(f.requests.filter(r => r.url.endsWith('/responses')).at(-1)!.body.reasoning, { effort });
  }
}));
test('a usage-limit event after streaming starts pauses plan jobs and never falls back to API billing', async () => fixture(async f => {
  await f.login(); f.state.response = () => sse([{ type: 'response.output_text.delta', delta: 'partial' }, { type: 'response.failed', response: { error: { code: 'subscription_sharing_usage_limit_exceeded' } } }]);
  const translator = new ChatGPTTranslator(f.session); const budget = await Budget.load(f.directory, 0n, 'chatgpt'); const jobs = new Jobs(budget, translator); const job = input();
  await jobs.start(job); while (jobs.current) await new Promise(r => setTimeout(r, 5));
  assert.equal(jobs.result(job.requestId).error, 'PLAN_LIMIT_REACHED'); assert.equal(jobs.result(job.requestId).translations, undefined); assert.equal(f.session.status().paused, true);
  await assert.rejects(jobs.start(input()), /PLAN_LIMIT_REACHED/);
  assert.equal(f.requests.filter(r => r.url.endsWith('/responses')).length, 1); assert.equal(budget.blocked(), false);
  f.session.resume(); assert.equal(translator.ready(), true);
}));
test('interrupted plan streams remain unknown and cannot replay an ID, without requiring dollar reconciliation', async () => fixture(async f => {
  await f.login(); f.state.response = () => sse([{ type: 'response.output_text.delta', output_index: 0, content_index: 0, delta: finalResponse.output[0]!.content[0]!.text }]);
  const budget = await Budget.load(f.directory, 0n, 'chatgpt'); const jobs = new Jobs(budget, new ChatGPTTranslator(f.session)); const job = input();
  await jobs.start(job); while (jobs.current) await new Promise(r => setTimeout(r, 5));
  assert.equal(jobs.result(job.requestId).status, 'unknown'); assert.equal(jobs.result(job.requestId).error, 'PLAN_RESPONSE_UNKNOWN');
  const loaded = await Budget.load(f.directory, 0n, 'chatgpt'); assert.equal(loaded.blocked(), false);
  await assert.rejects(new Jobs(loaded, new ChatGPTTranslator(f.session)).start(job), /REQUEST_ALREADY_ACCEPTED/);
}));

test('plan streams assemble text before a text-free completed envelope and validate the full result', async () => fixture(async f => {
  await f.login();
  const text = finalResponse.output[0]!.content[0]!.text;
  f.state.response = () => sse([
    { type: 'response.output_text.delta', output_index: 0, content_index: 0, delta: text.slice(0, 24) },
    { type: 'response.output_text.delta', output_index: 0, content_index: 0, delta: text.slice(24) },
    { type: 'response.output_text.done', output_index: 0, content_index: 0, text },
    { type: 'response.completed', response: { ...finalResponse, output: [] } }
  ]);
  const result = await new ChatGPTTranslator(f.session).translate(input(), new AbortController().signal);
  assert.equal(result.valid, true);
  assert.equal(result.translations?.[0]?.text, '原文を保持してください。');
  assert.equal(f.requests.filter(r => r.url.endsWith('/responses')).length, 1);
}));

test('done-only text works, while malformed or mismatched streamed translations stay invalid', async () => fixture(async f => {
  await f.login();
  const adapter = new ChatGPTTranslator(f.session);
  for (const [text, valid] of [
    [finalResponse.output[0]!.content[0]!.text, true],
    ['{"translations":[{"id":"wrong","text":"訳文"}]}', false],
    ['not JSON', false]
  ] as const) {
    f.state.response = () => sse([{ type: 'response.output_text.done', output_index: 0, content_index: 0, text }, { type: 'response.completed', response: { ...finalResponse, output: [] } }]);
    assert.equal((await adapter.translate(input(), new AbortController().signal)).valid, valid);
  }
}));

test('an expired first authorization code retains its issued registration for the next attempt', async () => fixture(async f => {
  f.state.codeError = 'invalid_grant'; await f.begin(); assert.equal((await f.callback()).status, 400);
  assert.equal(f.session.status().signedIn, false);
  f.state.codeError = ''; const retry = await f.begin(); assert.equal(retry.searchParams.get('client_id'), 'oaiapp_first'); assert.equal(retry.searchParams.get('agent_name_hint'), null);
  assert.equal((await f.callback()).status, 200); assert.equal(f.session.ready(), true);
}));

test('Mac text and dictation use the signed-in plan over the private pipe, with no browser identity or screen context', async () => fixture(async f => {
  let webBusy = false;
  const mac = nativePlan(new ChatGPTTranslator(f.session), () => webBusy);
  const command = (action: string) => ({ id: crypto.randomUUID(), action });
  await f.login();
  const generation = f.session.generation;
  const result = await mac.execute(command('refresh'));
  assert.equal('generation' in result && result.generation, generation);
  assert.equal('models' in result && result.models?.[0]?.slug, 'account-model');
  const payload = { generation, source: 'en', model: 'account-model', text: 'Did the city wake up?' };
  const translate = { ...payload, ...command('translate'), target: 'ja' };
  await assert.rejects(mac.execute({ ...translate, screen: 'unrelated' }));
  await assert.rejects(mac.execute({ ...translate, generation: crypto.randomUUID() }), /CHATGPT_ACCOUNT_CHANGED/);
  await assert.rejects(mac.execute({ ...translate, model: 'fake-model' }), /MODEL_UNAVAILABLE/);
  assert.equal(f.requests.filter(r => r.url.endsWith('/responses')).length, 0);
  f.state.response = () => sse([
    { type: 'response.output_text.delta', output_index: 0, content_index: 0, delta: '街は目を覚ましましたか？' },
    { type: 'response.completed', response: { ...finalResponse, output: [] } }
  ]);
  assert.deepEqual(await mac.execute(translate), { text: '街は目を覚ましましたか？' });
  assert.deepEqual(await mac.execute({ ...payload, ...command('edit'), style: 'Natural.' }), { text: '街は目を覚ましましたか？' });
  const sent = f.requests.filter(r => r.url.endsWith('/responses'));
  assert.equal(sent.length, 2);
  for (const item of sent) {
    assert.deepEqual(JSON.parse(item.body.input[0].content), { text: payload.text });
    assert.equal(item.body.store, false);
  }
  assert.match(sent[0]!.body.instructions, /from en to ja/);
  assert.match(sent[1]!.body.instructions, /Natural/);
  assert.doesNotMatch(JSON.stringify(f.session.browserStatus()), /clientId|subject|email|access-secret|same@example|oaiapp_/);
  webBusy = true;
  await assert.rejects(mac.execute(command('signout')), /SERVER_BUSY/);
  webBusy = false;
  await mac.execute(command('signout'));
  assert.notEqual(f.session.generation, generation);
  await assert.rejects(mac.execute(translate), /CHATGPT_ACCOUNT_CHANGED/);
  assert.equal(f.requests.filter(r => r.url.endsWith('/responses')).length, 2);
}));
