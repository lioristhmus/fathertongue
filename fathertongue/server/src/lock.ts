import { lstat, open, rename, unlink } from 'node:fs/promises';
import { join } from 'node:path';
import { AppError } from '../../shared/protocol.ts';
import { privateDirectory, readPrivate } from './storage.ts';

async function recoverDeadOwner(path: string) {
  // Never take over from a live process, or if ownership is ambiguous.
  const before = await lstat(path);
  if (before.size > 12) return;
  const pid = await readPrivate(path);
  if (!Number.isSafeInteger(pid) || pid <= 0 || pid > 2147483647) return;
  try { process.kill(pid, 0); }
  catch (error) {
    if ((error as NodeJS.ErrnoException).code !== 'ESRCH') return;
    const current = await lstat(path);
    if (before.ino === current.ino && before.ctimeMs === current.ctimeMs)
      await rename(path, path + '.stale-' + pid + '-' + Date.now());
  }
}
export async function lock(directory: string, embedded = false) {
  await privateDirectory(directory);
  const path = join(directory, 'server.lock');
  const file = await open(path, 'wx', 0o600).catch(async error => {
    if (embedded && error.code === 'EEXIST') {
      await recoverDeadOwner(path).catch(() => {});
      return open(path, 'wx', 0o600).catch(() => { throw new AppError('SERVER_LOCKED'); });
    }
    throw new AppError('SERVER_LOCKED');
  });
  await file.writeFile(String(process.pid));
  return async () => { await file.close(); await unlink(path); };
}
