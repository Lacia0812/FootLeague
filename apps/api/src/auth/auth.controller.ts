import { Body, Controller, Get, HttpCode, Inject, Post, Req, Res } from '@nestjs/common';
import { ApiBody, ApiResponse, ApiTags } from '@nestjs/swagger';
import type { Request, Response } from 'express';
import { AppConfig } from '../config';
import { Accounts } from './accounts';
import { Sessions } from './sessions';
import { GoogleSignIn } from './google';
import { AuthStore } from './store';
import { AuthError, object, string } from './input';
import { AssistantMemory } from '../assistant/memory';
import { RealtimeService } from '../realtime/realtime.service';

const accepted = { message: 'If eligible, an email will arrive shortly. Check your inbox or request a new link.' };
@ApiTags('Authentication')
@ApiResponse({ status: 'default', description: 'Safe error', schema: { $ref: '#/components/schemas/ApiErrorDto' } })
@Controller('auth')
export class AuthController {
  constructor(private readonly accounts: Accounts, private readonly sessions: Sessions, private readonly store: AuthStore, @Inject('CONFIG') private readonly config: AppConfig, private readonly assistantMemory: AssistantMemory, private readonly realtime: RealtimeService, private readonly google: GoogleSignIn) {}
  /**
   * Two buckets per client address. Endpoints that take a password, an email or a mailed token stay at 60 a minute. Keeping an existing
   * session alive (csrf/refresh/logout, twice per page load) needs a 256-bit secret, so guessing is hopeless: it gets a wider bucket, or a
   * classroom behind one address would lock itself out (P23.11).
   */
  private async check(req: Request, session = false): Promise<boolean> {
    const origin = req.header('origin');
    if (origin && !this.config.origins.includes(origin)) throw new AuthError('CSRF_REJECTED', 'Origin not allowed', 403);
    if (!origin && (req.header('sec-fetch-site') || req.header('cookie'))) throw new AuthError('CSRF_REJECTED', 'Browser origin required', 403);
    const ip = req.ip ?? req.socket.remoteAddress;
    if (session) await this.store.limit(`session-ip:${ip}`, 1200, 60); else await this.store.limit(`ip:${ip}`, 60, 60);
    return !!origin;
  }
  private cookie(req: Request): string {
    return (req.headers.cookie ?? '').split(';').map(v => v.trim()).find(v => v.startsWith('fl_refresh='))?.slice(11) ?? '';
  }
  private setCookie(res: Response, value: string): void {
    res.cookie('fl_refresh', value, { httpOnly: true, secure: this.config.production, sameSite: 'strict', path: '/api/v1/auth', maxAge: value ? 7 * 86400000 : 0 });
  }
  @Post('register') @HttpCode(202)
  @ApiBody({ schema: { type: 'object', required: ['email','password','displayName'], additionalProperties: false, properties: { email: { type: 'string', format: 'email' }, password: { type: 'string', minLength: 12, maxLength: 128, writeOnly: true }, displayName: { type: 'string', minLength: 2, maxLength: 100 } } } })
  async register(@Body() body: unknown, @Req() req: Request) { await this.check(req); await this.accounts.register(body); return accepted; }
  @Post('forgot-password') @HttpCode(202)
  async forgot(@Body() body: unknown, @Req() req: Request) { await this.check(req); await this.accounts.requestToken(body, 'RESET'); return accepted; }
  @Post('resend-verification') @HttpCode(202)
  async resend(@Body() body: unknown, @Req() req: Request) { await this.check(req); await this.accounts.requestToken(body, 'VERIFY'); return accepted; }
  @Post('verify-email') @HttpCode(200)
  async verify(@Body() body: unknown, @Req() req: Request) { await this.check(req); await this.accounts.consume(body, 'VERIFY'); return { message: 'Email verified; sign in' }; }
  @Post('reset-password') @HttpCode(200)
  async reset(@Body() body: unknown, @Req() req: Request) { await this.check(req); await this.accounts.consume(body, 'RESET'); return { message: 'Password changed; sign in again' }; }
  @Post('login') @HttpCode(200)
  async login(@Body() body: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    const web = await this.check(req); return this.signedIn(res, web, await this.sessions.login(body, web));
  }
  /** Which extra sign-in buttons to show. The Google client id is public by design; there is no client secret in this flow. */
  @Get('providers')
  providers(@Res({ passthrough: true }) res: Response) { res.setHeader('Cache-Control', 'no-store'); return { google: this.config.googleClientId ?? null }; }
  @Post('google') @HttpCode(200)
  @ApiBody({ schema: { type: 'object', required: ['credential'], additionalProperties: false, properties: { credential: { type: 'string', description: 'Google ID token', maxLength: 4096, writeOnly: true }, deviceLabel: { type: 'string', maxLength: 100 } } } })
  async googleLogin(@Body() body: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    const web = await this.check(req); return this.signedIn(res, web, await this.google.login(body, web));
  }
  private signedIn(res: Response, web: boolean, result: Awaited<ReturnType<Sessions['login']>>) {
    res.setHeader('Cache-Control', 'no-store');
    if (web) { this.setCookie(res, result.refreshToken); return { accessToken: result.accessToken, csrfToken: result.csrfToken, expiresIn: result.expiresIn }; }
    return { accessToken: result.accessToken, refreshToken: result.refreshToken, expiresIn: result.expiresIn };
  }
  @Post('refresh') @HttpCode(200)
  async refresh(@Body() body: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    const web = await this.check(req, true); const input = object(body, web ? [] : ['refreshToken']);
    const result = await this.sessions.refresh(web ? this.cookie(req) : string(input.refreshToken, 'refreshToken', 43, 43), web, req.header('x-csrf-token'));
    res.setHeader('Cache-Control', 'no-store');
    if (web) { this.setCookie(res, result.refreshToken); return { accessToken: result.accessToken, expiresIn: result.expiresIn }; }
    return result;
  }
  @Post('csrf') @HttpCode(200)
  async csrf(@Req() req: Request, @Res({ passthrough: true }) res: Response) {
    if (!await this.check(req, true)) throw new AuthError('CSRF_REJECTED', 'Browser origin required', 403);
    res.setHeader('Cache-Control', 'no-store'); return { csrfToken: await this.sessions.csrf(this.cookie(req)) };
  }
  @Post('logout') @HttpCode(200)
  async logout(@Body() body: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    await this.check(req, true); const input = object(body, ['all']);
    if (input.all !== undefined && typeof input.all !== 'boolean') throw new AuthError('INVALID_INPUT', 'Invalid all flag', 400);
    const identity = await this.sessions.authenticate(req.header('authorization'));
    await this.sessions.logout(identity, input.all === true);
    await this.assistantMemory.forget(identity.userId, identity.sessionId, input.all === true); // P21: drop assistant context on sign-out
    await this.realtime.revokeSession(identity.userId, identity.sessionId, input.all === true); // sockets of this session stop receiving private events
    this.setCookie(res, ''); return { message: 'Signed out' };
  }
}
