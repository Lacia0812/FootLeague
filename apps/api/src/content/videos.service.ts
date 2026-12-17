import { Injectable } from '@nestjs/common';
import { AuthStore } from '../auth/store';
import { Permissions } from '../auth/permissions';
import { Identity } from '../auth/sessions';
import { AuthError, object, uuid } from '../auth/input';
import { MatchesService } from '../matches/matches.service';
import { checkVideoUrl, parseVideoSources, plainLine, VideoSource } from './safe';

type Row = Record<string, any>; // eslint-disable-line @typescript-eslint/no-explicit-any -- pg rows are untyped
const MAX_PER_MATCH = 20;
const KINDS = ['HIGHLIGHT', 'FULL'];
const view = (r: Row) => ({ id: r.id, matchId: r.match_id, kind: r.kind, provider: r.provider, url: r.url, label: r.label, createdAt: r.created_at });

/**
 * FR-40: links only (no hosting, no streaming). The URL is validated server-side against an allow-list (VIDEO_ALLOWED_SOURCES) and stored
 * normalised; clients open it via a safe external launch. Writers are the season organizer or the match's referee (same rule as live operations).
 */
@Injectable()
export class VideosService {
  readonly sources: VideoSource[] = parseVideoSources(process.env.VIDEO_ALLOWED_SOURCES);
  constructor(private readonly store: AuthStore, private readonly permissions: Permissions, private readonly matches: MatchesService) {}

  async list(identity: Identity, matchId: string) {
    await this.matches.assertOperator(identity, matchId);
    const rows = (await this.store.pool.query('SELECT * FROM match_videos WHERE match_id=$1 AND removed_at IS NULL ORDER BY created_at,id', [matchId])).rows;
    return { matchId, videos: rows.map(view), allowedSources: this.sources.map(s => s.host + s.path) };
  }

  /** Idempotent per (match, normalised URL): attaching the same link again returns the existing row. */
  async add(identity: Identity, matchId: string, input: unknown, requestId: string) {
    const b = object(input, ['url', 'label', 'kind']);
    const match = await this.matches.assertOperator(identity, matchId) as Row;
    const kind = KINDS.includes(String(b.kind)) ? String(b.kind) : (() => { throw new AuthError('INVALID_INPUT', 'Check the highlighted fields', 422, { kind: ['HIGHLIGHT or FULL'] }); })();
    const checked = checkVideoUrl(b.url, 'url', this.sources);
    const label = plainLine(b.label ?? (kind === 'FULL' ? 'Toàn trận' : 'Highlight'), 'label', 1, 120);
    return this.store.transaction(async c => {
      await c.query('SELECT id FROM matches WHERE id=$1 FOR UPDATE', [matchId]);
      const existing = (await c.query('SELECT * FROM match_videos WHERE match_id=$1 AND url=$2 AND removed_at IS NULL', [matchId, checked.url])).rows[0];
      if (existing) return { ...view(existing), created: false };
      if (Number((await c.query('SELECT count(*) AS n FROM match_videos WHERE match_id=$1 AND removed_at IS NULL', [matchId])).rows[0].n) >= MAX_PER_MATCH) throw new AuthError('VIDEO_LIMIT', 'Too many video links for this match', 409);
      const row = (await c.query('INSERT INTO match_videos(match_id,season_id,kind,provider,url,label,created_by) VALUES($1,$2,$3,$4,$5,$6,$7) RETURNING *', [matchId, match.season_id, kind, checked.provider, checked.url, label, identity.userId])).rows[0];
      await this.permissions.audit(c, identity.userId, 'MATCH_VIDEO_ADDED', 'match_video', row.id, null, { matchId, kind, provider: row.provider, url: row.url, label }, 'Video link attached', requestId);
      return { ...view(row), created: true };
    });
  }

  async remove(identity: Identity, matchId: string, videoId: string, requestId: string) {
    uuid(videoId); await this.matches.assertOperator(identity, matchId);
    return this.store.transaction(async c => {
      const row = (await c.query('SELECT * FROM match_videos WHERE id=$1 AND match_id=$2 FOR UPDATE', [videoId, matchId])).rows[0];
      if (!row) throw new AuthError('NOT_FOUND', 'Not found', 404);
      if (row.removed_at) return { removed: true };
      await c.query('UPDATE match_videos SET removed_at=now(),removed_by=$2 WHERE id=$1', [videoId, identity.userId]);
      await this.permissions.audit(c, identity.userId, 'MATCH_VIDEO_REMOVED', 'match_video', videoId, { matchId, url: row.url, kind: row.kind }, { removed: true }, 'Video link removed', requestId);
      return { removed: true };
    });
  }

  /** Public (PUBLIC seasons only). No video is a normal state: 200 with an empty list, not an error. */
  async publicList(matchId: string) {
    uuid(matchId);
    if (!(await this.store.pool.query('SELECT 1 FROM matches m JOIN seasons s ON s.id=m.season_id WHERE m.id=$1 AND s.is_public', [matchId])).rowCount) throw new AuthError('NOT_FOUND', 'Match not found', 404);
    const rows = (await this.store.pool.query('SELECT * FROM match_videos WHERE match_id=$1 AND removed_at IS NULL ORDER BY kind DESC,created_at,id', [matchId])).rows;
    return { matchId, hasVideo: rows.length > 0, videos: rows.map(r => ({ id: r.id, kind: r.kind, provider: r.provider, url: r.url, label: r.label })) };
  }
}
