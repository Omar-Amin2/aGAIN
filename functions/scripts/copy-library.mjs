// Copies the app's bundled exercise library into the function (data/), so
// the MCP server searches the same exercises, by the same ids, as the
// phones have. Run by `npm run build` (firebase deploy's predeploy).
import { copyFileSync, mkdirSync } from 'node:fs';

const from = new URL('../../assets/data/exercises.json', import.meta.url);
const to = new URL('../data/exercises.json', import.meta.url);
mkdirSync(new URL('../data/', import.meta.url), { recursive: true });
copyFileSync(from, to);
console.log('Copied the exercise library into data/exercises.json');
