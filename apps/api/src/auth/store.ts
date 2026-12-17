import { Inject, Injectable, OnModuleDestroy } from '@nestjs/common';
import { Pool, PoolClient } from 'pg';
import { AppConfig } from '../config';
import { digest } from './crypto';
import { AuthError } from './input';

@Injectable()
export class AuthStore implements OnModuleDestroy {
  readonly pool: Pool;
  constructor(@Inject('CONFIG') config: AppConfig) { this.pool = new Pool({ connectionString: config.databaseUrl, max: 5 }); }
  async onModuleDestroy(): Promise<void> { await this.pool.end(); }
  async transaction<T>(run: (c: PoolClient) => Promise<T>): Promise<T> {
    const c = await this.pool.connect();
    try { await c.query('BEGIN'); const result = await run(c); await c.query('COMMIT'); return result; }
    catch (error) { await c.query('ROLLBACK'); throw error; }
    finally { c.release(); }
  }
  async limit(key: string, max: number, seconds = 900): Promise<void> {
    const { rows } = await this.pool.query(`INSERT INTO auth_rate_limits(key_hash,hits,resets_at) VALUES($1,1,now()+$2*interval '1 second')
      ON CONFLICT(key_hash) DO UPDATE SET hits=CASE WHEN auth_rate_limits.resets_at<=now() THEN 1 ELSE auth_rate_limits.hits+1 END,
      resets_at=CASE WHEN auth_rate_limits.resets_at<=now() THEN now()+$2*interval '1 second' ELSE auth_rate_limits.resets_at END RETURNING hits`, [digest(key), seconds]);
    if (rows[0].hits > max) throw new AuthError('RATE_LIMITED', 'Too many attempts; try again later', 429);
  }
}
