import { Body, Controller, Get, Param, Post, Req, Res } from '@nestjs/common';
import { ApiBearerAuth, ApiTags } from '@nestjs/swagger';
import type { Request, Response } from 'express';
import { Sessions } from '../auth/sessions';
import { PredictionService } from './prediction.service';

const rid = (res: Response) => String(res.getHeader('X-Request-Id'));

@ApiTags('Public match prediction (EX-08, advisory, read-only)')
@Controller('public/matches/:matchId/prediction')
export class PublicPredictionController {
  constructor(private readonly prediction: PredictionService) {}
  @Get() async get(@Param('matchId') matchId: string, @Res({ passthrough: true }) res: Response) { res.setHeader('Cache-Control', 'no-cache'); return this.prediction.forMatch(matchId); }
}

@ApiTags('Prediction model registry (system admin, EX-08)') @ApiBearerAuth()
@Controller('prediction/models')
export class PredictionModelsController {
  constructor(private readonly sessions: Sessions, private readonly prediction: PredictionService) {}
  private who(req: Request) { return this.sessions.authenticate(req.header('authorization')); }
  @Get() async list(@Req() req: Request, @Res({ passthrough: true }) res: Response) { const who = await this.who(req); res.setHeader('Cache-Control', 'no-store'); return this.prediction.list(who); }
  @Post() async register(@Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { const who = await this.who(req); res.status(201); return this.prediction.register(who, b ?? {}, rid(res)); }
  @Post(':id/activate') async activate(@Param('id') id: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { const who = await this.who(req); res.status(200); return this.prediction.setActive(who, id, true, b ?? {}, rid(res)); }
  @Post(':id/deactivate') async deactivate(@Param('id') id: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { const who = await this.who(req); res.status(200); return this.prediction.setActive(who, id, false, b ?? {}, rid(res)); }
}
