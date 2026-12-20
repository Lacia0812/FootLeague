import { Injectable, OnApplicationShutdown } from '@nestjs/common';
import type { Server as HttpServer } from 'node:http';
import { Server, type Socket } from 'socket.io';
import { createAdapter } from '@socket.io/redis-adapter';
import { createClient } from 'redis';
import { AuthStore } from '../auth/store';
import { Sessions } from '../auth/sessions';

import { MatchesService } from '../matches/matches.service';
import { AuthError, uuid } from '../auth/input';
import { PushDispatcher } from '../notifications/push.dispatcher';

type Q = { query: (sql: string, p?: unknown[]) => Promise<{ rows: Row[] }> };
type Row = Record<string, any>; // eslint-disable-line @typescript-eslint/no-explicit-any

/**
 * Socket.IO transport. HTTP stays authoritative for every write; this only pushes committed outbox events.
 * Rooms: `match:<id>` (public, provisional live data) and `user:<id>` (notifications). Events carry eventId + sequence + version so clients can
 * dedupe, drop stale data and refetch on a gap. A subscriber joins the room before the snapshot is read, so nothing between snapshot and room is lost.
 */
@Injectable()
export class RealtimeService implements OnApplicationShutdown {
  private io?: Server; private timer?: NodeJS.Timeout; private sweepTimer?: NodeJS.Timeout; private busy = false;
  /** Outbox rows that keep failing are parked after this many attempts (next_attempt_at = infinity) instead of retrying forever. */
  static readonly MAX_ATTEMPTS = 10;
  constructor(private readonly store: AuthStore, private readonly sessions: Sessions, private readonly matches: MatchesService, private readonly push: PushDispatcher) {}

  private clients: Array<{ quit: () => Promise<unknown> }> = [];

  /** With a Redis adapter any API instance that dispatches an outbox row reaches the sockets connected to every instance. */
  async attach(http: HttpServer, origins: string[], redisUrl?: string, intervalMs = 700) {
    this.io = new Server(http, { path: '/socket.io', cors: { origin: origins, credentials: true }, serveClient: false, pingInterval: 20000, pingTimeout: 20000 });
    if (redisUrl) {
      // Redis failure must never block start-up or the API: realtime then works per instance (single-node) until restart.
      try {
        const pub = createClient({ url: redisUrl, socket: { connectTimeout: 1500, reconnectStrategy: false } }); const sub = pub.duplicate(); pub.on('error', () => undefined); sub.on('error', () => undefined);
        this.clients = [pub, sub]; await Promise.all([pub.connect(), sub.connect()]); this.io.adapter(createAdapter(pub, sub));
      } catch { /* in-memory adapter */ }
    }
    this.io.on('connection', socket => this.connected(socket));
    this.timer = setInterval(() => void this.tick(), intervalMs); this.timer.unref();
    this.sweepTimer = setInterval(() => void this.sweepSessions().catch(() => undefined), 30_000); this.sweepTimer.unref();
  }

  async onApplicationShutdown() { if (this.timer) clearInterval(this.timer); if (this.sweepTimer) clearInterval(this.sweepTimer); await new Promise<void>(r => this.io ? void this.io.close(() => r()) : r());
    await Promise.all(this.clients.map(x => x.quit().catch(() => undefined))); }

  private connected(socket: Socket) {
    // Handlers are registered synchronously so an early client message is never lost; they wait for authentication to finish.
    const ready = this.authenticateSocket(socket);
    socket.on('subscribe', (msg: unknown, ack?: (r: Row) => void) => void ready.then(() => this.subscribe(socket, msg, ack)));
    socket.on('unsubscribe', (msg: unknown, ack?: (r: Row) => void) => {
      const id = (msg as Row | null)?.matchId; if (typeof id === 'string') void socket.leave('match:' + id); ack?.({ ok: true });
    });
  }

  private async authenticateSocket(socket: Socket) {
    const raw = (socket.handshake.auth as Row | undefined)?.token;
    socket.data.identity = null;
    if (typeof raw === 'string' && raw) {
      try { const identity = await this.sessions.authenticate('Bearer ' + raw); socket.data.identity = identity; await socket.join('user:' + identity.userId); }
      catch { socket.emit('auth_error', { code: 'AUTH_EXPIRED' }); }
    }
  }

