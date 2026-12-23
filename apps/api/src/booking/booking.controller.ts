import { Body, Controller, Delete, Get, Param, Post, Put, Query, Req, Res, UseGuards } from '@nestjs/common';
import { OptionalFeatureGuard } from '../optional-feature.guard';
import { ApiBearerAuth, ApiTags } from '@nestjs/swagger';
import type { Request, Response } from 'express';
import { Sessions } from '../auth/sessions';
import { BookingService } from './booking.service';
import { VenueOpsService } from './venue-ops.service';

const rid = (res: Response) => String(res.getHeader('X-Request-Id'));
const live = (res: Response) => res.setHeader('Cache-Control', 'no-store'); // EX-01: availability is never served from a cache

@ApiTags('Venue booking (public)')
@Controller('public/venues')
@UseGuards(new OptionalFeatureGuard('BOOKING_ENABLED'))
export class PublicVenuesController {
  constructor(private readonly booking: BookingService) {}
  @Get() async search(@Query() q: Record<string, unknown>, @Res({ passthrough: true }) res: Response) { live(res); return this.booking.search(q); }
  @Get(':venueId') async detail(@Param('venueId') id: string, @Res({ passthrough: true }) res: Response) { live(res); return this.booking.venueDetail(id); }
  @Get(':venueId/slots') async slots(@Param('venueId') id: string, @Query() q: Record<string, unknown>, @Res({ passthrough: true }) res: Response) { live(res); return this.booking.slots(id, q); }
}

@ApiTags('Venue booking (customer and venue)') @ApiBearerAuth()
@Controller('bookings')
@UseGuards(new OptionalFeatureGuard('BOOKING_ENABLED'))
export class BookingsController {
  constructor(private readonly sessions: Sessions, private readonly booking: BookingService) {}
  private who(req: Request) { return this.sessions.authenticate(req.header('authorization')); }

