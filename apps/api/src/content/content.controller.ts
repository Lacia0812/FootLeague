import { Body, Controller, Delete, Get, Param, Patch, Post, Query, Req, Res } from '@nestjs/common';
import { ApiBearerAuth, ApiTags } from '@nestjs/swagger';
import type { Request, Response } from 'express';
import { Sessions } from '../auth/sessions';
import { ContentService } from './content.service';
import { VideosService } from './videos.service';

const rid = (res: Response) => String(res.getHeader('X-Request-Id'));
const PUBLIC_CACHE = 'public, max-age=15';

@ApiTags('Season content: news, charter, sponsors, prizes (organizer)') @ApiBearerAuth()
@Controller('seasons/:id/content')
export class ContentController {
  constructor(private readonly sessions: Sessions, private readonly content: ContentService) {}
  private who(req: Request) { return this.sessions.authenticate(req.header('authorization')); }
  @Get() async list(@Param('id') id: string, @Query() query: Record<string, unknown>, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    res.setHeader('Cache-Control', 'no-store'); return this.content.list(await this.who(req), id, query);
  }
  @Post() async create(@Param('id') id: string, @Body() body: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    res.status(201); return this.content.create(await this.who(req), id, body, rid(res));
  }
  @Patch(':itemId') async update(@Param('id') id: string, @Param('itemId') itemId: string, @Body() body: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    return this.content.update(await this.who(req), id, itemId, body, rid(res));
  }
  @Post(':itemId/transition') async transition(@Param('id') id: string, @Param('itemId') itemId: string, @Body() body: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    res.status(200); return this.content.transition(await this.who(req), id, itemId, body, rid(res));
  }
}

@ApiTags('Public season content (published only)')
@Controller('public/seasons/:slug')
export class PublicContentController {
  constructor(private readonly content: ContentService) {}
  @Get('content') async all(@Param('slug') slug: string, @Res({ passthrough: true }) res: Response) { res.setHeader('Cache-Control', PUBLIC_CACHE); return this.content.publicContent(slug); }
  @Get('news') async news(@Param('slug') slug: string, @Query() query: Record<string, unknown>, @Res({ passthrough: true }) res: Response) { res.setHeader('Cache-Control', PUBLIC_CACHE); return this.content.publicNews(slug, query); }
  @Get('content/:itemId') async item(@Param('slug') slug: string, @Param('itemId') itemId: string, @Res({ passthrough: true }) res: Response) { res.setHeader('Cache-Control', PUBLIC_CACHE); return this.content.publicItem(slug, itemId); }
}

@ApiTags('Match video links (organizer / match staff)') @ApiBearerAuth()
@Controller('matches/:matchId/videos')
export class VideosController {
  constructor(private readonly sessions: Sessions, private readonly videos: VideosService) {}
  private who(req: Request) { return this.sessions.authenticate(req.header('authorization')); }
  @Get() async list(@Param('matchId') m: string, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.setHeader('Cache-Control', 'no-store'); return this.videos.list(await this.who(req), m); }
  @Post() async add(@Param('matchId') m: string, @Body() body: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    const out = await this.videos.add(await this.who(req), m, body, rid(res)); res.status(out.created ? 201 : 200); return out;
  }
  @Delete(':videoId') async remove(@Param('matchId') m: string, @Param('videoId') v: string, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    res.status(200); return this.videos.remove(await this.who(req), m, v, rid(res));
  }
}

@ApiTags('Public match video links')
@Controller('public/matches/:matchId/videos')
export class PublicVideosController {
  constructor(private readonly videos: VideosService) {}
  @Get() async list(@Param('matchId') m: string, @Res({ passthrough: true }) res: Response) { res.setHeader('Cache-Control', PUBLIC_CACHE); return this.videos.publicList(m); }
}
