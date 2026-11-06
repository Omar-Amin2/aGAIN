// Push copy and sending (src/coach/push.ts) with a fake messenger.
import { test } from 'node:test';
import assert from 'node:assert/strict';

import { notify, pushCopy, pushTag, toFcm, type PushKind, type PushMessage } from '../src/coach/push.ts';
import { MemoryStore } from '../src/mcp/store.ts';
import { FakeMessenger } from './fake_messenger.ts';

function setup() {
  const store = new MemoryStore(() => 1000);
  const messenger = new FakeMessenger();
  return { store, messenger, deps: { store, messenger, now: () => 1000 } };
}

/** Runs [body] with console.error captured (notify logs what it contains); answers the lines. */
async function quiet(body: () => Promise<void>): Promise<unknown[][]> {
  const logged: unknown[][] = [];
  const orig = console.error;
  console.error = (...a: unknown[]) => void logged.push(a);
  try {
    await body();
  } finally {
    console.error = orig;
  }
  return logged;
}

const putToken = (store: MemoryStore, id: string, lang: string) =>
  store.docs.set(`users/u1/pushTokens/${id}`, { token: id, lang, platform: 'android' });

test('copy: programSent in English', () => {
  assert.deepEqual(pushCopy('programSent', 'en', { coach: 'Karim', program: 'Push Pull Legs' }), {
    title: 'Coach Karim sent you Push Pull Legs',
    body: 'Open it to see the days and start it.',
  });
});

test('copy: programSent in Arabic isolates the names', () => {
  assert.equal(
    pushCopy('programSent', 'ar', { coach: 'كريم', program: 'Push Pull Legs' }).title,
    'أرسل لك المدرّب ⁨كريم⁩ ⁨Push Pull Legs⁩',
  );
});

test('copy: fallbacks', () => {
  assert.equal(pushCopy('inviteAccepted', 'en', { client: null }).title, 'Your client accepted your invite');
  assert.equal(pushCopy('linkEndedByCoach', 'ar', { coach: null }).title, 'أنهى مدرّبك التدريب');
  assert.equal(pushCopy('linkEndedByCoach', 'en', { coach: '' }).title, 'Your coach ended coaching');
  assert.equal(pushCopy('inviteAccepted', 'ar', { client: '' }).title, 'قبل عميلك دعوتك');
});

test('copy: every kind has both languages, non-empty', () => {
  const kinds: PushKind[] = [
    'inviteAccepted', 'programSent', 'programUpdated', 'workoutFinished',
    'newRecord', 'linkEndedByCoach', 'linkEndedByClient',
    'checkinRequested', 'checkinReminder', 'checkinSubmitted', 'photosShared',
  ];
  assert.equal(kinds.length, 11);
  for (const k of kinds) {
    for (const lang of ['en', 'ar'] as const) {
      const c = pushCopy(k, lang, { client: 'A', coach: 'B', program: 'P', parts: ['weight'], count: 2 });
      assert.ok(c.title.length > 0 && c.body.length > 0, `${k} ${lang}`);
    }
  }
});

test('notify sends one message per token in its own language', async () => {
  const { store, messenger, deps } = setup();
  putToken(store, 'a', 'en');
  putToken(store, 'b', 'ar');
  const n = await notify(deps, 'u1', 'inviteAccepted', { client: 'Mona' }, { linkId: 'c1_u1' }, 'invite');
  assert.equal(messenger.calls.length, 1);
  assert.deepEqual(
    messenger.calls[0].map((m) => m.title).sort(),
    ['Mona accepted your invite', 'قبل ⁨Mona⁩ دعوتك'].sort(),
  );
  const byToken = Object.fromEntries(messenger.calls[0].map((m) => [m.token, m.title]));
  assert.equal(byToken.a, 'Mona accepted your invite');
  assert.equal(byToken.b, 'قبل ⁨Mona⁩ دعوتك');
  assert.equal(n, 2);
});