  private async subscribe(socket: Socket, msg: unknown, ack?: (r: Row) => void) {
    const reply = ack ?? (() => undefined);
    try {
      const matchId = uuid((msg as Row | null)?.matchId);
      const identity = socket.data.identity as Awaited<ReturnType<Sessions['authenticate']>> | null;
      let snapshot: Row;
      try { snapshot = await this.matches.publicLive(matchId); }
      catch (e) {
        // Private (unpublished) matches are visible only to their operators; everyone else sees the same neutral error.
        if (!identity || !(e instanceof AuthError) || e.getStatus() !== 404) throw e;
        await this.matches.assertOperator(identity, matchId); snapshot = await this.matches.live(identity, matchId);
        socket.data.privateRooms = [...new Set([...((socket.data.privateRooms as string[] | undefined) ?? []), 'match:' + matchId])];
      }
      await socket.join('match:' + matchId);
      // The room is joined first; the client buffers pushed events and discards every version <= watermark.
      reply({ ok: true, watermark: snapshot.liveVersion, snapshot });
    } catch (e) {
      reply({ ok: false, code: e instanceof AuthError ? e.code : 'INTERNAL' });
    }
  }

  /**
   * A socket is authenticated once, at handshake. Sessions that were signed out, revoked or expired since then lose their private
   * channels (user room, operator-only match rooms) but keep the socket, so public live matches continue (review 12/12/2026).
   */
  private strip(socket: { data: Row; leave: (room: string) => unknown; emit: (ev: string, ...a: unknown[]) => unknown }) {
    const identity = socket.data.identity as { userId: string } | null;
    if (identity) void socket.leave('user:' + identity.userId);
    for (const room of (socket.data.privateRooms as string[] | undefined) ?? []) void socket.leave(room);
    socket.data.identity = null; socket.data.privateRooms = [];
    socket.emit('auth_error', { code: 'AUTH_EXPIRED' });
  }
  /** Periodic check of this instance's sockets; exported for tests. Returns how many sockets were stripped. */
  async sweepSessions(): Promise<number> {
    if (!this.io) return 0;
    const sockets = [...this.io.of('/').sockets.values()].filter(s => s.data.identity);
    if (!sockets.length) return 0;
    const ids = [...new Set(sockets.map(s => (s.data.identity as { sessionId: string }).sessionId))];
    const alive = new Set((await this.store.pool.query("SELECT s.id FROM auth_sessions s JOIN users u ON u.id=s.user_id WHERE s.id=ANY($1::uuid[]) AND s.revoked_at IS NULL AND s.expires_at>now() AND u.status='ACTIVE'", [ids])).rows.map(r => r.id as string));
    let n = 0;
    for (const s of sockets) if (!alive.has((s.data.identity as { sessionId: string }).sessionId)) { this.strip(s); n++; }
    return n;
  }
  /** Immediate variant on sign-out, across instances through the adapter. Best effort: the sweep catches anything missed. */
  async revokeSession(userId: string, sessionId: string, all: boolean): Promise<void> {
    if (!this.io) return;
    try {
      for (const s of await this.io.in('user:' + userId).fetchSockets()) if (all || (s.data.identity as { sessionId?: string } | null)?.sessionId === sessionId) this.strip(s);
    } catch { /* adapter timeout: the periodic sweep removes it within 30 s */ }
  }

  /** One dispatch pass; exported for tests. */
  async tick() {
    if (this.busy || !this.io) return; this.busy = true;
    try { await this.dispatch(); } catch { /* the next pass retries; errors never leak payloads */ } finally { this.busy = false; }
  }

  async dispatch() {
    const c = await this.store.pool.connect();
    try {
      await c.query('BEGIN'); const after: Array<() => void> = [];
      const rows = (await c.query("SELECT * FROM outbox_events WHERE status IN ('PENDING','RETRY') AND next_attempt_at<=now() ORDER BY occurred_at,sequence LIMIT 50 FOR UPDATE SKIP LOCKED")).rows as Row[];
      for (const r of rows) {
        await c.query('SAVEPOINT one');
        try {
          const out: Array<() => void> = []; await this.deliver(c, r, out); after.push(...out);
          await c.query("UPDATE outbox_events SET status='SENT',sent_at=now(),attempts=attempts+1 WHERE id=$1", [r.id]);
        } catch {
          await c.query('ROLLBACK TO SAVEPOINT one');
          await c.query("UPDATE outbox_events SET status='RETRY',attempts=attempts+1,next_attempt_at=CASE WHEN attempts+1>=$2 THEN 'infinity'::timestamptz ELSE now()+(LEAST(300,power(2,attempts+1))||' seconds')::interval END WHERE id=$1", [r.id, RealtimeService.MAX_ATTEMPTS]);
        }
      }
      await c.query('COMMIT');
      for (const send of after) send(); // pushed only once the rows (notifications, SENT marks) are durable
    } catch (e) { await c.query('ROLLBACK').catch(() => undefined); throw e; }
    finally { c.release(); }
  }

