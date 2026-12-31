import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, readFile, rm, stat, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { spawnSync } from 'node:child_process';
import type { IncomingMessage } from 'node:http';
import { authenticate, digest } from '../server/src/auth.ts';
import { budgetAmount } from '../server/src/config.ts';
import { OpenAITranslator } from '../server/src/openai.ts';

test('pairing stores only the digest with private permissions, rotates it, and respects a live lock', async () => {
  const directory = await mkdtemp(join(tmpdir(), 'fathertongue-pair-'));
  const run = (...args: string[]) => spawnSync(process.execPath, ['--experimental-strip-types', resolve('server/src/cli.ts'), ...args], { env: { ...process.env, FATHERTONGUE_STATE_DIR: directory }, encoding: 'utf8' });
  try {
    const first = run('pair', '--extension-id', 'a'.repeat(32)); assert.equal(first.status, 0);
    const token = first.stdout.split('\n').find(line => /^[\w-]{43}$/.test(line))!;
    assert.ok(token);
    const path = join(directory, 'auth.json'), text = await readFile(path, 'utf8');
    assert.equal(text.includes(token), false); assert.equal(JSON.parse(text).tokenHash, digest(token));
    assert.equal((await stat(path)).mode & 0o777, 0o600); assert.equal((await stat(directory)).mode & 0o777, 0o700);
    const denied = run('pair', '--extension-id', 'b'.repeat(32), '--add');
    assert.equal(denied.status, 1); assert.match(denied.stderr, /EXTENSION_ID_MISMATCH/);
    assert.equal(await readFile(path, 'utf8'), text);
    const extra = run('pair', '--extension-id', 'a'.repeat(32), '--add');
    assert.equal(extra.status, 0);
    const added = extra.stdout.split('\n').find(line => /^[\w-]{43}$/.test(line))!;
    const paired = await readFile(path, 'utf8'), config = JSON.parse(paired);
    assert.ok(added && added !== token);
    assert.equal(paired.includes(added), false);
    assert.deepEqual(config.additionalTokenHashes, [digest(added)]);
    for (const value of [token, added]) authenticate({ headers: { host: '127.0.0.1:49321', origin: `chrome-extension://${'a'.repeat(32)}`, authorization: `Bearer ${value}` } } as IncomingMessage, config);
    const second = run('pair', '--extension-id', 'b'.repeat(32)); assert.equal(second.status, 0);
    const rotated = await readFile(path, 'utf8'); assert.notEqual(rotated, text); assert.equal(JSON.parse(rotated).additionalTokenHashes, undefined);
    await writeFile(join(directory, 'server.lock'), String(process.pid), { mode: 0o600 });
    const locked = run('pair', '--extension-id', 'c'.repeat(32)); assert.equal(locked.status, 1); assert.match(locked.stderr, /SERVER_LOCKED/);
    assert.equal(await readFile(path, 'utf8'), rotated);
  } finally { await rm(directory, { recursive: true, force: true }); }
});
test('money parsing is exact and reconciliation permits confirmed zero cost', () => {
  assert.equal(budgetAmount('0.000000001'), 1n); assert.equal(budgetAmount('5'), 5_000_000_000n);
  assert.equal(budgetAmount('0.00', true), 0n); assert.throws(() => budgetAmount('0.00'));
  assert.throws(() => budgetAmount('1e6')); assert.throws(() => budgetAmount('-1'));
});
test('SDK diagnostics cannot be enabled through the OpenAI logging environment setting', () => {
  assert.equal(new OpenAITranslator('test-key').client?.logLevel, 'off');
});
