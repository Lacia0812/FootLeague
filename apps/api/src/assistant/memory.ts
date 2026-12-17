import { Inject, Injectable, OnModuleDestroy } from '@nestjs/common';
import { createClient } from 'redis';
import { createHash } from 'node:crypto';
import { AppConfig } from '../config';
import { AssistantContext } from './types';

/**
 * Short-term assistant memory on the existing Redis, keyed by authenticated user + session (never by conversation id
 * alone, which is not proof of ownership). Guests keep no server memory. Every operation is best effort: if Redis is
 * down the assistant still answers, it only loses follow-up context and retry de-duplication.
 */
export interface Conversation { turns: Array<{ q: string; a: string }>; context: AssistantContext; count: number }
const PREFIX = 'fl:assistant';

@Injectable()
export class AssistantMemory implements OnModuleDestroy {
  private readonly client;
  private connecting?: Promise<unknown>;
  constructor(@Inject('CONFIG') config: AppConfig) {
    this.client = createClient({ url: config.redisUrl, socket: { connectTimeout: 1500, reconnectStrategy: false }, disableOfflineQueue: true });
    this.client.on('error', () => { /* best effort; never log connection details */ });
  }
  private async redis() {
    try {
      if (!this.client.isOpen) { this.connecting ??= this.client.connect().finally(() => { this.connecting = undefined; }); await this.connecting; }
      return this.client;
    } catch { return null; }
  }
  async onModuleDestroy(): Promise<void> { if (this.client.isOpen) this.client.destroy(); }

  private convKey(userId: string, sessionId: string) { return `${PREFIX}:conv:${userId}:${sessionId}`; }

  async load(userId: string, sessionId: string, conversationId: string): Promise<Conversation | null> {
    const r = await this.redis(); if (!r) return null;
    try { const raw = await r.hGet(this.convKey(userId, sessionId), conversationId); return raw ? JSON.parse(raw) as Conversation : null; } catch { return null; }
  }
  async save(userId: string, sessionId: string, conversationId: string, conv: Conversation, ttl: number): Promise<void> {
    const r = await this.redis(); if (!r) return;
    try { const key = this.convKey(userId, sessionId); await r.hSet(key, conversationId, JSON.stringify(conv)); await r.expire(key, ttl); } catch { /* best effort */ }
  }
  async drop(userId: string, sessionId: string, conversationId?: string): Promise<void> {
    const r = await this.redis(); if (!r) return;
    try { if (conversationId) await r.hDel(this.convKey(userId, sessionId), conversationId); else await r.del(this.convKey(userId, sessionId)); } catch { /* best effort */ }
  }
  /** Logout of one session or of every session of the user. */
  async forget(userId: string, sessionId: string, all: boolean): Promise<void> {
    const r = await this.redis(); if (!r) return;
    try {
      if (!all) { await r.del(this.convKey(userId, sessionId)); return; }
      for await (const keys of r.scanIterator({ MATCH: `${PREFIX}:conv:${userId}:*`, COUNT: 100 })) { const list = ([] as string[]).concat(keys as string | string[]); if (list.length) await r.del(list); }
    } catch { /* best effort */ }
  }

  /** Retry de-duplication: same principal + clientMessageId returns the stored reply instead of calling tools/LLM again. */
  private idemKey(principal: string, id: string) { return `${PREFIX}:idem:${createHash('sha256').update(principal).digest('hex').slice(0, 32)}:${id}`; }
  async reply(principal: string, id: string): Promise<{ hash: string; reply: unknown } | null> {
    const r = await this.redis(); if (!r) return null;
    try { const raw = await r.get(this.idemKey(principal, id)); return raw ? JSON.parse(raw) : null; } catch { return null; }
  }
  /** true when this request may proceed (no other request with the same id is in flight). */
  async claim(principal: string, id: string): Promise<boolean> {
    const r = await this.redis(); if (!r) return true;
    try { return (await r.set(`${this.idemKey(principal, id)}:lock`, '1', { NX: true, EX: 60 })) === 'OK'; } catch { return true; }
  }
  async store(principal: string, id: string, hash: string, reply: unknown): Promise<void> {
    const r = await this.redis(); if (!r) return;
    try { await r.set(this.idemKey(principal, id), JSON.stringify({ hash, reply }), { EX: 600 }); await r.del(`${this.idemKey(principal, id)}:lock`); } catch { /* best effort */ }
  }
  async release(principal: string, id: string): Promise<void> {
    const r = await this.redis(); if (!r) return;
    try { await r.del(`${this.idemKey(principal, id)}:lock`); } catch { /* best effort */ }
  }
}
