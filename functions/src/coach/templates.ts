// The coach's reusable programs: coaches/{coachUid}/templates/{id}, read and
// written only through the coach API.

import { randomUUID } from 'node:crypto';

import { type Store, serverTime } from '../mcp/store.ts';
import { CoachError } from './invites.ts';
import type { ProgramPayload } from './programs.ts';

export const maxTemplates = 100;

/** A Firestore document id: not '.', '..' or '__…__', no '/', at most 128 characters. */
const validId = (id: string) => id !== '' && id.length <= 128 && !id.includes('/') && id !== '.' && id !== '..' && !/^__.*__$/.test(id);

/** Saves a template: [id] overwrites that one, none makes a new one. */
export async function saveTemplate(
  store: Store,
  coachUid: string,
  id: string | undefined,
  payload: ProgramPayload,
): Promise<{ id: string }> {
  if (id !== undefined && !validId(id)) throw new CoachError(400, 'badRequest');
  const collection = `coaches/${coachUid}/templates`;
  return store.transact(async (t) => {
    const all = await t.query(collection);
    const exists = id !== undefined && all.some(([i]) => i === id);
    if (!exists && all.length >= maxTemplates) throw new CoachError(409, 'tooManyTemplates');
    const useId = id ?? randomUUID();
    t.set(`${collection}/${useId}`, {
      name: payload.name,
      daysPerWeek: payload.daysPerWeek,
      days: payload.days,
      updatedAt: serverTime,
    });
    return { id: useId };
  });
}

/** Deletes a template; one that is already gone is fine. */
export async function deleteTemplate(store: Store, coachUid: string, id: string): Promise<void> {
  if (id === '' || id.includes('/')) return;
  await store.delete(`coaches/${coachUid}/templates/${id}`);
}
