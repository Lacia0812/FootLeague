const { Client } = require('pg');
const { readFileSync, readdirSync } = require('node:fs');
const { join, resolve } = require('node:path');
const { createHash } = require('node:crypto');

async function migrate(connectionString = process.env.DATABASE_URL) {
  const client = new Client({ connectionString, connectionTimeoutMillis: 5000 });
  await client.connect();
  try {
    await client.query("SELECT pg_advisory_lock(42002)");
    await client.query(`CREATE TABLE IF NOT EXISTS schema_migrations (
      name text PRIMARY KEY, checksum text NOT NULL, applied_at timestamptz NOT NULL DEFAULT now())`);
    const directory = join(__dirname, 'migrations');
    let applied = 0;
    for (const name of readdirSync(directory).filter(file => file.endsWith('.sql')).sort()) {
      const sql = readFileSync(join(directory, name), 'utf8');
      const checksum = createHash('sha256').update(sql).digest('hex');
      const existing = await client.query('SELECT checksum FROM schema_migrations WHERE name=$1', [name]);
      if (existing.rowCount) {
        if (existing.rows[0].checksum !== checksum) throw new Error('MIGRATION_CHECKSUM_MISMATCH');
        continue;
      }
      await client.query('BEGIN');
      try {
        await client.query("SET LOCAL lock_timeout='5s'; SET LOCAL statement_timeout='60s'; SET LOCAL TIME ZONE 'UTC'");
        await client.query(sql);
        await client.query('INSERT INTO schema_migrations(name,checksum) VALUES($1,$2)', [name, checksum]);
        await client.query('COMMIT');
        applied++;
        console.log(`Applied ${name}`);
      } catch (error) {
        await client.query('ROLLBACK');
        throw error;
      }
    }
    return applied;
  } finally {
    await client.query('SELECT pg_advisory_unlock(42002)').catch(() => {});
    await client.end();
  }
}
module.exports = { migrate };
if (require.main === module) {
  process.loadEnvFile(resolve(__dirname, '../../../.env'));
  migrate().then(count => console.log(`Migration complete: ${count} applied`)).catch(error => {
    console.error(`Migration failed: ${error.code || 'CHECK_SCHEMA_AND_CHECKSUM'}; no credentials logged`);
    process.exitCode = 1;
  });
}
