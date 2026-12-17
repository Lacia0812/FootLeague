import { Inject, Injectable, OnModuleDestroy } from '@nestjs/common';
import { Pool } from 'pg';
import { createClient } from 'redis';
import { AppConfig } from '../config';
import { DependencyDto } from './health.dto';

@Injectable()
export class DependenciesService implements OnModuleDestroy {
  private readonly pool: Pool;
  private readonly redis;
  private connecting?: Promise<unknown>;

  constructor(@Inject('CONFIG') config: AppConfig) {
    this.pool = new Pool({ connectionString: config.databaseUrl, max: 4, connectionTimeoutMillis: 1500, query_timeout: 1500 });
    this.pool.on('error', () => { /* Readiness reports dependency failure without logging credentials. */ });
    this.redis = createClient({ url: config.redisUrl, socket: { connectTimeout: 1500, reconnectStrategy: false }, disableOfflineQueue: true });
    this.redis.on('error', () => { /* The probe reports failure; never log raw connection errors. */ });
  }

  private async pingRedis(): Promise<void> {
    if (!this.redis.isOpen) {
      this.connecting ??= this.redis.connect().finally(() => { this.connecting = undefined; });
      await this.connecting;
    }
    const result = await this.redis.ping();
    if (result !== 'PONG') throw new Error('Redis unavailable');
  }

  async probe(): Promise<DependencyDto> {
    const results = await Promise.allSettled([this.pool.query('SELECT 1'), this.pingRedis()]);
    return { postgres: results[0].status === 'fulfilled' ? 'up' : 'down', redis: results[1].status === 'fulfilled' ? 'up' : 'down' };
  }

  async onModuleDestroy(): Promise<void> {
    await this.pool.end();
    if (this.redis.isOpen) this.redis.destroy();
  }
}
