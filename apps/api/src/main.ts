import { createApp } from './app';
import { loadConfig } from './config';

async function main(): Promise<void> {
  const config = loadConfig();
  const { app } = await createApp(config);
  await app.listen(config.port, '0.0.0.0');
  console.log(JSON.stringify({ level: 'info', event: 'started', service: 'footleague-api', port: config.port }));
}
void main().catch(() => {
  console.error(JSON.stringify({ level: 'error', event: 'startup_failed', message: 'Check server configuration and dependencies' }));
  process.exitCode = 1;
});
