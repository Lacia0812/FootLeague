import { Body, Controller, Delete, Get, Param, Patch, Post, Put, Query, Req, Res } from '@nestjs/common';
import { ApiBearerAuth, ApiTags } from '@nestjs/swagger';
import type { Request, Response } from 'express';
import { Sessions } from '../auth/sessions';
import { SeasonsService } from './seasons.service';

const rid = (res: Response) => String(res.getHeader('X-Request-Id'));

@ApiTags('Competitions and seasons (organizer)') @ApiBearerAuth()
@Controller()
export class SeasonsController {
  constructor(private readonly sessions: Sessions, private readonly seasons: SeasonsService) {}
  private who(req: Request) { return this.sessions.authenticate(req.header('authorization')); }

  @Post('competitions')
  async createCompetition(@Body() body: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    res.status(201); return this.seasons.createCompetition(await this.who(req), body, rid(res));
  }
  @Patch('competitions/:id')
  async updateCompetition(@Param('id') id: string, @Body() body: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    return this.seasons.updateCompetition(await this.who(req), id, body, rid(res));
  }
  /** P22.35: logo shown on every page of the competition. Changing it needs the organizer role of the whole organization, not of one season. */
  @Put('competitions/:id/logo')
  async setLogo(@Param('id') id: string, @Body() body: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    return this.seasons.setLogo(await this.who(req), id, body, rid(res));
  }
  @Delete('competitions/:id/logo')
  async removeLogo(@Param('id') id: string, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    return this.seasons.setLogo(await this.who(req), id, null, rid(res));
  }
  @Get('seasons/:id/logo')
  async logo(@Param('id') id: string, @Req() req: Request, @Res() res: Response) {
    const png = await this.seasons.managedLogo(await this.who(req), id);
    res.setHeader('Content-Type', 'image/png'); res.setHeader('Cache-Control', 'private, no-store'); res.end(png);
  }
  @Get('me/seasons')
  async managed(@Req() req: Request, @Res({ passthrough: true }) res: Response) {
    res.setHeader('Cache-Control', 'no-store'); return this.seasons.managed(await this.who(req));
  }
  @Get('me/competitions')
  async competitions(@Req() req: Request, @Res({ passthrough: true }) res: Response) {
    res.setHeader('Cache-Control', 'no-store'); const who = await this.who(req);
    return { organizations: await this.seasons.organizations(who), competitions: await this.seasons.competitions(who) };
  }
  @Post('seasons')
  async create(@Body() body: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    res.status(201); return this.seasons.createSeason(await this.who(req), body, rid(res));
  }
  @Get('seasons/:id')
  async detail(@Param('id') id: string, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    res.setHeader('Cache-Control', 'no-store'); return this.seasons.detail(await this.who(req), id);
  }
  @Patch('seasons/:id')
  async update(@Param('id') id: string, @Body() body: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    return this.seasons.update(await this.who(req), id, body, rid(res));
  }
  @Get('seasons/:id/preview')
  async preview(@Param('id') id: string, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    res.setHeader('Cache-Control', 'no-store'); return this.seasons.preview(await this.who(req), id);
  }
  @Put('seasons/:id/rules')
  async rules(@Param('id') id: string, @Body() body: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    return this.seasons.saveRules(await this.who(req), id, body, rid(res));
  }
  @Post('seasons/:id/rules/lock')
  async lock(@Param('id') id: string, @Body() body: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    res.status(200); return this.seasons.lockRules(await this.who(req), id, body, rid(res));
  }
  @Post('seasons/:id/transitions')
  async transition(@Param('id') id: string, @Body() body: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    res.status(200); return this.seasons.transition(await this.who(req), id, body, rid(res));
  }
  @Post('seasons/:id/publication')
  async publication(@Param('id') id: string, @Body() body: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    res.status(200); return this.seasons.publication(await this.who(req), id, body, rid(res));
  }
}

@ApiTags('Public seasons')
@Controller('public/competitions')
export class PublicCompetitionsController {
  constructor(private readonly seasons: SeasonsService) {}
  @Get(':slug/logo')
  async logo(@Param('slug') slug: string, @Query('v') v: unknown, @Res() res: Response) {
    const { png, version } = await this.seasons.publicLogo(slug);
    // The client asks with the version it was told, so a changed logo has a new address.
    res.setHeader('Cache-Control', v === version ? 'public, max-age=604800' : 'public, max-age=60');
    res.setHeader('Content-Type', 'image/png'); res.end(png);
  }
}

@ApiTags('Public seasons')
@Controller('public/seasons')
export class PublicSeasonsController {
  constructor(private readonly seasons: SeasonsService) {}
  @Get()
  async list(@Query() query: Record<string, unknown>, @Res({ passthrough: true }) res: Response) {
    res.setHeader('Cache-Control', 'public, max-age=30'); return this.seasons.publicList(query);
  }
  @Get(':slug')
  async detail(@Param('slug') slug: string, @Res({ passthrough: true }) res: Response) {
    res.setHeader('Cache-Control', 'public, max-age=30'); return this.seasons.publicDetail(slug);
  }
  @Get(':slug/search')
  async search(@Param('slug') slug: string, @Query() query: Record<string, unknown>, @Res({ passthrough: true }) res: Response) {
    res.setHeader('Cache-Control', 'public, max-age=30'); return this.seasons.publicSearch(slug, query);
  }
}
