import { Body, Controller, Delete, Get, Param, Patch, Post, Put, Query, Req, Res } from '@nestjs/common';
import { ApiBearerAuth, ApiTags } from '@nestjs/swagger';
import type { Request, Response } from 'express';
import { Sessions } from '../auth/sessions';
import { TeamsService } from './teams.service';
import { RegistrationsService } from './registrations.service';
import { RosterImportService } from './roster-import.service';

const rid = (res: Response) => String(res.getHeader('X-Request-Id'));

@ApiTags('Teams, players and registrations') @ApiBearerAuth()
@Controller()
export class TeamsController {
  constructor(private readonly sessions: Sessions, private readonly teams: TeamsService, private readonly registrations: RegistrationsService, private readonly rosterImports: RosterImportService) {}
  private who(req: Request) { return this.sessions.authenticate(req.header('authorization')); }
  private private_(res: Response) { res.setHeader('Cache-Control', 'no-store'); }

  @Post('teams')
  async createTeam(@Body() body: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.status(201); return this.teams.createTeam(await this.who(req), body, rid(res)); }
  @Get('me/teams')
  async myTeams(@Req() req: Request, @Res({ passthrough: true }) res: Response) { this.private_(res); return this.teams.myTeams(await this.who(req)); }
  @Get('teams/:id')
  async team(@Param('id') id: string, @Req() req: Request, @Res({ passthrough: true }) res: Response) { this.private_(res); return this.teams.getTeam(await this.who(req), id); }
  @Patch('teams/:id')
  async updateTeam(@Param('id') id: string, @Body() body: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { return this.teams.updateTeam(await this.who(req), id, body, rid(res)); }
  @Get('teams/:id/players')
  async players(@Param('id') id: string, @Req() req: Request, @Res({ passthrough: true }) res: Response) { this.private_(res); return this.teams.listPlayers(await this.who(req), id); }
  @Post('teams/:id/players')
  async addPlayer(@Param('id') id: string, @Body() body: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.status(201); return this.teams.addPlayer(await this.who(req), id, body, rid(res)); }
  @Patch('teams/:id/players/:playerId')
  async updatePlayer(@Param('id') id: string, @Param('playerId') playerId: string, @Body() body: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { return this.teams.updatePlayer(await this.who(req), id, playerId, body, rid(res)); }
  @Delete('teams/:id/players/:playerId/account')
  async unlinkPlayer(@Param('id') id: string, @Param('playerId') playerId: string, @Req() req: Request, @Res({ passthrough: true }) res: Response) { return this.teams.unlinkPlayer(await this.who(req), id, playerId, rid(res)); }
  @Delete('teams/:id/players/:playerId')
  async removePlayer(@Param('id') id: string, @Param('playerId') playerId: string, @Req() req: Request, @Res({ passthrough: true }) res: Response) { return this.teams.removePlayer(await this.who(req), id, playerId, rid(res)); }

  @Post('registrations')
  async createBySlug(@Body() body: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.status(201); return this.registrations.createBySlug(await this.who(req), body, rid(res)); }
  @Post('seasons/:id/registrations')
  async create(@Param('id') id: string, @Body() body: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.status(201); return this.registrations.create(await this.who(req), id, body, rid(res)); }
  @Get('seasons/:id/registrations')
  async list(@Param('id') id: string, @Query('status') status: string | undefined, @Req() req: Request, @Res({ passthrough: true }) res: Response) { this.private_(res); return this.registrations.listForSeason(await this.who(req), id, status); }
  @Get('seasons/:id/identity-reviews')
  async reviews(@Param('id') id: string, @Query('status') status: string | undefined, @Req() req: Request, @Res({ passthrough: true }) res: Response) { this.private_(res); return this.registrations.listReviews(await this.who(req), id, status); }
  @Get('me/registrations')
  async mine(@Req() req: Request, @Res({ passthrough: true }) res: Response) { this.private_(res); return this.registrations.mine(await this.who(req)); }
  @Get('registrations/:id')
  async registration(@Param('id') id: string, @Req() req: Request, @Res({ passthrough: true }) res: Response) { this.private_(res); return this.registrations.get(await this.who(req), id); }
  @Put('registrations/:id/roster')
  async roster(@Param('id') id: string, @Body() body: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { return this.registrations.saveRoster(await this.who(req), id, body, rid(res)); }
  @Post('registrations/:id/roster-imports/preview')
  async previewImport(@Param('id') id: string, @Body() body: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { this.private_(res); res.status(201); return this.rosterImports.preview(await this.who(req), id, body); }
  @Post('registrations/:id/roster-imports/:batchId/commit')
  async commitImport(@Param('id') id: string, @Param('batchId') batchId: string, @Body() body: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { this.private_(res); res.status(200); return this.rosterImports.commit(await this.who(req), id, batchId, body, rid(res)); }
  @Post('registrations/:id/submit')
  async submit(@Param('id') id: string, @Body() body: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.status(200); return this.registrations.submit(await this.who(req), id, body, rid(res)); }
  @Post('registrations/:id/reopen')
  async reopen(@Param('id') id: string, @Body() body: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.status(200); return this.registrations.reopen(await this.who(req), id, body, rid(res)); }
  @Post('registrations/:id/withdraw')
  async withdraw(@Param('id') id: string, @Body() body: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.status(200); return this.registrations.withdraw(await this.who(req), id, body, rid(res)); }
  @Post('registrations/:id/exception')
  async exception(@Param('id') id: string, @Body() body: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.status(200); return this.registrations.exception(await this.who(req), id, body, rid(res)); }
  @Post('registrations/:id/decision')
  async decide(@Param('id') id: string, @Body() body: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.status(200); return this.registrations.decide(await this.who(req), id, body, rid(res)); }
  @Post('identity-reviews/:id/decision')
  async decideReview(@Param('id') id: string, @Body() body: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.status(200); return this.registrations.decideReview(await this.who(req), id, body, rid(res)); }
}
