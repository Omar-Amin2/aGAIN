// Coach pushes: the copy (English and Arabic), the Messenger seam, and
// notify(), which sends to every token of an account and drops dead ones.
// No Firebase import: the Admin SDK Messenger lives with the triggers.
import { sha256 } from '../mcp/oauth.ts';
import type { Data, Store } from '../mcp/store.ts';

export type PushKind =
  | 'inviteAccepted'
  | 'programSent'
  | 'programUpdated'
  | 'workoutFinished'
  | 'newRecord'
  | 'linkEndedByCoach'
  | 'linkEndedByClient';

export type Lang = 'en' | 'ar';
export const langOf = (v: unknown): Lang => (v === 'ar' ? 'ar' : 'en');

export interface CopyArgs {
  client?: string | null;
  coach?: string | null;
  program?: string;
}

// First-strong isolates keep a Latin name from reordering Arabic text.
const isolate = (s: string) => `⁨${s}⁩`;

function names(lang: Lang, a: CopyArgs) {
  const client = a.client || null;
  const coach = a.coach || null;
  const program = a.program ?? '';
  if (lang === 'ar') {
    return {
      client: client ? isolate(client) : 'عميلك',
      coach: coach ? `المدرّب ${isolate(coach)}` : 'مدرّبك',
      program: isolate(program),
    };
  }
  return {
    client: client ?? 'Your client',
    coach: coach ? `Coach ${coach}` : 'Your coach',
    program,
  };
}

type Copy = { title: string; body: string };

export function pushCopy(kind: PushKind, lang: Lang, args: CopyArgs): Copy {
  const n = names(lang, args);
  if (lang === 'ar') {
    switch (kind) {
      case 'inviteAccepted':
        return { title: `قبل ${n.client} دعوتك`, body: 'تابع تمارينه في العملاء.' };
      case 'programSent':
        return { title: `أرسل لك ${n.coach} ${n.program}`, body: 'افتحه لترى أيامه وابدأه.' };
      case 'programUpdated':
        return { title: `أرسل ${n.coach} نسخة جديدة من ${n.program}`, body: 'لن يتغير شيء حتى تستخدمها.' };
      case 'workoutFinished':
        return { title: `أنهى ${n.client} تمرينًا`, body: 'اضغط لترى المجموعات.' };
      case 'newRecord':
        return { title: `حقق ${n.client} رقمًا قياسيًا شخصيًا`, body: 'اضغط لترى التمرين.' };
      case 'linkEndedByCoach':
        return { title: `أنهى ${n.coach} التدريب`, body: 'تبقى روتيناتك وتمارينك لك.' };
      case 'linkEndedByClient':
        // No name once their account is deleted: "one of your clients", not "your client".
        return { title: `أنهى ${args.client ? n.client : 'أحد عملائك'} التدريب`, body: 'لم يعد ضمن عملائك.' };
    }
  }
  switch (kind) {
    case 'inviteAccepted':
      return { title: `${n.client} accepted your invite`, body: 'See their training in Clients.' };
    case 'programSent':
      return { title: `${n.coach} sent you ${n.program}`, body: 'Open it to see the days and start it.' };
    case 'programUpdated':
      return { title: `${n.coach} sent a new version of ${n.program}`, body: 'Nothing changes until you use it.' };
    case 'workoutFinished':
      return { title: `${n.client} finished a workout`, body: 'Tap to see the sets.' };
    case 'newRecord':
      return { title: `${n.client} set a personal record`, body: 'Tap to see the workout.' };
    case 'linkEndedByCoach':
      return { title: `${n.coach} ended coaching`, body: 'Your routines and workouts stay yours.' };
    case 'linkEndedByClient':
      // No name once their account is deleted: "A client", not "Your client".
      return { title: `${args.client ? n.client : 'A client'} ended coaching`, body: "They're no longer in your Clients." };
  }
}

export interface PushMessage {
  token: string;
  title: string;
  body: string;
  data: { type: PushKind; linkId: string; targetId: string };
  tag: string;
}

export type SendResult = { ok: true } | { ok: false; code: string };

/** Sends the messages; answers in the same order. */
export interface Messenger {
  send(messages: PushMessage[]): Promise<SendResult[]>;
}

export interface PushDeps {
  store: Store;
  messenger: Messenger;
  now(): number;
}

/** The collapse key: one notification per group and link replaces the last. */
export const pushTag = (group: string, linkId: string): string =>
  sha256(`${group}|${linkId}`).slice(0, 32);

const deadCodes = new Set([
  'messaging/registration-token-not-registered',
  'messaging/invalid-registration-token',
]);

/** Pushes to every token of [uid]; returns how many were accepted. */
export async function notify(
  deps: PushDeps,
  uid: string,
  kind: PushKind,
  args: CopyArgs,
  data: { linkId: string; targetId?: string },
  group: string,
): Promise<number> {
  let entries: [string, Data][];
  let messages: PushMessage[];
  let results: SendResult[];
  try {
    const tokens: [string, Data][] = await deps.store.query(`users/${uid}/pushTokens`);
    entries = tokens.filter(([, d]) => typeof d.token === 'string' && d.token !== '');
    if (entries.length === 0) return 0;

    const tag = pushTag(group, data.linkId);
    messages = entries.map(([, d]) => ({
      token: d.token as string,
      ...pushCopy(kind, langOf(d.lang), args),
      data: { type: kind, linkId: data.linkId, targetId: data.targetId ?? '' },
      tag,
    }));
    results = await deps.messenger.send(messages);
  } catch (e) {
    console.error(`notify ${kind} to ${uid} failed`, e);
    return 0;
  }

  let accepted = 0;
  for (let i = 0; i < entries.length; i++) {
    const r = results[i];
    if (r?.ok) accepted++;
    else if (r && deadCodes.has(r.code)) {
      try {
        await deps.store.delete(`users/${uid}/pushTokens/${entries[i][0]}`);
      } catch (e) {
        console.error(`notify: could not delete dead token of ${uid}`, e);
      }
    }
  }
  return accepted;
}

/**
 * A firebase-admin `Message` (a TokenMessage), declared here so this file
 * imports nothing from Firebase; index.ts passes it to sendEach as is.
 */
export interface FcmMessage {
  token: string;
  notification: { title: string; body: string };
  data: { [key: string]: string };
  android: { priority: 'high'; notification: { channelId: string; tag: string } };
  apns: {
    headers: { [key: string]: string };
    payload: { aps: { sound: string; 'thread-id': string } };
  };
}

/** The firebase-admin Message for [m]. */
export function toFcm(m: PushMessage): FcmMessage {
  return {
    token: m.token,
    notification: { title: m.title, body: m.body },
    data: m.data,
    android: { priority: 'high', notification: { channelId: 'coach', tag: m.tag } },
    apns: {
      headers: { 'apns-collapse-id': m.tag },
      payload: { aps: { sound: 'default', 'thread-id': m.data.linkId } },
    },
  };
}
