import { mkdir, open, rename, lstat } from 'node:fs/promises';
import { dirname } from 'node:path';
import { AppError } from '../../shared/protocol.ts';

export async function readPrivate(path: string) {
  const stat = await lstat(path);
  if (!stat.isFile() || stat.isSymbolicLink() || (stat.mode & 0o077) !== 0 || stat.uid !== process.getuid?.()) throw new AppError('STATE_PERMISSIONS');
  const file = await open(path, 'r');
  try { return JSON.parse(await file.readFile('utf8')); } finally { await file.close(); }
}
export async function privateDirectory(path: string) {
  await mkdir(path, { recursive: true, mode: 0o700 });
  const s = await lstat(path);
  if (!s.isDirectory() || s.isSymbolicLink() || (s.mode & 0o077) !== 0 || s.uid !== process.getuid?.()) throw new AppError('STATE_PERMISSIONS');
}
export async function writePrivate(path: string, value: unknown) {
  await privateDirectory(dirname(path));
  const temp = `${path}.${process.pid}.tmp`;
  const file = await open(temp, 'wx', 0o600);
  try { await file.writeFile(JSON.stringify(value)); await file.sync(); } finally { await file.close(); }
  await rename(temp, path);
  const directory = await open(dirname(path), 'r');
  try { await directory.sync(); } finally { await directory.close(); }
}
