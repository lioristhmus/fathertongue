// Run after npm run build with node --experimental-transform-types scripts/check-laya.mjs
import assert from 'node:assert/strict';
import { Laya,routePage } from '../server/src/laya.ts';
import { PlamoTranslator } from '../server/src/plamo.ts';
import { MacOSTranslator } from '../server/src/macos.ts';
import { LAYA_MODEL,requestId } from '../shared/protocol.ts';
const apple = new MacOSTranslator(process.cwd()+'/dist/server/macos-worker');
const plamo = new PlamoTranslator(process.cwd()+'/dist/server/plamo-worker.py');
const laya = new Laya();
const segments = ['Good morning! How are you today?',
  'This week the company announced that sales had risen by ten percent.',
  'We perform a blow-up along a smooth center to resolve the singularity.']
  .map((text,i) => ({text,id:'s'+i,sourceLanguage:'en'}));
try {
  assert.ok(laya.ready() && apple.ready() && plamo.ready() && plamo.ready('plamo-3-translate-2b-local'));
  const result = await routePage({model:LAYA_MODEL,requestId:requestId(),segments,targetLanguage:'ja'},
    AbortSignal.timeout(55000), laya, apple, plamo);
  console.log(result);
  assert.deepEqual(result.translations.map(x => x.id), segments.map(x => x.id));
  assert.ok(result.translations.every(x => /[ぁ-んァ-ン一-龯]/u.test(x.text)));
} finally {
  plamo.close();
  laya.close();
}
