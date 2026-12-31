import assert from 'node:assert/strict';
import { mkdirSync, mkdtempSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { initialPreferences, PLAMO_DEFAULT, TARGET_LANGUAGES } from '../shared/protocol.ts';

test('new profiles start locally without permission to send text or translate automatically', () => {
  for (const language of Object.keys(TARGET_LANGUAGES)) {
    const prefs = initialPreferences(language.toUpperCase() + '-region');
    assert.equal(prefs.targetLanguage, language);
    assert.equal(prefs.autoTargetLanguage, language);
    assert.equal(prefs.engine, 'macos');
    assert.equal(prefs.consent, false);
    assert.equal(prefs.autoTranslate, false);
  }
  assert.equal(initialPreferences('zh_Hant').targetLanguage, 'zh');
  assert.equal(initialPreferences('xx').targetLanguage, 'en');
});

test('PLaMo needs a matching local agreement for catalog files and shared snapshots', {
  skip: process.platform !== 'darwin' || process.arch !== 'arm64'
}, async t => {
  const home = mkdtempSync(join(tmpdir(), 'first run '));
  const old = process.env.HOME;
  t.after(() => {
    if (old === undefined) delete process.env.HOME;
    else process.env.HOME = old;
    rmSync(home, { recursive: true, force: true });
  });
  process.env.HOME = home;
  const { PlamoTranslator } = await import('../server/src/plamo.ts');
  const catalog = join(home, 'Library/Application Support/fathertongue');
  const bin = join(catalog, 'PLaMo Runtime/bin');
  const model = join(catalog, 'Translation Models/plamo08');
  const worker = new PlamoTranslator('server/src/plamo-worker.py');
  assert.equal(worker.ready(), false);
  mkdirSync(bin, { recursive: true });
  mkdirSync(model, { recursive: true });
  writeFileSync(join(bin, 'python'), '', { mode: 0o700 });
  for (const file of ['config.json', 'tokenizer.jsonl', 'tokenizer_config.json', 'chat_template.jinja',
                      'tokenization_plamo.py', 'modeling_plamo_mlx.py', 'model.safetensors']) {
    writeFileSync(join(model, file), '');
  }
  assert.equal(worker.ready(), false);
  writeFileSync(join(model, '.ready'), '');
  assert.equal(worker.ready(PLAMO_DEFAULT), false);
  const rev = '1e4243070fec9e40810240f894b60a86c792fc10';
  const name = 'pfnet--plamo-3-translate-0.8b-MLX-4bit';
  const dir = join(catalog, 'Model Agreements');
  const file = join(dir, name + '@' + rev + '.txt');
  mkdirSync(dir);
  writeFileSync(file, 'obsolete');
  assert.equal(worker.ready(), false);
  writeFileSync(file, 'plamo-2026-11-17-v1');
  assert.equal(worker.ready(), false);
  const metadata = join(model, '.cache/huggingface/download');
  mkdirSync(metadata, { recursive: true });
  const stamp = join(metadata, 'model.safetensors.metadata');
  writeFileSync(stamp, 'wrong-revision');
  assert.equal(worker.ready(), false);
  writeFileSync(stamp, rev + '\nmetadata');
  assert.equal(worker.ready(), true);
  writeFileSync(join(model, '.ready'), 'old');
  assert.equal(worker.ready(), false);
  writeFileSync(join(model, '.ready'), rev);
  assert.equal(worker.ready(PLAMO_DEFAULT), true);
  const shared = join(home, '.cache/huggingface/hub', 'models--' + name, 'snapshots', rev);
  mkdirSync(shared, {recursive: true});
  for (const path of readdirSync(model)) if (!path.startsWith('.')) writeFileSync(join(shared, path), '');
  rmSync(join(model, '.ready'));
  assert.equal(worker.ready(), true);
  rmSync(file);
  assert.equal(worker.ready(), false);
  writeFileSync(file, 'plamo-2026-11-17-v1');
  rmSync(join(shared, 'config.json'));
  writeFileSync(join(model, '.ready'), '');
  assert.equal(worker.ready('plamo-3-translate-2b-local'), false);
  rmSync(join(model, 'model.safetensors'));
  assert.equal(worker.ready(), false);
});
