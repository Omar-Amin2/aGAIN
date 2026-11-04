// A Messenger for the tests: records each send call and answers per token
// (default: accepted). Not a *.test.ts, so `npm test` doesn't run it.
import type { Messenger, PushMessage, SendResult } from '../src/coach/push.ts';

export class FakeMessenger implements Messenger {
  readonly calls: PushMessage[][] = [];
  readonly results = new Map<string, SendResult>();

  async send(messages: PushMessage[]): Promise<SendResult[]> {
    this.calls.push(messages);
    return messages.map((m) => this.results.get(m.token) ?? { ok: true });
  }
}
