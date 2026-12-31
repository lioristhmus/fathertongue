import { randomUUID } from 'node:crypto';
import { createInterface } from 'node:readline';
import { join } from 'node:path';
import { z } from 'zod';
import { AppError } from '../../shared/protocol.ts';
import { AuthConfig, Client } from './config.ts';
import { writePrivate } from './storage.ts';

export const PairRequest = Client;
type Request = z.infer<typeof PairRequest>;
export type Consent = (request: Request, signal: AbortSignal) => Promise<boolean>;

export function pairing(directory: string, approve: Consent) {
  let pending = false;
  let last = 0;
  return async (auth: AuthConfig | undefined, request: Request, signal: AbortSignal) => {
    if (pending || Date.now() - last < 3000) throw new AppError('PAIR_BUSY', 429);
    pending = true;
    last = Date.now();
    try {
      const others = (auth?.clients ?? []).filter(c => c.extensionId !== request.extensionId || c.client !== request.client);
      if (others.length >= 8) throw new AppError('PAIRING_LIMIT', 409);
      if (!await approve(request, signal) || signal.aborted) throw new AppError('PAIR_DENIED', 403);
      // Legacy credentials stay scoped to their original extension. New installs
      // have no legacy key, so re-pairing a client always retires its previous key.
      const next = AuthConfig.parse({ ...auth, clients: [...others, request] });
      await writePrivate(join(directory, 'auth.json'), next);
      return next;
    } finally { pending = false; }
  };
}

// Only the app holding the private stdin pipe can approve a request.
export function macBridge(stop: () => void, onPlan?: (line: string) => Promise<void>): Consent {
  const input = createInterface({ input: process.stdin, terminal: false });
  input.once('close', stop);
  if (onPlan) input.on('line', line => {
    if (line.startsWith('PLAN ')) void onPlan(line.slice(5));
  });
  return ({ extensionId, tokenHash }, signal) => new Promise(resolve => {
    const id = randomUUID();
    const finish = (ok: boolean) => {
      clearTimeout(timer);
      input.off('line', reply);
      signal.removeEventListener('abort', cancel);
      resolve(ok);
    };
    const cancel = () => finish(false);
    const reply = (line: string) => {
      if (line === id + ' yes' || line === id + ' no') finish(line === id + ' yes');
    };
    const timer = setTimeout(cancel, 55_000);
    input.on('line', reply);
    signal.addEventListener('abort', cancel, { once: true });
    console.log('PAIR', id, extensionId, tokenHash.slice(0, 8).toUpperCase());
  });
}
