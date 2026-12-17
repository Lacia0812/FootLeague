import { Body, Controller, Get, Param, Post, Put, Req, Res } from '@nestjs/common';
import { ApiBearerAuth, ApiTags } from '@nestjs/swagger';
import type { Request, Response } from 'express';
import { Sessions } from '../auth/sessions';
import { LineupsService } from './lineups.service';

@ApiTags('Lineups') @ApiBearerAuth()
@Controller('matches/:matchId/lineups')
export class LineupsController {
  constructor(private readonly sessions: Sessions, private readonly lineups: LineupsService) {}
  private who(req: Request) { return this.sessions.authenticate(req.header('authorization')); }

  @Post('lock') async lock(@Param('matchId') m: string, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.status(200); return this.lineups.lock(await this.who(req), m, String(res.getHeader('X-Request-Id'))); }
  @Get(':seasonTeamId') async get(@Param('matchId') m: string, @Param('seasonTeamId') t: string, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.setHeader('Cache-Control', 'no-store'); return this.lineups.get(await this.who(req), m, t); }
  @Put(':seasonTeamId') async save(@Param('matchId') m: string, @Param('seasonTeamId') t: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.status(200); return this.lineups.save(await this.who(req), m, t, b ?? {}, String(res.getHeader('X-Request-Id'))); }
  @Put(':seasonTeamId/availability') async availability(@Param('matchId') m: string, @Param('seasonTeamId') t: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.status(200); return this.lineups.setAvailability(await this.who(req), m, t, b ?? {}, String(res.getHeader('X-Request-Id'))); }
  @Post(':seasonTeamId/recheck') async recheck(@Param('matchId') m: string, @Param('seasonTeamId') t: string, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.status(200); res.setHeader('Cache-Control', 'no-store'); return this.lineups.recheck(await this.who(req), m, t); }
}
