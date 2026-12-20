import { Body, Controller, Delete, Get, Param, Patch, Post, Put, Query, Req, Res } from '@nestjs/common';
import { ApiBearerAuth, ApiTags } from '@nestjs/swagger';
import type { Request, Response } from 'express';
import { Sessions } from './sessions';
import { Permissions } from './permissions';
import { AuthStore } from './store';
import { createHash } from 'node:crypto';
import { cleanAvatar } from './avatar';
import { AuthError, object, string, uuid } from './input';

@ApiTags('Account and scoped permissions') @ApiBearerAuth()
@Controller()
export class MeController {
  constructor(private readonly sessions: Sessions, private readonly permissions: Permissions, private readonly store: AuthStore) {}
  @Get('me')
  async me(@Req() req: Request, @Res({ passthrough: true }) res: Response) {
    const identity = await this.sessions.authenticate(req.header('authorization')); res.setHeader('Cache-Control', 'no-store');
    const row = (await this.store.pool.query(`SELECT id,display_name AS "displayName",email_normalized AS email,version,(SELECT a.version FROM user_avatars a WHERE a.user_id=u.id) AS "avatarVersion",
      COALESCE((SELECT t.name FROM role_bindings r JOIN teams t ON t.id=r.team_id WHERE r.user_id=u.id AND r.role='TEAM_MANAGER' AND r.revoked_at IS NULL ORDER BY r.created_at LIMIT 1),
        (SELECT t.name FROM players p JOIN team_memberships m ON m.player_id=p.id AND m.ends_at IS NULL JOIN teams t ON t.id=m.team_id WHERE p.user_id=u.id ORDER BY m.starts_at DESC LIMIT 1)) AS "teamName"
      FROM users u WHERE id=$1`, [identity.userId])).rows[0];
    return { ...row, roles: await this.permissions.displayRoles(identity.userId) };
  }
  @Patch('me')
  async update(@Body() input: unknown, @Req() req: Request) {
    const identity = await this.sessions.authenticate(req.header('authorization'));
    const body = object(input, ['displayName','expectedVersion']);
    const name = string(body.displayName, 'displayName', 2, 100);
    if (!Number.isSafeInteger(body.expectedVersion) || Number(body.expectedVersion) < 1) throw new AuthError('INVALID_INPUT', 'Expected version is required', 422);
    const result = await this.store.pool.query('UPDATE users SET display_name=$2 WHERE id=$1 AND version=$3 RETURNING version', [identity.userId, name, body.expectedVersion]);
    if (!result.rowCount) throw new AuthError('VERSION_CONFLICT', 'Profile changed; reload before saving', 409);
    return result.rows[0];
  }
  /** P22.26: profile photo. Private to its owner: no id in the path, the session decides whose picture it is. */
  @Put('me/avatar')
  async setAvatar(@Body() input: unknown, @Req() req: Request) {
    const identity = await this.sessions.authenticate(req.header('authorization'));
    const png = cleanAvatar(input); const version = createHash('sha256').update(png).digest('hex').slice(0, 16);
    await this.store.pool.query(`INSERT INTO user_avatars(user_id,png,version) VALUES($1,$2,$3)
      ON CONFLICT (user_id) DO UPDATE SET png=excluded.png,version=excluded.version,updated_at=now()`, [identity.userId, png, version]);
    return { avatarVersion: version };
  }
  @Get('me/avatar')
  async avatar(@Req() req: Request, @Res() res: Response) {
    const identity = await this.sessions.authenticate(req.header('authorization'));
    const row = (await this.store.pool.query('SELECT png FROM user_avatars WHERE user_id=$1', [identity.userId])).rows[0];
    if (!row) throw new AuthError('NOT_FOUND', 'No profile photo', 404);
    res.setHeader('Content-Type', 'image/png'); res.setHeader('Cache-Control', 'private, no-store'); res.end(row.png);
  }
  @Delete('me/avatar')
  async removeAvatar(@Req() req: Request) {
    const identity = await this.sessions.authenticate(req.header('authorization'));
    await this.store.pool.query('DELETE FROM user_avatars WHERE user_id=$1', [identity.userId]);
    return { avatarVersion: null };
  }
  @Get('me/sessions')
  async devices(@Req() req: Request) {
    const identity = await this.sessions.authenticate(req.header('authorization'));
    return (await this.store.pool.query('SELECT id,device_label AS "deviceLabel",platform,expires_at AS "expiresAt",(id=$2) AS current FROM auth_sessions WHERE user_id=$1 AND revoked_at IS NULL AND expires_at>now() ORDER BY created_at DESC', [identity.userId, identity.sessionId])).rows;
  }
  @Delete('me/sessions/:id')
  async revokeSession(@Param('id') id: string, @Req() req: Request) {
    const identity = await this.sessions.authenticate(req.header('authorization')); uuid(id);
    const result = await this.store.pool.query('UPDATE auth_sessions SET revoked_at=coalesce(revoked_at,now()) WHERE id=$1 AND user_id=$2', [id, identity.userId]);
    if (!result.rowCount) throw new AuthError('NOT_FOUND', 'Session not found', 404);
    return { revoked: true };
  }
  @Get('me/scopes/:type/:id')
  async scope(@Param('type') type: string, @Param('id') id: string, @Req() req: Request) {
    return this.permissions.scope(await this.sessions.authenticate(req.header('authorization')), type, id);
  }
  @Get('me/dashboard')
  async dashboard(@Req() req: Request) {
    const identity = await this.sessions.authenticate(req.header('authorization')); const uid = identity.userId; const db = this.store.pool;
    const roles = await this.permissions.displayRoles(uid);
    // FR-34: every number is computed from the bindings active right now (same scope rule as seasons/managed), never cached on the client.
    const organizer = roles.some(r => r.role === 'ORGANIZER');
    const review = organizer ? (await db.query(`WITH ms AS (SELECT s.id FROM seasons s WHERE EXISTS(SELECT 1 FROM role_bindings r WHERE r.user_id=$1 AND r.role='ORGANIZER' AND r.revoked_at IS NULL
        AND ((r.scope_type='SEASON' AND r.season_id=s.id) OR (r.scope_type='ORGANIZATION' AND r.organization_id=s.organization_id))) AND s.status<>'CANCELLED' AND s.deleted_at IS NULL)
      SELECT (SELECT count(*)::int FROM ms) AS seasons,
        (SELECT count(*)::int FROM registrations g WHERE g.season_id IN (SELECT id FROM ms) AND g.status='SUBMITTED') AS registrations,
        (SELECT count(*)::int FROM matches m WHERE m.season_id IN (SELECT id FROM ms) AND m.status='SUBMITTED') AS reports`, [uid])).rows[0] : null;
    const teams = (await db.query(`SELECT DISTINCT t.id,t.name FROM teams t JOIN role_bindings r ON r.team_id=t.id AND r.user_id=$1 AND r.role='TEAM_MANAGER' AND r.scope_type='TEAM' AND r.revoked_at IS NULL ORDER BY t.name`, [uid])).rows;
    const followed = (await db.query(`SELECT f.competition_id,f.team_id,c.name AS competition,t.name AS team FROM follows f LEFT JOIN competitions c ON c.id=f.competition_id LEFT JOIN teams t ON t.id=f.team_id
      WHERE f.user_id=$1 ORDER BY f.created_at DESC,f.id`, [uid])).rows;
    return { roles, review, teams, followed };
  }
  @Get('admin/users')
  async adminUsers(@Query('q') q: string | undefined, @Query('role') role: string | undefined, @Query('page') page: string | undefined, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    res.setHeader('Cache-Control', 'no-store'); return this.permissions.users(await this.sessions.authenticate(req.header('authorization')), q, role, page);
  }
  @Get('admin/users/counts')
  async adminUserCounts(@Req() req: Request, @Res({ passthrough: true }) res: Response) {
    res.setHeader('Cache-Control', 'no-store'); return this.permissions.userCounts(await this.sessions.authenticate(req.header('authorization')));
  }
  @Get('admin/scopes')
  async adminScopes(@Query('type') type: string | undefined, @Query('q') q: string | undefined, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    res.setHeader('Cache-Control', 'no-store'); return this.permissions.scopes(await this.sessions.authenticate(req.header('authorization')), type, q);
  }
  @Get('admin/audit')
  async adminAudit(@Req() req: Request, @Res({ passthrough: true }) res: Response) {
    res.setHeader('Cache-Control', 'no-store'); return this.permissions.roleAudit(await this.sessions.authenticate(req.header('authorization')));
  }
  @Post('admin/roles')
  async grant(@Body() input: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    return this.permissions.grant(await this.sessions.authenticate(req.header('authorization')), input, String(res.getHeader('X-Request-Id')));
  }
  @Get('admin/audit-logs')
  async auditLogs(@Query() q: Record<string, unknown>, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    res.setHeader('Cache-Control', 'no-store'); return this.permissions.auditLogs(await this.sessions.authenticate(req.header('authorization')), q);
  }
  @Post('admin/users')
  async createUser(@Body() input: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    return this.permissions.createUser(await this.sessions.authenticate(req.header('authorization')), input, String(res.getHeader('X-Request-Id')));
  }
  @Post('admin/users/:id/password')
  async resetPassword(@Param('id') id: string, @Body() input: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    res.status(200); return this.permissions.resetPassword(await this.sessions.authenticate(req.header('authorization')), id, input, String(res.getHeader('X-Request-Id')));
  }
  @Post('admin/users/:id/lock')
  async lock(@Param('id') id: string, @Body() input: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    res.status(200); return this.permissions.setLocked(await this.sessions.authenticate(req.header('authorization')), id, true, input, String(res.getHeader('X-Request-Id')));
  }
  @Post('admin/users/:id/unlock')
  async unlock(@Param('id') id: string, @Body() input: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    res.status(200); return this.permissions.setLocked(await this.sessions.authenticate(req.header('authorization')), id, false, input, String(res.getHeader('X-Request-Id')));
  }
  @Post('admin/seasons/:id/suspend')
  async suspendSeason(@Param('id') id: string, @Body() input: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    res.status(200); return this.permissions.suspendSeason(await this.sessions.authenticate(req.header('authorization')), id, input, String(res.getHeader('X-Request-Id')));
  }
  @Post('admin/seasons/:id/delete')
  async deleteSeason(@Param('id') id: string, @Body() input: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    res.status(200); return this.permissions.deleteSeason(await this.sessions.authenticate(req.header('authorization')), id, input, String(res.getHeader('X-Request-Id')));
  }
  /** P21.U6: now organizer-scoped (BTC of the season). The old admin path is kept as an alias for existing clients/tests. */
  @Post('seasons/:id/single-approver')
  async singleApproverOrganizer(@Param('id') id: string, @Body() input: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    res.status(200); return this.permissions.setSingleApprover(await this.sessions.authenticate(req.header('authorization')), id, input, String(res.getHeader('X-Request-Id')));
  }
  @Post('admin/seasons/:id/single-approver')
  async singleApprover(@Param('id') id: string, @Body() input: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    res.status(200); return this.permissions.setSingleApprover(await this.sessions.authenticate(req.header('authorization')), id, input, String(res.getHeader('X-Request-Id')));
  }
  @Delete('admin/roles/:id')
  async revoke(@Param('id') id: string, @Body() input: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    await this.permissions.revoke(await this.sessions.authenticate(req.header('authorization')), id, input, String(res.getHeader('X-Request-Id')));
    return { revoked: true };
  }
}
