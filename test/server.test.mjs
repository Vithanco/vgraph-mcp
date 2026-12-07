import { describe, test, expect } from 'vitest';
import { readFile } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { StdioClientTransport } from '@modelcontextprotocol/sdk/client/stdio.js';

const ROOT = path.dirname(path.dirname(fileURLToPath(import.meta.url)));

describe('server', () => {
  test('lists the tools exactly as the Swift server declared them', async () => {
    const declared = JSON.parse(await readFile(path.join(ROOT, 'tools.json'), 'utf8'));
    const client = new Client({ name: 'test', version: '1' });
    await client.connect(new StdioClientTransport({
      command: process.execPath,
      args: [path.join(ROOT, 'src', 'server.mjs')],
      stderr: 'ignore',
    }));
    try {
      const { tools } = await client.listTools();
      expect(tools).toEqual(declared);
    } finally {
      await client.close();
    }
  }, 20_000);
});