  private async deliver(c: Q, r: Row, out: Array<() => void>) {
    const payload: Row = { ...(r.payload as Row) }; delete payload.actor;
    const matchStream = r.aggregate_type === 'MATCH_LIVE' || r.aggregate_type === 'MATCH_RESULT';
    if (matchStream && r.visibility !== 'PUBLIC') {
      // Keep the version stream gap-free for public viewers without exposing private content.
      out.push(() => this.io?.to('match:' + r.aggregate_id).emit('match', this.envelope(r, 'MATCH_UPDATED', {})));
    } else if (matchStream) {
      out.push(() => this.io?.to('match:' + r.aggregate_id).emit('match', this.envelope(r, r.event_type, payload)));
    }
    if (r.aggregate_type === 'MATCH_RESULT' && r.event_type === 'RESULT_CONFIRMED') await this.notify(c, r, 'RESULT_CONFIRMED', out);
    if (r.aggregate_type === 'MATCH_LIVE' && r.event_type === 'MATCH_PHASE_CHANGED' && payload.command === 'KICK_OFF') await this.notify(c, r, 'MATCH_STARTED', out);
    if (r.aggregate_type === 'CONTENT' && r.event_type === 'NEWS_PUBLISHED') await this.notifyNews(c, r, out);
    if (r.aggregate_type === 'SEASON_SCHEDULE' && r.event_type === 'SCHEDULE_PUBLISHED') await this.notifySchedule(c, r, payload, out);
    if (r.aggregate_type === 'MATCH' && r.event_type === 'MATCH_POSTPONED') await this.notify(c, r, 'MATCH_POSTPONED', out);
    if (r.aggregate_type === 'REGISTRATION' && r.event_type === 'REGISTRATION_DECIDED') await this.notifyRegistration(c, r, out);
    if (r.aggregate_type === 'REFEREE_DUTY' && r.event_type === 'REFEREE_DECLINED') await this.notifyRefereeDeclined(c, r, out);
  }

  /** P21.U5: a referee declined an assignment → the season's organizers (organization- or season-scoped) are told, with the reason. */
  private async notifyRefereeDeclined(c: Q, r: Row, out: Array<() => void>) {
    const p = r.payload as Row;
    const m = (await c.query(`SELECT m.id,s.id AS season_id,s.organization_id,s.name AS season,COALESCE(h.snapshot->>'name','') AS home,COALESCE(a.snapshot->>'name','') AS away,u.display_name AS referee
      FROM matches m JOIN seasons s ON s.id=m.season_id JOIN match_slots hs ON hs.match_id=m.id AND hs.side='HOME' JOIN match_slots aws ON aws.match_id=m.id AND aws.side='AWAY'
      LEFT JOIN season_teams h ON h.id=hs.resolved_team_id LEFT JOIN season_teams a ON a.id=aws.resolved_team_id LEFT JOIN users u ON u.id=$2 WHERE m.id=$1`, [r.aggregate_id, p.refereeUserId ?? null])).rows[0];
    if (!m) return;
    const users = (await c.query(`SELECT DISTINCT user_id FROM role_bindings WHERE role='ORGANIZER' AND revoked_at IS NULL AND ((scope_type='ORGANIZATION' AND organization_id=$1) OR (scope_type='SEASON' AND season_id=$2))`, [m.organization_id, m.season_id])).rows;
    const payload = { home: m.home, away: m.away, seasonId: m.season_id, season: m.season, referee: m.referee ?? '', reason: p.reason ?? '' };
    for (const u of users) await this.insertNotification(c, out, u.user_id, 'outbox:' + r.id, 'REFEREE_DECLINED', 'MATCH', m.id, payload);
  }

