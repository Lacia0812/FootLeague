import { Injectable } from '@nestjs/common';
import { AuthStore } from '../auth/store';
import { categoryOf, providerFromEnv, PushMessage, PushProvider } from './push.provider';

type Row = Record<string, any>; // eslint-disable-line @typescript-eslint/no-explicit-any -- pg rows are untyped
export interface PushNotification { id: string; userId: string; eventType: string; targetType: string; targetId: string; payload: Row }

function compose(n: PushNotification): { title: string; body: string } {
  const p = n.payload ?? {}; const teams = p.home || p.away ? `${p.home ?? ''} – ${p.away ?? ''}` : '';
  switch (categoryOf(n.eventType)) {
    case 'RESULT_CONFIRMED': return { title: 'Kết quả chính thức', body: teams || 'Có kết quả chính thức mới' };
    case 'MATCH_STARTED': return { title: 'Trận đấu đã bắt đầu', body: teams || 'Một trận bạn theo dõi đã bắt đầu' };
    case 'NEWS': return { title: String(p.title ?? 'Tin mới').slice(0, 100), body: 'Tin mới từ ban tổ chức' };
    default: return { title: 'Lịch thi đấu thay đổi', body: teams || 'Lịch thi đấu bạn theo dõi có thay đổi' };
  }
}

/**
 * Delivers an already-committed in-app notification to the user's opted-in devices. Push is a best-effort add-on:
 * - never throws and never blocks the in-app notification (called after commit, errors swallowed);
 * - requires (provider enabled) AND (per-category preference ON) AND (device registered under a live session);
 * - at most once per (notification, device) via push_deliveries; invalid tokens revoke the device.
 */
@Injectable()
export class PushDispatcher {
  private provider: PushProvider = providerFromEnv();
  constructor(private readonly store: AuthStore) {}
  /** Test hook / runtime override. */
  useProvider(provider: PushProvider) { this.provider = provider; }
  get available() { return this.provider.enabled; }

  async dispatch(n: PushNotification): Promise<{ attempted: number; sent: number; failed: number; skipped?: string }> {
    const out = { attempted: 0, sent: 0, failed: 0 };
    try {
      if (!this.provider.enabled) return { ...out, skipped: 'PROVIDER_DISABLED' };
      const category = categoryOf(n.eventType);
      if (!category) return { ...out, skipped: 'NO_CATEGORY' };
      const pool = this.store.pool;
      const pref = (await pool.query('SELECT push_enabled FROM notification_preferences WHERE user_id=$1 AND category=$2', [n.userId, category])).rows[0];
      if (!pref?.push_enabled) return { ...out, skipped: 'PREFERENCE_OFF' };
      const devices = (await pool.query(`SELECT d.id,d.token,d.platform FROM push_devices d JOIN auth_sessions s ON s.id=d.session_id AND s.revoked_at IS NULL AND s.expires_at>now()
        JOIN users u ON u.id=d.user_id AND u.status='ACTIVE' WHERE d.user_id=$1 AND d.revoked_at IS NULL ORDER BY d.last_seen_at DESC LIMIT 10`, [n.userId])).rows;
      if (!devices.length) return { ...out, skipped: 'NO_DEVICE' };
      const text = compose(n);
      for (const d of devices) {
        const claim = await pool.query("INSERT INTO push_deliveries(notification_id,device_id,status,reason) VALUES($1,$2,'FAILED','PENDING') ON CONFLICT DO NOTHING RETURNING device_id", [n.id, d.id]);
        if (!claim.rowCount) continue;
        out.attempted++;
        const message: PushMessage = { token: d.token, platform: d.platform, ...text, data: { notificationId: n.id, eventType: n.eventType, targetType: n.targetType, targetId: n.targetId, ...(typeof n.payload?.slug === 'string' ? { slug: n.payload.slug } : {}) } };
        let result;
        try { result = await this.provider.send(message); } catch { result = { ok: false, reason: 'PROVIDER_ERROR' }; }
        await pool.query('UPDATE push_deliveries SET status=$3,reason=$4,attempted_at=now() WHERE notification_id=$1 AND device_id=$2', [n.id, d.id, result.ok ? 'SENT' : 'FAILED', String(result.reason ?? (result.ok ? '' : 'FAILED')).slice(0, 100) || null]);
        if (result.ok) out.sent++; else out.failed++;
        if (result.invalidToken) await pool.query('UPDATE push_devices SET revoked_at=now() WHERE id=$1 AND revoked_at IS NULL', [d.id]);
      }
    } catch { /* push is best-effort; in-app notification is already durable */ }
    return out;
  }
}
