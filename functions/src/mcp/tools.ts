// The MCP tools an AI app gets once the lifter connects it: find
// exercises, read routines and recent workouts, create and change
// routines. Nothing deletes.

import { type Exercise, equipmentTypes, muscleGroups, search, trackings } from './library.ts';
import {
  Account,
  ToolError,
  createRoutine,
  describeRoutine,
  recentWorkouts,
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
      'Finds exercises in the lifter\'s Workout Tracker library (the app\'s 870 or so and their own) by words in the name, optionally by muscle group or equipment. Use the ids in create_routine and update_routine.',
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
    description: 'The lifter\'s routines: id, name, folder and how many exercises, in no particular order.',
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
      'Adds a routine to the lifter\'s Workout Tracker. It reaches their phone on its next sync. Search for exercise ids first; a name the app lacks becomes a new exercise of their own. For a whole plan, call it once per workout day with the same folder.',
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
