// Both hosts run the engine published as @vithanco/vgraph, at one release: the
// npm host loads it from the package, the Swift servers build VGraph at that tag.
import { existsSync, readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { expect, test } from 'vitest';
import { ENGINE_DIR, FONT_DIR } from '../src/engine.mjs';

const ROOT = path.dirname(path.dirname(fileURLToPath(import.meta.url)));
const json = (file) => JSON.parse(readFileSync(path.join(ROOT, file), 'utf8'));
const npmPin = () => json('package.json').dependencies?.['@vithanco/vgraph'];

test('package.json pins @vithanco/vgraph to one released engine', () => {
  expect(npmPin() ?? 'missing').toMatch(/^\d+\.\d+\.\d+$/);
  expect(json('node_modules/@vithanco/vgraph/package.json').version, 'run npm ci').toBe(npmPin());
});

test('the Swift servers build the engine release the npm host loads', () => {
  const vgraph = json('Package.resolved').pins.find((p) => p.identity === 'vgraph');
  expect(vgraph?.state?.version, 'Package.swift must pin VGraph by URL with exact:').toBe(npmPin());
});

test('the engine and the fonts it measured text with come from that package', () => {
  const pkg = path.join(ROOT, 'node_modules', '@vithanco', 'vgraph');
  expect(ENGINE_DIR).toBe(path.join(pkg, 'Package'));
  expect(FONT_DIR).toBe(path.join(pkg, 'fonts'));
  for (const file of [path.join(ENGINE_DIR, 'VGraphWasm.wasm'), path.join(FONT_DIR, 'DMSans-400.ttf'), path.join(FONT_DIR, 'OFL.txt')]) {
    expect(existsSync(file), file).toBe(true);
  }
});
