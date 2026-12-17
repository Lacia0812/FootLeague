import { Controller, Get, Param, Query, Req, Res, StreamableFile } from '@nestjs/common';
import { ApiBearerAuth, ApiProduces, ApiTags } from '@nestjs/swagger';
import type { Request, Response } from 'express';
import { Sessions } from '../auth/sessions';
import { ExportFile, ExportsService } from './exports.service';

const rid = (res: Response) => String(res.getHeader('X-Request-Id'));
const fmt = (v: unknown) => ExportsService.format(v);
function send(res: Response, file: ExportFile): StreamableFile {
  res.setHeader('Content-Type', file.contentType);
  res.setHeader('Content-Disposition', `attachment; filename="${file.filename}"`);
  res.setHeader('Cache-Control', file.scope === 'PUBLIC' ? 'public, max-age=30' : 'no-store');
  res.setHeader('Content-Length', String(file.body.length));
  return new StreamableFile(file.body);
}

@ApiTags('Exports CSV/PDF (organizer, private data)') @ApiBearerAuth() @ApiProduces('text/csv', 'application/pdf')
@Controller('seasons/:id/export')
export class ExportsController {
  constructor(private readonly sessions: Sessions, private readonly exports: ExportsService) {}
  private who(req: Request) { return this.sessions.authenticate(req.header('authorization')); }

  @Get('schedule') async schedule(@Param('id') id: string, @Query('format') format: string | undefined, @Query('versionId') versionId: string | undefined, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    return send(res, await this.exports.privateSchedule(await this.who(req), id, fmt(format), versionId, rid(res)));
  }
  @Get('standings') async standings(@Param('id') id: string, @Query('format') format: string | undefined, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    return send(res, await this.exports.privateStandings(await this.who(req), id, fmt(format), rid(res)));
  }
  @Get('teams') async teams(@Param('id') id: string, @Query('format') format: string | undefined, @Query('detail') detail: string | undefined, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    return send(res, await this.exports.privateTeams(await this.who(req), id, fmt(format), detail, rid(res)));
  }
  @Get('matches/:matchId/report') async report(@Param('id') id: string, @Param('matchId') matchId: string, @Query('format') format: string | undefined, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    return send(res, await this.exports.privateReport(await this.who(req), id, matchId, fmt(format), rid(res)));
  }
}

@ApiTags('Exports CSV/PDF (public, official data only)') @ApiProduces('text/csv', 'application/pdf')
@Controller('public/seasons/:slug/export')
export class PublicExportsController {
  constructor(private readonly exports: ExportsService) {}
  @Get('schedule') async schedule(@Param('slug') slug: string, @Query('format') format: string | undefined, @Res({ passthrough: true }) res: Response) { return send(res, await this.exports.publicSchedule(slug, fmt(format))); }
  @Get('standings') async standings(@Param('slug') slug: string, @Query('format') format: string | undefined, @Res({ passthrough: true }) res: Response) { return send(res, await this.exports.publicStandings(slug, fmt(format))); }
  @Get('teams') async teams(@Param('slug') slug: string, @Query('format') format: string | undefined, @Res({ passthrough: true }) res: Response) { return send(res, await this.exports.publicTeams(slug, fmt(format))); }
  @Get('matches/:matchId/report') async report(@Param('slug') slug: string, @Param('matchId') matchId: string, @Query('format') format: string | undefined, @Res({ passthrough: true }) res: Response) { return send(res, await this.exports.publicReport(slug, matchId, fmt(format))); }
}
