import { Body, Controller, Get, Param, Post, Req, Res } from '@nestjs/common';
import { ApiBearerAuth, ApiTags } from '@nestjs/swagger';
import type { Request, Response } from 'express';
import { Sessions } from '../auth/sessions';
import { DisciplineService } from './discipline.service';
import { ProfilesService } from './profiles.service';
import { ResultsService } from './results.service';

const rid = (res: Response) => String(res.getHeader('X-Request-Id'));

@ApiTags('Results (referee report, organizer confirmation)') @ApiBearerAuth()
@Controller()
export class ResultsController {
  constructor(private readonly sessions: Sessions, private readonly results: ResultsService, private readonly discipline: DisciplineService) {}
  private who(req: Request) { return this.sessions.authenticate(req.header('authorization')); }

  @Get('matches/:id/report-context')
  async reportContext(@Param('id') id: string, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    res.setHeader('Cache-Control', 'no-store');
    return this.results.reportContext(await this.who(req), id);
  }

  @Post('matches/:id/report') async report(@Param('id') id: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.status(201); return this.results.submitReport(await this.who(req), id, b ?? {}, rid(res)); }
  @Post('matches/:id/report/return') async ret(@Param('id') id: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.status(200); return this.results.returnReport(await this.who(req), id, b ?? {}, rid(res)); }
  @Post('matches/:id/confirm') async confirm(@Param('id') id: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.status(200); return this.results.confirm(await this.who(req), id, b ?? {}, rid(res)); }
  @Post('matches/:id/administrative') async admin(@Param('id') id: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.status(201); return this.results.administrative(await this.who(req), id, b ?? {}, rid(res)); }
  @Post('matches/:id/reopen') async reopen(@Param('id') id: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.status(200); return this.results.reopen(await this.who(req), id, b ?? {}, rid(res)); }
  @Get('seasons/:id/results') async pending(@Param('id') id: string, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.setHeader('Cache-Control', 'no-store'); return this.results.pending(await this.who(req), id); }

  @Get('seasons/:id/discipline') async decisions(@Param('id') id: string, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.setHeader('Cache-Control', 'no-store'); return this.discipline.list(await this.who(req), id); }
  @Get('seasons/:id/audit') async audit(@Param('id') id: string, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.setHeader('Cache-Control', 'no-store'); return this.results.audit(await this.who(req), id); }
  @Post('seasons/:id/discipline/:decisionId/decide') async decide(@Param('id') id: string, @Param('decisionId') d: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.status(200); return this.discipline.decide(await this.who(req), id, d, b ?? {}, rid(res)); }
  @Post('seasons/:id/appeals') async appeal(@Param('id') id: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.status(201); return this.discipline.appeal(await this.who(req), id, b ?? {}, rid(res)); }
  @Post('seasons/:id/appeals/:appealId/decide') async decideAppeal(@Param('id') id: string, @Param('appealId') a: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.status(200); return this.discipline.decideAppeal(await this.who(req), id, a, b ?? {}, rid(res)); }
}

@ApiTags('Official standings and statistics (public)')
@Controller('public/seasons/:slug')
export class PublicResultsController {
  constructor(private readonly results: ResultsService) {}
  @Get('standings') async standings(@Param('slug') s: string, @Res({ passthrough: true }) res: Response) { res.setHeader('Cache-Control', 'public, max-age=30'); return this.results.publicStandings(s); }
  @Get('matches') async fixtures(@Param('slug') s: string, @Res({ passthrough: true }) res: Response) { res.setHeader('Cache-Control', 'public, max-age=15'); return this.results.publicFixtures(s); }
  @Get('stats') async stats(@Param('slug') s: string, @Res({ passthrough: true }) res: Response) { res.setHeader('Cache-Control', 'public, max-age=30'); return this.results.publicStats(s); }
}

@ApiTags('Public team and player pages (official data only)')
@Controller('public')
export class PublicProfilesController {
  constructor(private readonly profiles: ProfilesService) {}
  @Get('teams/:teamId') async team(@Param('teamId') t: string, @Res({ passthrough: true }) res: Response) { res.setHeader('Cache-Control', 'public, max-age=30'); return this.profiles.team(t); }
  @Get('players/:seasonPlayerId') async player(@Param('seasonPlayerId') p: string, @Res({ passthrough: true }) res: Response) { res.setHeader('Cache-Control', 'public, max-age=30'); return this.profiles.player(p); }
}