  @Post() async hold(@Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { const who = await this.who(req); res.status(201); live(res); return this.booking.createHold(who, b ?? {}, req.header('idempotency-key'), rid(res)); }
  @Get('mine') async mine(@Query() q: Record<string, unknown>, @Req() req: Request, @Res({ passthrough: true }) res: Response) { live(res); return this.booking.mine(await this.who(req), q); }
  @Post('series') async createSeries(@Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { const who = await this.who(req); res.status(201); live(res); return this.booking.createSeries(who, b ?? {}, req.header('idempotency-key'), rid(res)); }
  @Get('series/:id') async series(@Param('id') id: string, @Req() req: Request, @Res({ passthrough: true }) res: Response) { live(res); return this.booking.series(await this.who(req), id); }
  @Post('series/:id/confirm') async confirmSeries(@Param('id') id: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.status(200); live(res); return this.booking.seriesAction(await this.who(req), id, 'confirm', b ?? {}, rid(res)); }
  @Post('series/:id/cancel') async cancelSeries(@Param('id') id: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.status(200); live(res); return this.booking.seriesAction(await this.who(req), id, 'cancel', b ?? {}, rid(res)); }
  @Get(':id') async get(@Param('id') id: string, @Req() req: Request, @Res({ passthrough: true }) res: Response) { live(res); return this.booking.get(await this.who(req), id); }
  @Post(':id/submit') async submit(@Param('id') id: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.status(200); live(res); return this.booking.submit(await this.who(req), id, b ?? {}, rid(res)); }
  @Post(':id/confirm') async confirm(@Param('id') id: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.status(200); live(res); return this.booking.confirm(await this.who(req), id, b ?? {}, rid(res)); }
  @Post(':id/reject') async reject(@Param('id') id: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.status(200); live(res); return this.booking.reject(await this.who(req), id, b ?? {}, rid(res)); }
  @Post(':id/cancel') async cancel(@Param('id') id: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.status(200); live(res); return this.booking.cancel(await this.who(req), id, b ?? {}, rid(res)); }
  @Post(':id/reschedule') async reschedule(@Param('id') id: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.status(200); live(res); return this.booking.reschedule(await this.who(req), id, b ?? {}, rid(res)); }
  @Post(':id/complete') async complete(@Param('id') id: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.status(200); live(res); return this.booking.complete(await this.who(req), id, b ?? {}, rid(res)); }
  @Post(':id/no-show') async noShow(@Param('id') id: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.status(200); live(res); return this.booking.noShow(await this.who(req), id, b ?? {}, rid(res)); }
  @Post(':id/payments') async pay(@Param('id') id: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.status(201); live(res); return this.booking.recordPayment(await this.who(req), id, b ?? {}, req.header('idempotency-key'), rid(res)); }
  @Post(':id/transfer-report') async reportTransfer(@Param('id') id: string, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.status(200); live(res); return this.booking.reportTransfer(await this.who(req), id, rid(res)); }
  @Post(':id/transfer-report/decline') async declineTransfer(@Param('id') id: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.status(200); live(res); return this.booking.declineTransfer(await this.who(req), id, b ?? {}, rid(res)); }
}

@ApiTags('Venue operations (owner/staff)') @ApiBearerAuth()
@Controller('venue-ops')
@UseGuards(new OptionalFeatureGuard('BOOKING_ENABLED'))
export class VenueOpsController {
  constructor(private readonly sessions: Sessions, private readonly ops: VenueOpsService) {}
  private who(req: Request) { return this.sessions.authenticate(req.header('authorization')); }

  @Get('venues') async venues(@Req() req: Request, @Res({ passthrough: true }) res: Response) { live(res); return this.ops.venues(await this.who(req)); }
  @Get('requests') async requests(@Req() req: Request, @Res({ passthrough: true }) res: Response) { live(res); return this.ops.requests(await this.who(req)); }
  @Get('venues/:venueId/quote') async quote(@Param('venueId') v: string, @Query() q: Record<string, unknown>, @Req() req: Request, @Res({ passthrough: true }) res: Response) { live(res); return this.ops.quote(await this.who(req), v, q); }
  @Get('report') async report(@Query() q: Record<string, unknown>, @Req() req: Request, @Res({ passthrough: true }) res: Response) { live(res); return this.ops.report(await this.who(req), q); }
  @Put('venues/:venueId/settings') async settings(@Param('venueId') v: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { live(res); return this.ops.updateSettings(await this.who(req), v, b ?? {}, rid(res)); }
  @Get('venues/:venueId/price-rules') async rules(@Param('venueId') v: string, @Req() req: Request, @Res({ passthrough: true }) res: Response) { live(res); return this.ops.priceRules(await this.who(req), v); }
  @Post('venues/:venueId/price-rules') async createRule(@Param('venueId') v: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.status(201); return this.ops.createPriceRule(await this.who(req), v, b ?? {}, rid(res)); }
  @Delete('venues/:venueId/price-rules/:ruleId') async deactivateRule(@Param('venueId') v: string, @Param('ruleId') r: string, @Req() req: Request, @Res({ passthrough: true }) res: Response) { return this.ops.deactivatePriceRule(await this.who(req), v, r, rid(res)); }
  @Get('venues/:venueId/staff') async staff(@Param('venueId') v: string, @Req() req: Request, @Res({ passthrough: true }) res: Response) { live(res); return this.ops.staff(await this.who(req), v); }
  @Post('venues/:venueId/staff') async addStaff(@Param('venueId') v: string, @Body() b: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.status(201); return this.ops.addStaff(await this.who(req), v, b ?? {}, rid(res)); }
  @Delete('venues/:venueId/staff/:bindingId') async removeStaff(@Param('venueId') v: string, @Param('bindingId') r: string, @Req() req: Request, @Res({ passthrough: true }) res: Response) { return this.ops.removeStaff(await this.who(req), v, r, rid(res)); }
  @Get('venues/:venueId/calendar') async calendar(@Param('venueId') v: string, @Query() q: Record<string, unknown>, @Req() req: Request, @Res({ passthrough: true }) res: Response) { live(res); return this.ops.calendar(await this.who(req), v, q); }
}
