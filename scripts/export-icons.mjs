// Share the white tile between macOS and the site. Export transparent toolbar icons separately.
import { execFileSync } from 'node:child_process';
import { copyFileSync, cpSync, mkdirSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

process.chdir(fileURLToPath(new URL('..', import.meta.url)));
const temp = mkdtempSync(join(tmpdir(), 'fathertongue-icons-'));
try {
  const mac = join(temp, 'mac');
  mkdirSync(mac);
  cpSync('artwork/Mac/src', join(mac, 'src'), { recursive: true });
  copyFileSync('artwork/Mac/build.sh', join(mac, 'build.sh'));
  execFileSync('/bin/sh', ['build.sh'], {
    cwd: mac, stdio: 'inherit', env: { ...process.env, SWIFT_MODULECACHE_PATH: join(temp, 'modules') }
  });
  copyFileSync(join(mac, 'Mac/FatherTongue.icns'), 'fathertongue-app/Resources/FatherTongue.icns');
  for (const file of ['favicon-16.png', 'favicon-32.png', 'mark.png', 'app.png']) {
    copyFileSync(join(mac, 'work', file), join('docs/assets', file));
  }
  copyFileSync(join(mac, 'work/Notebook.png'), 'artwork/Notebook.png');
  mkdirSync('fathertongue/extension/icons', { recursive: true });
  const tool = join(temp, 'render');
  execFileSync('xcrun', ['swiftc', '-module-cache-path', join(temp, 'modules'),
    'artwork/Notebook.swift', '-o', tool], { stdio: 'inherit' });
  execFileSync(tool, [], { stdio: 'inherit' });
} finally {
  rmSync(temp, { recursive: true, force: true });
}
