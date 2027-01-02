/// Run from apps/backend:
///   deno test --no-check --allow-env supabase/functions/auth-email/smtp.test.ts

import { assertEquals, assertRejects } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { smtpSend } from './smtp.ts';

/// A mail server that answers the end of the message with [accept] and then
/// hangs up.
async function withServer(accept: string, body: () => Promise<void>): Promise<void> {
  const original = Deno.connect;
  Deno.connect = (() => {
    let toClient: ReadableStreamDefaultController<Uint8Array>;
    let gone = false;
    const say = (line: string) => toClient.enqueue(new TextEncoder().encode(line + '\r\n'));
    const readable = new ReadableStream<Uint8Array>({
      start(controller) {
        toClient = controller;
        say('220 ready');
      },
    });
    const writable = new WritableStream<Uint8Array>({
      write(chunk) {
        if (gone) throw new Deno.errors.BrokenPipe('broken pipe');
        const text = new TextDecoder().decode(chunk);
        if (text === 'DATA\r\n') say('354 go');
        else if (text === '.\r\n') {
          say(accept);
          gone = true;
        } else if (/^(EHLO|MAIL|RCPT)/.test(text)) say('250 ok');
      },
    });
    return Promise.resolve({ readable, writable, close() {} });
  }) as unknown as typeof Deno.connect;
  try {
    await body();
  } finally {
    Deno.connect = original;
  }
}

const OPTIONS = { host: 'mail.test', port: 25, from: 'a@b.c' };

Deno.test('a server that hangs up after taking the mail has still taken it', async () => {
  await withServer('250 queued', async () => {
    assertEquals(await smtpSend(OPTIONS, 'd@e.f', 'Subject: x\r\n\r\nhi\r\n'), undefined);
  });
});

Deno.test('a server that refuses the mail has not', async () => {
  await withServer('451 try later', async () => {
    await assertRejects(() => smtpSend(OPTIONS, 'd@e.f', 'Subject: x\r\n\r\nhi\r\n'), Error, '451');
  });
});