test('data carries only type, linkId and targetId', async () => {
  const { store, messenger, deps } = setup();
  putToken(store, 'a', 'en');
  await notify(deps, 'u1', 'workoutFinished', { client: 'Mona' }, { linkId: 'c1_u1' }, 'workout');
  const m = messenger.calls[0][0];
  assert.deepEqual(Object.keys(m.data).sort(), ['linkId', 'targetId', 'type']);
  assert.equal(m.data.targetId, '');
  assert.equal(m.data.type, 'workoutFinished');
  assert.equal(m.tag, pushTag('workout', 'c1_u1'));
});

test('a dead token is deleted, the other kept', async () => {
  const { store, messenger, deps } = setup();
  putToken(store, 'a', 'en');
  putToken(store, 'b', 'en');
  messenger.results.set('a', { ok: false, code: 'messaging/registration-token-not-registered' });
  const n = await notify(deps, 'u1', 'newRecord', { client: 'M' }, { linkId: 'l' }, 'pr');
  assert.equal(store.docs.has('users/u1/pushTokens/a'), false);
  assert.equal(store.docs.has('users/u1/pushTokens/b'), true);
  assert.equal(n, 1);
});

test('an invalid-registration-token result also deletes', async () => {
  const { store, messenger, deps } = setup();
  putToken(store, 'a', 'en');
  messenger.results.set('a', { ok: false, code: 'messaging/invalid-registration-token' });
  assert.equal(await notify(deps, 'u1', 'newRecord', {}, { linkId: 'l' }, 'pr'), 0);
  assert.equal(store.docs.has('users/u1/pushTokens/a'), false);
});

test('another error keeps the token', async () => {
  const { store, messenger, deps } = setup();
  putToken(store, 'a', 'en');
  messenger.results.set('a', { ok: false, code: 'messaging/internal-error' });
  const n = await notify(deps, 'u1', 'newRecord', {}, { linkId: 'l' }, 'pr');
  assert.equal(store.docs.has('users/u1/pushTokens/a'), true);
  assert.equal(n, 0);
});

test('no tokens: no send call, 0', async () => {
  const { messenger, deps } = setup();
  assert.equal(await notify(deps, 'u1', 'newRecord', {}, { linkId: 'l' }, 'pr'), 0);
  assert.equal(messenger.calls.length, 0);
});

test('pushTag is 32 hex characters and stable', () => {
  assert.match(pushTag('program', 'c1_u1'), /^[0-9a-f]{32}$/);
  assert.equal(pushTag('program', 'c1_u1'), pushTag('program', 'c1_u1'));
  assert.notEqual(pushTag('program', 'c1_u1'), pushTag('workout', 'c1_u1'));
});

test('toFcm puts the tag on both platforms and the channel coach', () => {
  const m: PushMessage = {
    token: 't', title: 'T', body: 'B', tag: 'abc',
    data: { type: 'programSent', linkId: 'c1_u1', targetId: '' },
  };
  assert.deepEqual(toFcm(m), {
    token: 't',
    notification: { title: 'T', body: 'B' },
    data: { type: 'programSent', linkId: 'c1_u1', targetId: '' },
    android: { priority: 'high', notification: { channelId: 'coach', tag: 'abc' } },
    apns: { headers: { 'apns-collapse-id': 'abc' }, payload: { aps: { sound: 'default', 'thread-id': 'c1_u1' } } },
  });
});

test('notify never throws: a throwing messenger gives 0', async () => {
  const { store, messenger, deps } = setup();
  putToken(store, 'a', 'en');
  messenger.send = async () => { throw new Error('fcm down'); };
  const logged = await quiet(async () => {
    assert.equal(await notify(deps, 'u1', 'newRecord', {}, { linkId: 'l' }, 'pr'), 0);
  });
  assert.equal(logged.length, 1);
  assert.equal(store.docs.has('users/u1/pushTokens/a'), true);
});

test('notify never throws: a throwing query gives 0', async () => {
  const { store, deps } = setup();
  store.query = async () => { throw new Error('firestore down'); };
  const logged = await quiet(async () => {
    assert.equal(await notify(deps, 'u1', 'newRecord', {}, { linkId: 'l' }, 'pr'), 0);
  });
  assert.equal(logged.length, 1);
});

