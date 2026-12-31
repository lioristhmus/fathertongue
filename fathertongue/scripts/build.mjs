import { build } from 'esbuild';
import { mkdir, copyFile, cp, rm } from 'node:fs/promises';
import { execFileSync } from 'node:child_process';
await mkdir('dist/extension', { recursive: true });
await build({ entryPoints: ['extension/src/background.ts', 'extension/src/appearance.ts', 'extension/src/popup.ts', 'extension/src/options.ts', 'extension/src/player.ts'], bundle: true, minify: true, outdir: 'dist/extension', format: 'esm', platform: 'browser', target: 'chrome120' });
await build({ entryPoints: ['extension/src/content.ts', 'extension/src/captions.ts'], bundle: true, minify: true, outdir: 'dist/extension', format: 'iife', platform: 'browser', target: 'chrome120' });
await build({ entryPoints: ['server/src/index.ts', 'server/src/cli.ts'], bundle: true, outdir: 'dist/server', outExtension: { '.js': '.mjs' }, format: 'esm', platform: 'node', target: 'node22', packages: 'external' });
await copyFile('server/src/plamo-worker.py', 'dist/server/plamo-worker.py');
const macWorker = 'dist/server/macos-worker';
await rm(macWorker, { force: true });
if (process.platform === 'darwin') {
  let sdkVersion = '';
  try { sdkVersion = execFileSync('xcrun', ['--show-sdk-version'], { stdio: ['ignore', 'pipe', 'ignore'], encoding: 'utf8' }); }
  catch { /* Other translation engines can build without the Apple SDK. */ }
  const [major, minor] = sdkVersion.trim().split('.').map(Number);
  if (major > 26 || major === 26 && minor >= 4) {
    const arch = process.arch === 'arm64' ? 'arm64' : 'x86_64';
    execFileSync('xcrun', ['swiftc', '-O', '-parse-as-library', '-target', `${arch}-apple-macosx26.0`, '-module-cache-path', 'node_modules/.cache/fathertongue-swift', 'server/src/macos-worker.swift', '-o', macWorker], { stdio: 'inherit' });
  }
}
for (const name of ['manifest.json', 'INSTALL.txt', 'appearance.html', 'popup.html', 'options.html', 'ui.css', 'popup.css', 'player.css', 'player.html']) await copyFile(`extension/${name}`, `dist/extension/${name}`);
for (const name of ['youtube.js', 'youtube.css', 'video.html', 'native.html', 'pcm-worklet.js', 'video.js', 'native.js', 'video-source.js', 'native-source.js']) await rm(`dist/extension/${name}`, { force: true });
await cp('extension/icons', 'dist/extension/icons', { recursive: true });
await copyFile('../LICENSE', 'dist/extension/LICENSE.txt');
await copyFile('node_modules/zod/LICENSE', 'dist/extension/THIRD_PARTY_NOTICES.txt');
console.log('dist/extension と dist/server を作成しました。');
