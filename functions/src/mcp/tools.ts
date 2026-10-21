// The MCP tools an AI app gets once the lifter connects it: find
// exercises, read routines, programs and recent workouts, create, change,
// move, delete and restore routines, rename programs. A delete is the sync
// engine's tombstone, made only once the lifter has said yes, and can be
// put back for 30 days.

import { type Exercise, equipmentTypes, muscleGroups, search, trackings } from './library.ts';
import {
  Account,
  ToolError,
  createRoutine,
  deleteRoutine,
  describeRoutine,
  listDeleted,
  listPrograms,
  moveRoutine,
  recentWorkouts,
  renameProgram,
  restoreRoutine,
  updateRoutine,
} from './routines.ts';
import type { Data } from './store.ts';

const itemSchema = {
  type: 'object',
  properties: {
    exercise_id: { type: 'string', description: 'From search_exercises. Preferred over "name".' },
    name: {
      type: 'string',
      description:
        'The exercise by name when you have no id. A name the app lacks is added as a new exercise of the lifter\'s own: then give muscle_group (and equipment).',
    },
    muscle_group: { type: 'string', enum: [...muscleGroups] },
    equipment: { type: 'string', enum: [...equipmentTypes] },
    tracking: {
      type: 'string',
      enum: [...trackings],
      description: 'For a new exercise only: how a set is logged. Default weightReps.',
    },
    sets: { type: 'integer', minimum: 1, maximum: 50, description: 'Working sets.' },
    reps: { type: 'integer', minimum: 0, maximum: 999, description: 'Reps, or the bottom of a range. 0 for a timed hold or cardio.' },
    reps_max: { type: 'integer', description: 'The top of a rep range (leave out for a fixed count).' },
    rest_seconds: { type: 'integer', minimum: 0, maximum: 900, description: 'Rest after each set: 0, or 15 to 900. Default 90.' },
    warmup_sets: { type: 'integer', minimum: 0, maximum: 10 },
    rpe: { type: 'number', minimum: 5, maximum: 10, description: 'How hard the last set should feel.' },
    superset: { type: 'integer', minimum: 0, description: 'Neighbouring exercises with the same number are a superset.' },
    duration_seconds: { type: 'integer', minimum: 1, description: 'A timed hold or a cardio time.' },
    distance_m: { type: 'number', minimum: 0, description: 'A cardio distance in metres.' },
    weight_kg: {
      type: 'number',
      minimum: 0,
      maximum: 2000,
      description: 'Usually leave out: the app fills weights from the lifter\'s history.',
    },
  },
  required: ['sets'],
} as const;

export interface Tool {
  name: string;
  title: string;
  description: string;
  inputSchema: Data;
  annotations: Data;
  run(account: Account, args: Data, library: Exercise[]): Promise<Data>;
}

/** Every exercise's display name by id, the lifter's own included. */
async function names(account: Account, library: Exercise[]): Promise<Map<string, string>> {
  return new Map([...library, ...(await account.customExercises())].map((e) => [e.id, e.name]));
}