test('a failing delete keeps the count and the other deletes', async () => {
  const { store, messenger, deps } = setup();
  for (const id of ['a', 'b', 'c']) putToken(store, id, 'en');
  const dead = { ok: false, code: 'messaging/registration-token-not-registered' } as const;
  messenger.results.set('a', dead);
  messenger.results.set('b', dead);
  const del = store.delete.bind(store);
  store.delete = async (p: string) => {
    if (p.endsWith('/a')) throw new Error('boom');
    return del(p);
  };
  const logged = await quiet(async () => {
    assert.equal(await notify(deps, 'u1', 'newRecord', {}, { linkId: 'l' }, 'pr'), 1);
  });
  assert.equal(logged.length, 1);
  assert.equal(store.docs.has('users/u1/pushTokens/b'), false);
  assert.equal(store.docs.has('users/u1/pushTokens/c'), true);
});

test('copy: a client ended coaching without a name (their account was deleted) says "A client"', () => {
  assert.deepEqual(pushCopy('linkEndedByClient', 'en', { client: null }), {
    title: 'A client ended coaching',
    body: "They're no longer in your Clients.",
  });
  assert.equal(pushCopy('linkEndedByClient', 'ar', { client: '' }).title, 'أنهى أحد عملائك التدريب');
  assert.equal(pushCopy('linkEndedByClient', 'en', { client: 'Mona' }).title, 'Mona ended coaching');
  assert.equal(pushCopy('linkEndedByCoach', 'en', { coach: null }).title, 'Your coach ended coaching');
});

test('copy: checkinRequested en with InBody and photos', () => {
  assert.deepEqual(pushCopy('checkinRequested', 'en', { coach: 'Karim', parts: ['inbody', 'photos'] }), {
    title: 'Coach Karim wants your check-in: InBody and photos',
    body: 'Open it to send it.',
  });
});

test('copy: three parts read "InBody, photos and weight"', () => {
  assert.equal(
    pushCopy('checkinReminder', 'en', { coach: 'Karim', parts: ['inbody', 'photos', 'weight'] }).body,
    'It takes a minute: InBody, photos and weight.',
  );
  assert.equal(pushCopy('checkinRequested', 'en', { coach: null, parts: ['note'] }).title, 'Your coach wants your check-in: a note');
  assert.equal(
    pushCopy('checkinReminder', 'ar', { coach: 'Karim', parts: ['inbody', 'photos', 'weight'] }).body,
    'تستغرق دقيقة: InBody، الصور و الوزن.',
  );
});

test('copy: Arabic isolates the coach name', () => {
  assert.deepEqual(pushCopy('checkinRequested', 'ar', { coach: 'Karim', parts: ['weight', 'note'] }), {
    title: 'يطلب المدرّب \u2068Karim\u2069 متابعتك: الوزن و ملاحظة',
    body: 'افتحها لترسلها.',
  });
  assert.equal(pushCopy('checkinReminder', 'ar', { coach: 'Karim', parts: ['weight'] }).title, 'ينتظر المدرّب \u2068Karim\u2069 متابعتك');
  assert.equal(pushCopy('checkinSubmitted', 'ar', { client: 'Mona' }).title, 'أرسل \u2068Mona\u2069 متابعته');
  assert.equal(pushCopy('photosShared', 'ar', { client: 'Mona', count: 3 }).title, 'شارك \u2068Mona\u2069 صورًا (3)');
});

test('copy: photosShared count 1 reads "Mona shared a photo"', () => {
  assert.deepEqual(pushCopy('photosShared', 'en', { client: 'Mona', count: 1 }), { title: 'Mona shared a photo', body: 'Tap to see them.' });
  assert.equal(pushCopy('photosShared', 'en', { client: 'Mona', count: 2 }).title, 'Mona shared 2 photos');
  assert.equal(pushCopy('checkinSubmitted', 'en', { client: 'Mona' }).title, 'Mona sent their check-in');
});
