import { createHash, timingSafeEqual } from 'node:crypto';
import type { IncomingMessage } from 'node:http';
import type { AuthConfig } from './config.ts';
import { PORT } from './config.ts';
import { AppError } from '../../shared/protocol.ts';

export const digest = (token: string) => createHash('sha256').update(token).digest('hex');
export function extensionOrigin(req: IncomingMessage, port = PORT) {
  if (req.headers.host !== `127.0.0.1:${port}`) throw new AppError('HOST_DENIED', 403);
  const id = req.headers.origin?.match(/^chrome-extension:\/\/([a-p]{32})$/)?.[1];
  if (!id) throw new AppError('ORIGIN_DENIED', 403);
  return id;
}
export function originCheck(req: IncomingMessage, auth: AuthConfig | undefined, port = PORT) {
  const id = extensionOrigin(req, port);
  if (!auth || (id !== auth.extensionId && !auth.clients?.some(c => c.extensionId === id))) throw new AppError('ORIGIN_DENIED', 403);
  return id;
}
export function authenticate(req: IncomingMessage, auth: AuthConfig, port = PORT) {
  const id = originCheck(req, auth, port);
  const token = req.headers.authorization?.match(/^Bearer ([\w-]{43})$/)?.[1];
  if (!token) throw new AppError('AUTH_FAILED', 401);
  const candidate = Buffer.from(digest(token), 'hex');
  const hashes = (auth.clients ?? []).filter(c => c.extensionId === id).map(c => c.tokenHash);
  if (auth.extensionId === id && auth.tokenHash) hashes.push(auth.tokenHash, ...(auth.additionalTokenHashes ?? []));
  let valid = false;
  for (const hash of hashes) if (timingSafeEqual(candidate, Buffer.from(hash, 'hex'))) valid = true;
  if (!valid) throw new AppError('AUTH_FAILED', 401);
}
