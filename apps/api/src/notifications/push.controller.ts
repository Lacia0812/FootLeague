import { Body, Controller, Delete, Get, Param, Put, Req, Res } from '@nestjs/common';
import { ApiBearerAuth, ApiTags } from '@nestjs/swagger';
import type { Request, Response } from 'express';
import { createHash } from 'node:crypto';
import { AuthStore } from '../auth/store';
import { Sessions } from '../auth/sessions';
import { AuthError, object, uuid } from '../auth/input';
import { PushDispatcher } from './push.dispatcher';
import { PUSH_CATEGORIES, PUSH_PLATFORMS } from './push.provider';

const invalid = (field: string, message: string) => new AuthError('INVALID_INPUT', 'Check the highlighted fields', 422, { [field]: [message] });
const MAX_DEVICES = 10;

@ApiTags('Push opt-in and notification preferences') @ApiBearerAuth()
@Controller('me')
export class PushController {
  constructor(private readonly store: AuthStore, private readonly sessions: Sessions, private readonly push: PushDispatcher) {}
  private who(req: Request) { return this.sessions.authenticate(req.header('authorization')); }

  /** Idempotent by token: registering the same token again refreshes last-seen (200); a token that moves to another account is re-bound to the newest signed-in user. The token is never echoed. */
  @Put('push-devices') async register(@Body() input: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    const u = await this.who(req); const b = object(input, ['platform', 'token', 'label']);
    if (!(PUSH_PLATFORMS as readonly string[]).includes(String(b.platform))) throw invalid('platform', 'ANDROID, IOS or WEB');
    if (typeof b.token !== 'string' || b.token.length < 16 || b.token.length > 4096 || !/^[\x21-\x7e]+$/.test(b.token)) throw invalid('token', 'Opaque device token of 16–4096 visible characters');
    if (b.label !== undefined && b.label !== null && (typeof b.label !== 'string' || [...b.label].length > 80 || /[<>]/.test(b.label) || [...b.label].some(ch => ch.charCodeAt(0) < 32))) throw invalid('label', 'At most 80 characters');
    const hash = createHash('sha256').update(b.token).digest('hex');
    const row = await this.store.transaction(async c => {
      await c.query('SELECT id FROM users WHERE id=$1 FOR UPDATE', [u.userId]);
      const known = (await c.query('SELECT user_id,revoked_at FROM push_devices WHERE token_hash=$1', [hash])).rows[0];
      if (!known || known.user_id !== u.userId || known.revoked_at) {
        const active = Number((await c.query('SELECT count(*) AS n FROM push_devices WHERE user_id=$1 AND revoked_at IS NULL AND token_hash<>$2', [u.userId, hash])).rows[0].n);
        if (active >= MAX_DEVICES) throw new AuthError('DEVICE_LIMIT', 'Too many registered devices; remove one first', 409);
      }
      return (await c.query(`INSERT INTO push_devices(user_id,session_id,platform,token,token_hash,label) VALUES($1,$2,$3,$4,$5,$6)
        ON CONFLICT(token_hash) DO UPDATE SET user_id=EXCLUDED.user_id,session_id=EXCLUDED.session_id,platform=EXCLUDED.platform,label=COALESCE(EXCLUDED.label,push_devices.label),last_seen_at=now(),revoked_at=NULL
        RETURNING id,platform,(xmax=0) AS created`, [u.userId, u.sessionId, b.platform, b.token, hash, b.label ?? null])).rows[0];
    });
    res.status(row.created ? 201 : 200); return { id: row.id, platform: row.platform, created: row.created };
  }

  @Get('push-devices') async devices(@Req() req: Request, @Res({ passthrough: true }) res: Response) {
    res.setHeader('Cache-Control', 'no-store'); const u = await this.who(req);
    const rows = (await this.store.pool.query('SELECT id,platform,label,created_at,last_seen_at,(session_id=$2) AS current FROM push_devices WHERE user_id=$1 AND revoked_at IS NULL ORDER BY last_seen_at DESC', [u.userId, u.sessionId])).rows;
    return { devices: rows.map(r => ({ id: r.id, platform: r.platform, label: r.label, createdAt: r.created_at, lastSeenAt: r.last_seen_at, current: !!r.current })) };
  }

  @Delete('push-devices/:id') async revoke(@Param('id') id: string, @Req() req: Request) {
    const u = await this.who(req);
    const r = await this.store.pool.query('UPDATE push_devices SET revoked_at=COALESCE(revoked_at,now()) WHERE id=$1 AND user_id=$2', [uuid(id), u.userId]);
    if (!r.rowCount) throw new AuthError('NOT_FOUND', 'Device not found', 404);
    return { revoked: true };
  }

  private async prefs(userId: string) {
    const rows = (await this.store.pool.query('SELECT category,push_enabled FROM notification_preferences WHERE user_id=$1', [userId])).rows;
    const devices = Number((await this.store.pool.query('SELECT count(*) AS n FROM push_devices WHERE user_id=$1 AND revoked_at IS NULL', [userId])).rows[0].n);
    return { push: { available: this.push.available }, inApp: { always: true }, devices, categories: PUSH_CATEGORIES.map(category => ({ category, pushEnabled: rows.find(r => r.category === category)?.push_enabled === true })) };
  }
  @Get('notification-preferences') async preferences(@Req() req: Request, @Res({ passthrough: true }) res: Response) {
    res.setHeader('Cache-Control', 'no-store'); return this.prefs((await this.who(req)).userId);
  }
  /** Partial update: `{categories:{NEWS:true}}`. Default for every category is OFF; in-app notifications are never affected. */
  @Put('notification-preferences') async savePreferences(@Body() input: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    res.setHeader('Cache-Control', 'no-store'); const u = await this.who(req);
    const b = object(input, ['categories']); const cats = object(b.categories ?? {}, [...PUSH_CATEGORIES]);
    for (const [k, v] of Object.entries(cats)) if (typeof v !== 'boolean') throw invalid(k, 'true or false');
    await this.store.transaction(async c => {
      for (const [k, v] of Object.entries(cats)) await c.query('INSERT INTO notification_preferences(user_id,category,push_enabled) VALUES($1,$2,$3) ON CONFLICT(user_id,category) DO UPDATE SET push_enabled=EXCLUDED.push_enabled,updated_at=now()', [u.userId, k, v]);
    });
    return this.prefs(u.userId);
  }
}
