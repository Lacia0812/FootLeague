import { Body, Controller, Get, Param, Post, Query, Req, Res } from '@nestjs/common';
import { ApiBearerAuth, ApiTags } from '@nestjs/swagger';
import type { Request, Response } from 'express';
import { Sessions } from './sessions';
import { OrganizerRequests } from './organizer-requests';

/** P21.U10: "Muốn tổ chức giải?" — requests from users, decisions by a system admin. */
@ApiTags('Organizer requests') @ApiBearerAuth()
@Controller()
export class OrganizerRequestsController {
  constructor(private readonly sessions: Sessions, private readonly requests: OrganizerRequests) {}
  private rid(res: Response) { return String(res.getHeader('X-Request-Id')); }
  @Post('me/organizer-requests')
  async create(@Body() input: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    return this.requests.create(await this.sessions.authenticate(req.header('authorization')), input, this.rid(res));
  }
  @Get('me/organizer-requests')
  async mine(@Req() req: Request, @Res({ passthrough: true }) res: Response) {
    res.setHeader('Cache-Control', 'no-store'); return this.requests.mine(await this.sessions.authenticate(req.header('authorization')));
  }
  @Post('me/organizer-requests/:id/cancel')
  async cancel(@Param('id') id: string, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    res.status(200); return this.requests.cancel(await this.sessions.authenticate(req.header('authorization')), id, this.rid(res));
  }
  @Get('admin/organizer-requests')
  async list(@Query('status') status: string | undefined, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    res.setHeader('Cache-Control', 'no-store'); return this.requests.list(await this.sessions.authenticate(req.header('authorization')), status);
  }
  @Post('admin/organizer-requests/:id/approve')
  async approve(@Param('id') id: string, @Body() input: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    res.status(200); return this.requests.decide(await this.sessions.authenticate(req.header('authorization')), id, true, input, this.rid(res));
  }
  @Post('admin/organizer-requests/:id/reject')
  async reject(@Param('id') id: string, @Body() input: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    res.status(200); return this.requests.decide(await this.sessions.authenticate(req.header('authorization')), id, false, input, this.rid(res));
  }
}