export const tools: Tool[] = [
  {
    name: 'search_exercises',
    title: 'Search exercises',
    description:
      'Finds exercises in the lifter\'s AGAIN library (the app\'s 870 or so and their own) by words in the name, optionally by muscle group or equipment. Use the ids in create_routine and update_routine.',
    inputSchema: {
      type: 'object',
      properties: {
        query: { type: 'string', description: 'Words in the name, e.g. "incline press". Empty lists by the filters.' },
        muscle_group: { type: 'string', enum: [...muscleGroups] },
        equipment: { type: 'string', enum: [...equipmentTypes] },
        limit: { type: 'integer', minimum: 1, maximum: 50, description: 'Default 20.' },
      },
    },
    annotations: { readOnlyHint: true, openWorldHint: false },
    async run(account, args, library) {
      await account.requireBackup();
      const all = [...(await account.customExercises()), ...library];
      const found = search(all, typeof args.query === 'string' ? args.query : '', {
        muscleGroup: typeof args.muscle_group === 'string' ? args.muscle_group : undefined,
        equipment: typeof args.equipment === 'string' ? args.equipment : undefined,
        limit: typeof args.limit === 'number' ? args.limit : undefined,
      });
      return {
        exercises: found.map((e) => ({
          id: e.id,
          name: e.name,
          muscle_group: e.muscleGroup,
          equipment: e.equipment,
          tracking: e.tracking,
          ...(e.custom ? { own: true } : {}),
        })),
      };
    },
  },
  {
    name: 'list_routines',
    title: 'List routines',
    description:
      'The lifter\'s routines: id, name, folder, how many exercises and the program it is a day of (see list_programs), in no particular order.',
    inputSchema: { type: 'object', properties: {} },
    annotations: { readOnlyHint: true, openWorldHint: false },
    async run(account) {
      await account.requireBackup();
      const routines = await account.routineDocs();
      return {
        routines: routines.map(([id, d]) => ({
          id,
          name: d.name,
          folder: d.folder ?? null,
          exercises: Array.isArray(d.items) ? d.items.length : 0,
          in_program: typeof d.programId === 'string',
          ...(typeof d.programId === 'string' ? { program_id: d.programId } : {}),
        })),
      };
    },
  },
  {
    name: 'get_routine',
    title: 'Get a routine',
    description: 'One routine with its exercises and targets (sets, reps, rest, warm-ups, supersets).',
    inputSchema: { type: 'object', properties: { id: { type: 'string', description: 'From list_routines.' } }, required: ['id'] },
    annotations: { readOnlyHint: true, openWorldHint: false },
    async run(account, args, library) {
      await account.requireBackup();
      const id = typeof args.id === 'string' ? args.id : '';
      const d = id && !id.includes('/') ? await account.store.get(account.path('routines', id)) : null;
      if (!d || d.deleted === true) throw new ToolError(`No routine has the id "${id}".`);
      return describeRoutine(id, d, await names(account, library));
    },
  },
  {
    name: 'create_routine',
    title: 'Create a routine',
    description:
      'Adds a routine to the lifter\'s AGAIN. It reaches their phone on its next sync. Search for exercise ids first; a name the app lacks becomes a new exercise of their own. For a whole plan, call it once per training day with the same folder.',
    inputSchema: {
      type: 'object',
      properties: {
        name: { type: 'string', maxLength: 80 },
        folder: { type: 'string', maxLength: 40, description: 'Optional: files the routine in this folder (made if new).' },
        exercises: { type: 'array', minItems: 1, maxItems: 60, items: itemSchema },
      },
      required: ['name', 'exercises'],
    },
    annotations: { readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: false },
    async run(account, args, library) {
      return { ...(await createRoutine(account, args, library)), note: 'Added. It shows on the phone after its next sync.' };
    },
  },
  {
    name: 'update_routine',
    title: 'Change a routine',
    description:
      'Changes a routine\'s name, folder and/or exercises. "exercises" replaces the whole list (give every exercise, in order); leave it out to keep them. Get the routine first.',
    inputSchema: {
      type: 'object',
      properties: {
        id: { type: 'string', description: 'From list_routines.' },
        name: { type: 'string', maxLength: 80 },
        folder: { type: ['string', 'null'], maxLength: 40, description: 'null takes it out of its folder.' },
        exercises: { type: 'array', minItems: 1, maxItems: 60, items: itemSchema },
      },
      required: ['id'],
    },
    annotations: { readOnlyHint: false, destructiveHint: true, idempotentHint: true, openWorldHint: false },
    async run(account, args, library) {
      return {
        ...(await updateRoutine(account, args.id, args, library)),
        note: 'Changed. It shows on the phone after its next sync.',
      };
    },
  },
  {
    name: 'list_programs',
    title: 'List programs',
    description:
      'The lifter\'s programs, the newest first: id, name, whether it is the one running (active) and its days in order (each a routine). A day of a program shows with the program in the app, whatever its folder.',
    inputSchema: { type: 'object', properties: {} },
    annotations: { readOnlyHint: true, openWorldHint: false },
    async run(account) {
      return { programs: await listPrograms(account) };
    },
  },
  {
    name: 'rename_program',
    title: 'Rename a program',
    description: 'Renames one of the lifter\'s programs. Its days and everything else about it stay.',
    inputSchema: {
      type: 'object',
      properties: {
        id: { type: 'string', description: 'From list_programs.' },
        name: { type: 'string', maxLength: 80 },
      },
      required: ['id', 'name'],
    },
    annotations: { readOnlyHint: false, destructiveHint: false, idempotentHint: true, openWorldHint: false },
    async run(account, args) {
      return { ...(await renameProgram(account, args.id, args.name)), note: 'Renamed. It shows on the phone after its next sync.' };
    },
  },
  {
    name: 'move_routine',
    title: 'Move a routine into or out of a program',
    description:
      'Makes a routine a day of a program, at a day position (1 is the first; leave "day" out for the last), or with program_id null takes it out of its program into a folder. A day of another program leaves that one, whose days close up; a day of the same program changes places. Its exercises stay, and workouts logged with it stay in the lifter\'s history. The one day a running program has left can\'t leave it. Use list_programs for ids and the days as they are.',
    inputSchema: {
      type: 'object',
      properties: {
        id: { type: 'string', description: 'The routine, from list_routines.' },
        program_id: { type: ['string', 'null'], description: 'From list_programs; null takes the routine out of its program.' },
        day: { type: 'integer', minimum: 1, description: 'With program_id: the day it becomes. Default: after the last day.' },
        folder: { type: ['string', 'null'], maxLength: 40, description: 'With program_id null: the folder it goes to (made if new); null or none for My routines.' },
      },
      required: ['id', 'program_id'],
    },
    annotations: { readOnlyHint: false, destructiveHint: false, idempotentHint: true, openWorldHint: false },
    async run(account, args) {
      if (!('program_id' in args)) throw new ToolError('Give "program_id" (from list_programs), or null to take the routine out of its program.');
      return {
        ...(await moveRoutine(account, args.id, { programId: args.program_id, day: args.day, folder: args.folder })),
        note: 'Moved. It shows on the phone after its next sync.',
      };
    },
  },
  {
    name: 'delete_routine',
    title: 'Delete a routine',
    description:
      'Deletes one of the lifter\'s routines from every phone on their account. Before calling it, name the routine to the lifter and ask them to confirm they want it deleted; call it only after they say yes in this conversation, never on your own judgement, and never to tidy up without asking. Workouts they logged with it stay in their history. A running program left with no day ends. It can be put back with restore_routine for 30 days. Prefer update_routine or move_routine when the lifter wants a routine changed or filed elsewhere.',
    inputSchema: {
      type: 'object',
      properties: {
        id: { type: 'string', description: 'From list_routines.' },
        lifter_confirmed: {
          type: 'boolean',
          const: true,
          description: 'true only once the lifter has said yes to deleting this routine in this conversation.',
        },
      },
      required: ['id', 'lifter_confirmed'],
    },
    annotations: { readOnlyHint: false, destructiveHint: true, idempotentHint: true, openWorldHint: false },
    async run(account, args) {
      if (args.lifter_confirmed !== true) {
        throw new ToolError('Nothing was deleted. Ask the lifter to confirm deleting this routine, then call again with "lifter_confirmed": true.');
      }
      return {
        ...(await deleteRoutine(account, args.id)),
        note: 'Deleted. It goes from the phone after its next sync. restore_routine puts it back until restorable_until.',
      };
    },
  },
  {
    name: 'list_deleted_routines',
    title: 'Deleted routines',
    description: 'Routines deleted with delete_routine in the last 30 days, the newest first, which restore_routine can put back.',
    inputSchema: { type: 'object', properties: {} },
    annotations: { readOnlyHint: true, openWorldHint: false },
    async run(account) {
      return { routines: await listDeleted(account) };
    },
  },
  {
    name: 'restore_routine',
    title: 'Restore a deleted routine',
    description:
      'Puts back a routine deleted with delete_routine in the last 30 days, as a new routine (a new id) with its exercises and folder, in its program at its day if that program is still there. A program its delete ended runs again if no other program runs.',
    inputSchema: {
      type: 'object',
      properties: { id: { type: 'string', description: 'The deleted routine\'s id, from delete_routine or list_deleted_routines.' } },
      required: ['id'],
    },
    annotations: { readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: false },
    async run(account, args) {
      return { ...(await restoreRoutine(account, args.id)), note: 'Restored. It shows on the phone after its next sync.' };
    },
  },
  {
    name: 'list_recent_workouts',
    title: 'Recent workouts',
    description: 'The lifter\'s last finished workouts, newest first: date, name, length and each exercise\'s sets (kg × reps).',
    inputSchema: {
      type: 'object',
      properties: { limit: { type: 'integer', minimum: 1, maximum: 20, description: 'Default 5.' } },
    },
    annotations: { readOnlyHint: true, openWorldHint: false },
    async run(account, args, library) {
      return { workouts: await recentWorkouts(account, args.limit, await names(account, library)) };
    },
  },
];
