import { writeFileSync } from 'node:fs';
import { createApp } from './app';

async function main(): Promise<void> {
  const { app, document } = await createApp({ port: 3000, databaseUrl: 'postgresql://localhost/unused', redisUrl: 'redis://localhost:6379', origins: ['http://localhost:8080'], production: false });
  writeFileSync('../../packages/contracts/openapi.json', JSON.stringify(document, null, 2) + '\n');
  await app.close();
}
void main();