  private async insertNotification(c: Q, out: Array<() => void>, userId: string, dedupeKey: string, eventType: string, targetType: string, targetId: string, payload: Row) {
    const n = (await c.query(`INSERT INTO notifications(user_id,dedupe_key,event_type,target_type,target_id,payload) VALUES($1,$2,$3,$4,$5,$6) ON CONFLICT(user_id,dedupe_key) DO NOTHING RETURNING id,created_at`,
      [userId, dedupeKey, eventType, targetType, targetId, JSON.stringify(payload)])).rows[0];
    if (n) this.announce(out, n, userId, eventType, targetType, targetId, payload);
  }

  /**
   * FR-16/FR-30: a schedule publication. First publication → SCHEDULE_PUBLISHED to everyone following the competition or a team of the season;
   * a republication → SCHEDULE_CHANGED only when some match moved (time/pitch), to competition followers and to followers/managers of the teams that moved.
   * Visibility is re-checked at delivery time: in a non-public season only the teams' managers are told.
   */
  private async notifySchedule(c: Q, r: Row, p: Row, out: Array<() => void>) {
    const season = (await c.query('SELECT id,slug,name,competition_id,is_public FROM seasons WHERE id=$1', [r.aggregate_id])).rows[0];
    if (!season) return;
    const changed = Array.isArray(p.changedMatchIds) ? (p.changedMatchIds as string[]) : [];
    const republished = p.republished === true;
    if (republished && !changed.length) return;
    const teams = republished
      ? (await c.query(`SELECT DISTINCT st.team_id FROM match_slots ms JOIN season_teams st ON st.id=ms.resolved_team_id WHERE ms.match_id=ANY($1::uuid[])`, [changed])).rows.map(x => x.team_id)
      : (await c.query('SELECT team_id FROM season_teams WHERE season_id=$1', [season.id])).rows.map(x => x.team_id);
    const users = (await c.query(`SELECT user_id FROM follows WHERE $3 AND (competition_id=$1 OR team_id=ANY($2::uuid[]))
      UNION SELECT user_id FROM role_bindings WHERE role='TEAM_MANAGER' AND scope_type='TEAM' AND revoked_at IS NULL AND team_id=ANY($2::uuid[])
      UNION SELECT rp.user_id FROM schedule_assignments a JOIN referee_team_members rm ON rm.referee_team_id=a.referee_team_id AND (rm.ends_at IS NULL OR rm.ends_at>now()) JOIN referee_profiles rp ON rp.id=rm.referee_id
        WHERE a.match_id=ANY($4::uuid[]) AND (a.schedule_version_id=$5 OR a.schedule_version_id=(SELECT base_version_id FROM schedule_versions WHERE id=$5))`,
      [season.competition_id, teams, season.is_public === true, changed, typeof p.versionId === 'string' ? p.versionId : null])).rows; // P21.U5: the referees of moved matches (old and new crew) are told too
    const eventType = republished ? 'SCHEDULE_CHANGED' : 'SCHEDULE_PUBLISHED';
    const payload = { seasonId: season.id, slug: season.slug, season: season.name, versionNo: p.versionNo ?? null, changedMatches: republished ? changed.length : null };
    for (const u of users) await this.insertNotification(c, out, u.user_id, 'outbox:' + r.id, eventType, 'SEASON', season.id, payload);
  }

  /** FR-30: a registration (team dossier) was approved / rejected / sent back. Only the team's active managers are told; the reason goes only to them. */
  private async notifyRegistration(c: Q, r: Row, out: Array<() => void>) {
    const reg = (await c.query(`SELECT rg.id,rg.status,rg.reason,rg.team_id,t.name AS team,s.name AS season FROM registrations rg JOIN teams t ON t.id=rg.team_id JOIN seasons s ON s.id=rg.season_id WHERE rg.id=$1`, [r.aggregate_id])).rows[0];
    const status = (r.payload as Row)?.status;
    if (!reg || typeof status !== 'string') return;
    const managers = (await c.query("SELECT DISTINCT user_id FROM role_bindings WHERE role='TEAM_MANAGER' AND scope_type='TEAM' AND team_id=$1 AND revoked_at IS NULL", [reg.team_id])).rows;
    // P22.46: private to the team's managers, so the organizer's reason for REJECTED / NEEDS_UPDATE is included.
    const payload = { registrationId: reg.id, status, team: reg.team, season: reg.season, ...(status !== 'APPROVED' && reg.reason ? { reason: reg.reason } : {}) };
    for (const m of managers) await this.insertNotification(c, out, m.user_id, 'outbox:' + r.id, 'REGISTRATION_DECIDED', 'REGISTRATION', reg.id, payload);
  }

