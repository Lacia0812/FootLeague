import { Body, Controller, Get, Param, Post, Req, Res } from '@nestjs/common';
import { ApiBearerAuth, ApiTags } from '@nestjs/swagger';
import type { Request, Response } from 'express';
import { Sessions } from '../auth/sessions';
import { CompetitionService } from './competition.service';

@ApiTags('Competition draws (organizer)') @ApiBearerAuth()
@Controller('seasons/:id/draws')
export class CompetitionController {
  constructor(private readonly sessions: Sessions, private readonly competition: CompetitionService) {}
  private who(req: Request) { return this.sessions.authenticate(req.header('authorization')); }

  @Post('preview')
  async preview(@Param('id') id: string, @Body() body: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    res.status(200); res.setHeader('Cache-Control', 'no-store'); return this.competition.preview(await this.who(req), id, body ?? {});
  }
  @Post()
  async generate(@Param('id') id: string, @Body() body: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    const result = await this.competition.generate(await this.who(req), id, body ?? {}, String(res.getHeader('X-Request-Id')));
    res.status(result.unchanged ? 200 : 201); return result;
  }
  @Get('options')
  async options(@Param('id') id: string, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    res.setHeader('Cache-Control', 'no-store'); return this.competition.options(await this.who(req), id);
  }
  @Get('active')
  async active(@Param('id') id: string, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    res.setHeader('Cache-Control', 'no-store'); return this.competition.active(await this.who(req), id);
  }
}
