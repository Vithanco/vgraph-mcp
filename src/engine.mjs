// Where the engine and the fonts it lays text out with live: the pinned
// @vithanco/vgraph package, so both always come from one engine release.
import path from 'node:path';
import { createRequire } from 'node:module';

const pkg = path.dirname(createRequire(import.meta.url).resolve('@vithanco/vgraph/package.json'));

export const ENGINE_DIR = path.join(pkg, 'Package');
export const FONT_DIR = path.join(pkg, 'fonts');
