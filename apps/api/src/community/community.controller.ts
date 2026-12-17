import { Body, Controller, Get, Param, Post, Query, Req, Res, UseGuards } from '@nestjs/common';
import { OptionalFeatureGuard } from '../optional-feature.guard';
import { ApiBearerAuth, ApiTags } from '@nestjs/swagger';
import type { Request, Response } from 'express';
import { Sessions } from '../auth/sessions';
import { FriendlyService } from './friendly.service';
import { PollsService } from './polls.service';

const rid = (res: Response) => String(res.getHeader('X-Request-Id'));
const fresh = (res: Response) => res.setHeader('Cache-Control', 'no-store');

@ApiTags('Friendly matchmaking (team managers, EX-06)') @ApiBearerAuth()
@Controller('friendly')
@UseGuards(new OptionalFeatureGuard('COMMUNITY_ENABLED'))
export class FriendlyController {
  constructor(private readonly sessions: Sessions, private readonly friendly: FriendlyService) {}
  private who(req: Request) { return this.sessions.authenticate(req.header('authorization')); }

  @Get('invitations') async browse(@Query() q: Record<string, unknown>, @Req() req: Request, @Res({ passthrough: true }) res: Response) { fresh(res); return this.friendly.browse(await this.who(req), q); }
  @Post('invitations') async create(@Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { const who = await this.who(req); res.status(201); fresh(res); return this.friendly.create(who, b ?? {}, rid(res)); }
  @Get('mine') async mine(@Req() req: Request, @Res({ passthrough: true }) res: Response) { fresh(res); return this.friendly.mine(await this.who(req)); }
  @Post('invitations/:id/cancel') async cancel(@Param('id') id: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { const who = await this.who(req); res.status(200); return this.friendly.cancel(who, id, b ?? {}, rid(res)); }
  @Post('invitations/:id/requests') async request(@Param('id') id: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { const who = await this.who(req); res.status(201); return this.friendly.request(who, id, b ?? {}, rid(res)); }
  @Post('invitations/:id/requests/:requestId/accept') async accept(@Param('id') id: string, @Param('requestId') r: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { const who = await this.who(req); res.status(200); return this.friendly.accept(who, id, r, b ?? {}, rid(res)); }
  @Post('invitations/:id/requests/:requestId/decline') async decline(@Param('id') id: string, @Param('requestId') r: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { const who = await this.who(req); res.status(200); return this.friendly.decline(who, id, r, b ?? {}, rid(res)); }
  @Post('requests/:requestId/withdraw') async withdraw(@Param('requestId') r: string, @Req() req: Request, @Res({ passthrough: true }) res: Response) { const who = await this.who(req); res.status(200); return this.friendly.withdraw(who, r, rid(res)); }
}

@ApiTags('Award polls (EX-07, advisory)') @ApiBearerAuth()
@Controller('award-polls')
@UseGuards(new OptionalFeatureGuard('COMMUNITY_ENABLED'))
export class PollsController {
  constructor(private readonly sessions: Sessions, private readonly polls: PollsService) {}
  private who(req: Request) { return this.sessions.authenticate(req.header('authorization')); }

  @Get() async list(@Query() q: Record<string, unknown>, @Req() req: Request, @Res({ passthrough: true }) res: Response) { fresh(res); return this.polls.list(await this.who(req), q); }
  @Post() async create(@Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { const who = await this.who(req); res.status(201); return this.polls.create(who, b ?? {}, rid(res)); }
  @Get('candidates') async candidates(@Query() q: Record<string, unknown>, @Req() req: Request, @Res({ passthrough: true }) res: Response) { fresh(res); return this.polls.candidates(await this.who(req), q); }
  @Get(':id') async detail(@Param('id') id: string, @Req() req: Request, @Res({ passthrough: true }) res: Response) { fresh(res); return this.polls.detail(await this.who(req), id); }
  @Post(':id/vote') async vote(@Param('id') id: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { const who = await this.who(req); fresh(res); const r = await this.polls.vote(who, id, b ?? {}); res.status(r.duplicate ? 200 : 201); return r; }
  @Post(':id/close') async close(@Param('id') id: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { const who = await this.who(req); res.status(200); return this.polls.close(who, id, b ?? {}, rid(res)); }
  @Post(':id/cancel') async cancel(@Param('id') id: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { const who = await this.who(req); res.status(200); return this.polls.cancel(who, id, b ?? {}, rid(res)); }
  @Get(':id/log') async log(@Param('id') id: string, @Req() req: Request, @Res({ passthrough: true }) res: Response) { fresh(res); return this.polls.log(await this.who(req), id); }
}
