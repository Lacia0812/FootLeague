import { Body, Controller, Delete, Get, Param, Patch, Post, Put, Req, Res } from '@nestjs/common';
import { ApiBearerAuth, ApiTags } from '@nestjs/swagger';
import type { Request, Response } from 'express';
import { Sessions } from '../auth/sessions';
import { ResourcesService } from './resources.service';
import { SchedulesService } from './schedules.service';
import { OptimizationService } from './optimization.service';

const rid = (res: Response) => String(res.getHeader('X-Request-Id'));

@ApiTags('Scheduling resources (organizer)') @ApiBearerAuth()
@Controller('organizations/:orgId')
export class ResourcesController {
  constructor(private readonly sessions: Sessions, private readonly resources: ResourcesService) {}
  private who(req: Request) { return this.sessions.authenticate(req.header('authorization')); }

  @Post('venues') async createVenue(@Param('orgId') o: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.status(201); return this.resources.createVenue(await this.who(req), o, b ?? {}, rid(res)); }
  @Get('venues') async venues(@Param('orgId') o: string, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.setHeader('Cache-Control', 'no-store'); return this.resources.venues(await this.who(req), o); }
  @Patch('pitches/:pitchId') async pitch(@Param('orgId') o: string, @Param('pitchId') p: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { return this.resources.setPitchStatus(await this.who(req), o, p, b ?? {}, rid(res)); }
  @Patch('venues/:venueId') async updateVenue(@Param('orgId') o: string, @Param('venueId') v: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { return this.resources.updateVenue(await this.who(req), o, v, b ?? {}, rid(res)); }
  @Post('venues/:venueId/status') async venueStatus(@Param('orgId') o: string, @Param('venueId') v: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.status(200); return this.resources.setVenueStatus(await this.who(req), o, v, b ?? {}, rid(res)); }
  @Delete('venues/:venueId') async deleteVenue(@Param('orgId') o: string, @Param('venueId') v: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { return this.resources.deleteVenue(await this.who(req), o, v, b ?? {}, rid(res)); }
  @Post('venues/:venueId/pitches') async addPitch(@Param('orgId') o: string, @Param('venueId') v: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.status(201); return this.resources.addPitch(await this.who(req), o, v, b ?? {}, rid(res)); }
  @Delete('pitches/:pitchId') async deletePitch(@Param('orgId') o: string, @Param('pitchId') p: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { return this.resources.deletePitch(await this.who(req), o, p, b ?? {}, rid(res)); }
  @Post('blocks') async createBlock(@Param('orgId') o: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.status(201); return this.resources.createBlock(await this.who(req), o, b ?? {}, rid(res)); }
  @Get('blocks') async blocks(@Param('orgId') o: string, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.setHeader('Cache-Control', 'no-store'); return this.resources.blocks(await this.who(req), o); }
  @Post('blocks/:blockId/cancel') async cancelBlock(@Param('orgId') o: string, @Param('blockId') id: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.status(200); return this.resources.cancelBlock(await this.who(req), o, id, b ?? {}, rid(res)); }
  @Post('referee-teams') async createCrew(@Param('orgId') o: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.status(201); return this.resources.createRefereeTeam(await this.who(req), o, b ?? {}, rid(res)); }
  @Get('referee-teams') async crews(@Param('orgId') o: string, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.setHeader('Cache-Control', 'no-store'); return this.resources.refereeTeams(await this.who(req), o); }
}

@ApiTags('Schedules (organizer)') @ApiBearerAuth()
@Controller('seasons/:id')
export class SchedulesController {
  constructor(private readonly sessions: Sessions, private readonly schedules: SchedulesService) {}
  private who(req: Request) { return this.sessions.authenticate(req.header('authorization')); }

  @Get('schedule-config') async calendar(@Param('id') id: string, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.setHeader('Cache-Control', 'no-store'); return this.schedules.getCalendar(await this.who(req), id); }
  @Put('schedule-config') async setCalendar(@Param('id') id: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { return this.schedules.setCalendar(await this.who(req), id, b ?? {}, rid(res)); }
  @Post('schedules') async create(@Param('id') id: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.status(201); return this.schedules.create(await this.who(req), id, b ?? {}, rid(res)); }
  @Get('schedules') async list(@Param('id') id: string, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.setHeader('Cache-Control', 'no-store'); return this.schedules.list(await this.who(req), id); }
  @Get('schedules/:vid') async detail(@Param('id') id: string, @Param('vid') v: string, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.setHeader('Cache-Control', 'no-store'); return this.schedules.detail(await this.who(req), id, v); }
  @Put('schedules/:vid/assignments/:matchId') async assign(@Param('id') id: string, @Param('vid') v: string, @Param('matchId') m: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { return this.schedules.assign(await this.who(req), id, v, m, b ?? {}, rid(res)); }
  @Delete('schedules/:vid/assignments/:matchId') async unassign(@Param('id') id: string, @Param('vid') v: string, @Param('matchId') m: string, @Req() req: Request, @Res({ passthrough: true }) res: Response) { return this.schedules.unassign(await this.who(req), id, v, m, rid(res)); }
  @Post('schedules/:vid/auto') async auto(@Param('id') id: string, @Param('vid') v: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.status(200); return this.schedules.auto(await this.who(req), id, v, b ?? {}, rid(res)); }
  @Post('schedules/:vid/validate') async validate(@Param('id') id: string, @Param('vid') v: string, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.status(200); return this.schedules.validate(await this.who(req), id, v, rid(res)); }
  @Post('schedules/:vid/publish') async publish(@Param('id') id: string, @Param('vid') v: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.status(200); return this.schedules.publish(await this.who(req), id, v, b ?? {}, rid(res)); }
  @Delete('schedules/:vid') async discard(@Param('id') id: string, @Param('vid') v: string, @Req() req: Request, @Res({ passthrough: true }) res: Response) { return this.schedules.discard(await this.who(req), id, v, rid(res)); }
  @Post('matches/:matchId/reschedule') async reschedule(@Param('id') id: string, @Param('matchId') m: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.status(200); return this.schedules.reschedule(await this.who(req), id, m, b ?? {}, rid(res)); }
  @Post('matches/:matchId/postpone') async postpone(@Param('id') id: string, @Param('matchId') m: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.status(200); return this.schedules.postpone(await this.who(req), id, m, b ?? {}, rid(res)); }
}

@ApiTags('Public schedule')
@Controller('public/seasons/:slug/schedule')
export class PublicScheduleController {
  constructor(private readonly schedules: SchedulesService) {}
  @Get() async get(@Param('slug') slug: string, @Res({ passthrough: true }) res: Response) { res.setHeader('Cache-Control', 'public, max-age=30'); return this.schedules.publicSchedule(slug); }
}

@ApiTags('Schedule optimisation (CP-SAT)') @ApiBearerAuth()
@Controller('seasons/:id')
export class OptimizationController {
  constructor(private readonly sessions: Sessions, private readonly optimization: OptimizationService) {}
  private who(req: Request) { return this.sessions.authenticate(req.header('authorization')); }
  @Post('schedules/:vid/optimize') async start(@Param('id') id: string, @Param('vid') v: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.status(202); return this.optimization.start(await this.who(req), id, v, b, String(res.getHeader('X-Request-Id'))); }
  @Get('optimization/:jobId') async get(@Param('id') id: string, @Param('jobId') j: string, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.setHeader('Cache-Control', 'no-store'); return this.optimization.get(await this.who(req), id, j); }
  @Post('optimization/:jobId/accept') async accept(@Param('id') id: string, @Param('jobId') j: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.status(200); return this.optimization.accept(await this.who(req), id, j, b, String(res.getHeader('X-Request-Id'))); }
}