  private envelope(r: Row, type: string, payload: Row) {
    return { eventId: r.id, matchId: r.aggregate_id, stream: r.aggregate_type, sequence: Number(r.sequence), version: r.aggregate_version, type, payload, occurredAt: r.occurred_at };
  }

  private async followers(c: Q, matchId: string) {
    return (await c.query(`SELECT DISTINCT f.user_id,m.season_id,COALESCE(h.snapshot->>'name','') AS home,COALESCE(a.snapshot->>'name','') AS away FROM matches m JOIN seasons s ON s.id=m.season_id
      JOIN match_slots hs ON hs.match_id=m.id AND hs.side='HOME' JOIN match_slots aws ON aws.match_id=m.id AND aws.side='AWAY'
      LEFT JOIN season_teams h ON h.id=hs.resolved_team_id LEFT JOIN season_teams a ON a.id=aws.resolved_team_id
      JOIN follows f ON (f.competition_id=s.competition_id OR f.team_id IN (h.team_id,a.team_id)) WHERE m.id=$1 AND s.is_public`, [matchId])).rows;
  }

  private async notify(c: Q, r: Row, eventType: string, out: Array<() => void>) {
    // P22.46: a postponement carries the organizer's public reason (the outbox event is PUBLIC).
    const reason = eventType === 'MATCH_POSTPONED' && typeof (r.payload as Row)?.reason === 'string' ? (r.payload as Row).reason as string : undefined;
    for (const f of await this.followers(c, r.aggregate_id)) {
      const payload = { home: f.home, away: f.away, seasonId: f.season_id, ...(reason ? { reason } : {}) };
      const n = (await c.query(`INSERT INTO notifications(user_id,dedupe_key,event_type,target_type,target_id,payload) VALUES($1,$2,$3,'MATCH',$4,$5) ON CONFLICT(user_id,dedupe_key) DO NOTHING RETURNING id,created_at`,
        [f.user_id, 'outbox:' + r.id, eventType, r.aggregate_id, JSON.stringify(payload)])).rows[0];
      if (n) this.announce(out, n, f.user_id, eventType, 'MATCH', r.aggregate_id, payload);
    }
  }

  /** In-app notification is already durable; after commit it is pushed to sockets and offered (best-effort, opt-in) to the push dispatcher. */
  private announce(out: Array<() => void>, n: Row, userId: string, eventType: string, targetType: string, targetId: string, payload: Row) {
    out.push(() => this.io?.to('user:' + userId).emit('notification', { id: n.id, eventType, targetType, targetId, payload, createdAt: n.created_at, read: false }));
    out.push(() => void this.push.dispatch({ id: n.id, userId, eventType, targetType, targetId, payload }));
  }

  /** FR-32: first publication of a news item. Re-checks PUBLISHED + public season at delivery time so a draft or retracted item never notifies. */
  private async notifyNews(c: Q, r: Row, out: Array<() => void>) {
    const item = (await c.query("SELECT ci.id,ci.title,s.id AS season_id,s.slug,s.competition_id FROM content_items ci JOIN seasons s ON s.id=ci.season_id WHERE ci.id=$1 AND ci.kind='NEWS' AND ci.status='PUBLISHED' AND s.is_public", [r.aggregate_id])).rows[0];
    if (!item) return;
    const users = (await c.query('SELECT DISTINCT f.user_id FROM follows f WHERE f.competition_id=$1 OR f.team_id IN (SELECT team_id FROM season_teams WHERE season_id=$2)', [item.competition_id, item.season_id])).rows;
    const payload = { title: item.title, slug: item.slug, seasonId: item.season_id, itemId: item.id };
    for (const f of users) {
      const n = (await c.query(`INSERT INTO notifications(user_id,dedupe_key,event_type,target_type,target_id,payload) VALUES($1,$2,'NEWS_PUBLISHED','SEASON',$3,$4) ON CONFLICT(user_id,dedupe_key) DO NOTHING RETURNING id,created_at`,
        [f.user_id, 'news:' + item.id, item.season_id, JSON.stringify(payload)])).rows[0];
      if (n) this.announce(out, n, f.user_id, 'NEWS_PUBLISHED', 'SEASON', item.season_id, payload);
    }
  }
}
