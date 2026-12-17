import { Body, Controller, Get, Param, Patch, Post, Req, Res } from '@nestjs/common';
import { ApiBearerAuth, ApiTags } from '@nestjs/swagger';
import type { Request, Response } from 'express';
import { Sessions } from '../auth/sessions';
import { MatchesService } from './matches.service';

const rid = (res: Response) => String(res.getHeader('X-Request-Id'));

@ApiTags('Match centre (referee/organizer)') @ApiBearerAuth()
@Controller('matches/:matchId')
export class MatchesController {
  constructor(private readonly sessions: Sessions, private readonly matches: MatchesService) {}
  private who(req: Request) { return this.sessions.authenticate(req.header('authorization')); }

  @Get('live') async live(@Param('matchId') m: string, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.setHeader('Cache-Control', 'no-store'); return this.matches.live(await this.who(req), m); }
  @Post('commands') async command(@Param('matchId') m: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.status(200); return this.matches.command(await this.who(req), m, b ?? {}, rid(res)); }
  @Post('events') async event(@Param('matchId') m: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    const r = await this.matches.recordEvent(await this.who(req), m, b ?? {}, rid(res)); res.status(r.duplicate ? 200 : 201); return r;
  }
  @Patch('events/:eventId') async correct(@Param('matchId') m: string, @Param('eventId') e: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { return this.matches.correctEvent(await this.who(req), m, e, b ?? {}, rid(res)); }
  @Post('shootout') async kick(@Param('matchId') m: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    const r = await this.matches.kick(await this.who(req), m, b ?? {}, rid(res)); res.status(r.duplicate ? 200 : 201); return r;
  }
}

@ApiTags('Public live score (provisional)')
@Controller('public/matches/:matchId/live')
export class PublicLiveController {
  constructor(private readonly matches: MatchesService) {}
  @Get() async get(@Param('matchId') m: string, @Res({ passthrough: true }) res: Response) { res.setHeader('Cache-Control', 'no-cache'); return this.matches.publicLive(m); }
}

@ApiTags('My match work list') @ApiBearerAuth()
@Controller('me/matches')
export class MyMatchesController {
  constructor(private readonly sessions: Sessions, private readonly matches: MatchesService) {}
  @Get() async list(@Req() req: Request, @Res({ passthrough: true }) res: Response) { res.setHeader('Cache-Control', 'no-store'); return this.matches.myMatches(await this.sessions.authenticate(req.header('authorization'))); }
  @Post(':matchId/referee-response') async respond(@Param('matchId') m: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.status(200); return this.matches.respond(await this.sessions.authenticate(req.header('authorization')), m, b ?? {}, rid(res)); }
}
