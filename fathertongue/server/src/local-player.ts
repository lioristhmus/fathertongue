import { createConnection } from 'node:net';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { AppError } from '../../shared/protocol.ts';
import type { DubMessage, LiveMessage } from '../../shared/local-player.ts';

export function sendToListeningApp(message: DubMessage | LiveMessage): Promise<unknown> {
  return new Promise((resolve, reject) => {
    const socket = createConnection(join(tmpdir(), 'fathertongue-file-dub.sock'));
    const unavailable = () => reject(new AppError('DUB_APP_UNAVAILABLE', 503));
    let response = '';
    socket.setEncoding('utf8').setTimeout(1500, () => socket.destroy());
    socket.on('error', unavailable);
    socket.on('close', unavailable);
    socket.once('connect', () => socket.write(JSON.stringify(message) + '\n'));
    socket.on('data', chunk => {
      response += chunk;
      if (response.length > 4096) { socket.destroy(); return; }
      const end = response.indexOf('\n');
      if (end === -1) return;
      try {
        const result = JSON.parse(response.slice(0, end));
        if (typeof result.error === 'string') reject(new AppError(result.error, 409));
        else resolve(result);
      } catch { unavailable(); }
      finally { socket.destroy(); }
    });
  });
}
