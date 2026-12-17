import { Inject, Injectable, OnModuleDestroy, OnModuleInit } from '@nestjs/common';
import { createCipheriv, createDecipheriv, randomBytes } from 'node:crypto';
import { PoolClient } from 'pg';
import nodemailer from 'nodemailer';
import { AppConfig } from '../config';
import { AuthStore } from './store';

@Injectable()
export class AuthMail implements OnModuleInit, OnModuleDestroy {
  private timer?: NodeJS.Timeout;
  private pending?: Promise<void>;
  constructor(private readonly store: AuthStore, @Inject('CONFIG') private readonly config: AppConfig) {}
  onModuleInit(): void {
    if (this.config.mail) this.timer = setInterval(() => { if (!this.pending) { this.pending = this.deliver().catch(() => undefined).finally(() => { this.pending = undefined; }); } }, 2000);
    this.timer?.unref();
  }
  async onModuleDestroy(): Promise<void> { clearInterval(this.timer); await this.pending; }
  async queue(c: PoolClient, userId: string, email: string, purpose: 'VERIFY' | 'RESET', token: string): Promise<void> {
    // Fragment is consumed and cleared by the client; never sent in server URLs/logs.
    const path = `/auth/action#purpose=${purpose}&token=${token}`;
    const verify = purpose === 'VERIFY';
    const title = verify ? 'Xác thực email của bạn' : 'Đặt lại mật khẩu';
    const lead = verify ? 'Cảm ơn bạn đã đăng ký FootLeague. Mở liên kết dưới đây để kích hoạt tài khoản.' : 'Mở liên kết dưới đây để đặt mật khẩu mới cho tài khoản FootLeague.';
    const note = 'Liên kết dùng một lần và hết hạn sau 15 phút. Nếu bạn không yêu cầu, hãy bỏ qua thư này.';
    await this.enqueue(c, userId, email, title, lead, note, path, verify ? 'Xác thực email' : 'Đặt mật khẩu mới');
  }
  /** Someone signed up (or asked for a verification mail) with an address that already has an active account. Holds no token. */
  async queueExists(c: PoolClient, userId: string, email: string, hasPassword: boolean): Promise<void> {
    await this.enqueue(c, userId, email, 'Email này đã có tài khoản',
      hasPassword ? 'Email của bạn đã có tài khoản FootLeague và đã được xác thực. Hãy đăng nhập bằng mật khẩu cũ. Nếu quên, bấm "Quên mật khẩu?" ở trang đăng nhập.'
        : 'Email của bạn đã có tài khoản FootLeague, tạo bằng nút Google. Hãy bấm đăng nhập bằng Google. Nếu muốn dùng mật khẩu, bấm "Quên mật khẩu?" ở trang đăng nhập để đặt.',
      'Tài khoản của bạn không có gì thay đổi. Nếu không phải bạn vừa đăng ký, hãy bỏ qua thư này.', '/login', 'Mở trang đăng nhập');
  }
  private async enqueue(c: PoolClient, userId: string, email: string, title: string, lead: string, note: string, path: string, button: string): Promise<void> {
    const mail = this.config.mail;
    if (!mail) throw new Error('SMTP configuration required');
    const iv = randomBytes(12);
    const cipher = createCipheriv('aes-256-gcm', Buffer.from(mail.key, 'hex'), iv);
    const link = mail.webUrl + path;
    const payload = JSON.stringify({ to: email, subject: `FootLeague: ${title}`, text: `${lead}\n\n${link}\n\n${note}`,
      html: `<div style="font-family:Arial,sans-serif;max-width:480px;margin:auto;color:#1f2430"><h2 style="color:#d42e38">FootLeague</h2><h3>${title}</h3><p>${lead}</p><p style="margin:28px 0"><a href="${link.replace('&', '&amp;')}" style="background:#d42e38;color:#fff;padding:13px 26px;border-radius:24px;text-decoration:none;font-weight:bold">${button}</a></p><p style="color:#667085;font-size:13px">${note}</p></div>` });
    const encrypted = Buffer.concat([cipher.update(payload, 'utf8'), cipher.final()]);
    await c.query("INSERT INTO auth_mail_queue(user_id,encrypted_payload,expires_at) VALUES($1,$2,now()+interval '15 minutes')", [userId, [iv, cipher.getAuthTag(), encrypted].map(b => b.toString('base64url')).join('.')]);
  }
  async deliver(): Promise<void> {
    const mail = this.config.mail;
    if (!mail) return;
    await this.store.transaction(async c => {
      await c.query('UPDATE auth_mail_queue SET encrypted_payload=NULL WHERE expires_at<=now() AND encrypted_payload IS NOT NULL');
      const { rows } = await c.query('SELECT id,encrypted_payload FROM auth_mail_queue WHERE sent_at IS NULL AND encrypted_payload IS NOT NULL AND next_attempt_at<=now() AND attempts<8 ORDER BY next_attempt_at LIMIT 1 FOR UPDATE SKIP LOCKED');
      if (!rows.length) return;
      const row = rows[0];
      try {
        const [iv, tag, data] = row.encrypted_payload.split('.').map((s: string) => Buffer.from(s, 'base64url'));
        const decipher = createDecipheriv('aes-256-gcm', Buffer.from(mail.key, 'hex'), iv); decipher.setAuthTag(tag);
        const payload = JSON.parse(Buffer.concat([decipher.update(data), decipher.final()]).toString());
        const transport = nodemailer.createTransport({ host: mail.host, port: mail.port, secure: mail.port === 465, requireTLS: this.config.production, auth: mail.user ? { user: mail.user, pass: mail.password } : undefined, connectionTimeout: 5000, socketTimeout: 5000, logger: false, debug: false });
        try { await transport.sendMail({ from: mail.from, ...payload, messageId: `<${row.id}@${new URL(mail.webUrl).hostname}>` }); }
        finally { transport.close(); }
        await c.query('UPDATE auth_mail_queue SET sent_at=now(),encrypted_payload=NULL WHERE id=$1', [row.id]);
      } catch {
        await c.query("UPDATE auth_mail_queue SET attempts=attempts+1,next_attempt_at=now()+least(300,power(2,attempts+1))*interval '1 second' WHERE id=$1", [row.id]);
      }
    });
  }
}
