import { Body, Controller, Delete, Get, Param, Post, Put, Req, Res } from '@nestjs/common';
import { ApiBearerAuth, ApiTags } from '@nestjs/swagger';
import type { Request, Response } from 'express';
import { AuthStore } from '../auth/store';
import { Sessions } from '../auth/sessions';
import { AuthError, object, uuid } from '../auth/input';

@ApiTags('Follows and notifications') @ApiBearerAuth()
@Controller('me')
export class SocialController {
  constructor(private readonly store: AuthStore, private readonly sessions: Sessions) {}
  private who(req: Request) { return this.sessions.authenticate(req.header('authorization')); }

  @Get('follows') async follows(@Req() req: Request, @Res({ passthrough: true }) res: Response) {
    res.setHeader('Cache-Control', 'no-store'); const u = await this.who(req);
    const rows = (await this.store.pool.query(`SELECT f.id,f.competition_id,f.team_id,c.name AS competition,t.name AS team FROM follows f LEFT JOIN competitions c ON c.id=f.competition_id LEFT JOIN teams t ON t.id=f.team_id WHERE f.user_id=$1 ORDER BY f.created_at DESC`, [u.userId])).rows;
    return { follows: rows.map(r => ({ id: r.id, competitionId: r.competition_id, teamId: r.team_id, name: r.competition ?? r.team, kind: r.competition_id ? 'COMPETITION' : 'TEAM' })) };
  }

  /** Idempotent: following twice returns the same follow. Only publicly visible targets can be followed (same 404 as unknown). */
  @Put('follows') async follow(@Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    const u = await this.who(req); const o = object(b ?? {}, ['competitionId', 'teamId']);
    if ((o.competitionId === undefined) === (o.teamId === undefined)) throw new AuthError('VALIDATION_FAILED', 'Provide exactly one of competitionId or teamId', 422, { competitionId: ['Provide exactly one target'] });
    const competitionId = o.competitionId === undefined ? null : uuid(o.competitionId); const teamId = o.teamId === undefined ? null : uuid(o.teamId);
    const visible = competitionId
      ? (await this.store.pool.query('SELECT 1 FROM seasons WHERE competition_id=$1 AND is_public LIMIT 1', [competitionId])).rowCount
      : (await this.store.pool.query('SELECT 1 FROM season_teams st JOIN seasons s ON s.id=st.season_id WHERE st.team_id=$1 AND s.is_public LIMIT 1', [teamId])).rowCount;
    if (!visible) throw new AuthError('NOT_FOUND', 'Target not found', 404);
    const row = (await this.store.pool.query(`INSERT INTO follows(user_id,competition_id,team_id) VALUES($1,$2,$3) ON CONFLICT(user_id,competition_id,team_id) DO UPDATE SET user_id=EXCLUDED.user_id RETURNING id,(xmax=0) AS created`, [u.userId, competitionId, teamId])).rows[0];
    res.status(row.created ? 201 : 200); return { id: row.id, created: row.created };
  }

  @Delete('follows/:id') async unfollow(@Param('id') id: string, @Req() req: Request) {
    const u = await this.who(req); await this.store.pool.query('DELETE FROM follows WHERE id=$1 AND user_id=$2', [uuid(id), u.userId]); return { removed: true };
  }

  @Get('notifications') async notifications(@Req() req: Request, @Res({ passthrough: true }) res: Response) {
    res.setHeader('Cache-Control', 'no-store'); const u = await this.who(req);
    const rows = (await this.store.pool.query('SELECT id,event_type,target_type,target_id,payload,read_at,created_at FROM notifications WHERE user_id=$1 ORDER BY created_at DESC LIMIT 100', [u.userId])).rows;
    return { unread: rows.filter(r => !r.read_at).length, notifications: rows.map(r => ({ id: r.id, eventType: r.event_type, targetType: r.target_type, targetId: r.target_id, payload: r.payload, read: !!r.read_at, createdAt: r.created_at })) };
  }

  @Post('notifications/read-all') async readAll(@Req() req: Request, @Res({ passthrough: true }) res: Response) {
    res.status(200); const u = await this.who(req);
    return { updated: (await this.store.pool.query('UPDATE notifications SET read_at=now() WHERE user_id=$1 AND read_at IS NULL', [u.userId])).rowCount };
  }

  @Post('notifications/:id/read') async read(@Param('id') id: string, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    res.status(200); const u = await this.who(req);
    const r = await this.store.pool.query('UPDATE notifications SET read_at=COALESCE(read_at,now()) WHERE id=$1 AND user_id=$2 RETURNING id', [uuid(id), u.userId]);
    if (!r.rowCount) throw new AuthError('NOT_FOUND', 'Notification not found', 404);
    return { read: true };
  }
}
