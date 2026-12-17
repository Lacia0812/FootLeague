export interface AppConfig {
  port: number;
  databaseUrl: string;
  redisUrl: string;
  origins: string[];
  production: boolean;
  /** Express `trust proxy` value (e.g. `uniquelocal` behind the compose nginx) so rate limits see the client IP, not the proxy's. Unset = trust nobody. */
  trustProxy?: string;
  /** OAuth "Web application" client id (public). Unset = Google sign-in is off. */
  googleClientId?: string;
  mail?: { host: string; port: number; user?: string; password?: string; from: string; webUrl: string; key: string };
}

export function loadConfig(env: NodeJS.ProcessEnv = process.env): AppConfig {
  const port = Number(env.PORT ?? 3000);
  if (!Number.isInteger(port) || port < 1 || port > 65535) throw new Error('Invalid PORT');
  const production = env.NODE_ENV === 'production';
  const databaseUrl = env.DATABASE_URL ?? '';
  const redisUrl = env.REDIS_URL ?? '';
  for (const [name, value, protocols] of [
    ['DATABASE_URL', databaseUrl, ['postgresql:', 'postgres:']],
    ['REDIS_URL', redisUrl, ['redis:', 'rediss:']],
  ] as const) {
    try {
      if (!(protocols as readonly string[]).includes(new URL(value).protocol)) throw new Error();
    } catch { throw new Error(`Invalid ${name}`); }
  }
  const origins = (env.CORS_ORIGINS ?? '').split(',').map(s => s.trim()).filter(Boolean);
  if (!origins.length) throw new Error('CORS_ORIGINS is required');
  for (const origin of origins) {
    const url = new URL(origin);
    if (url.origin !== origin || !['http:', 'https:'].includes(url.protocol) || (production && url.protocol !== 'https:')) {
      throw new Error('Invalid CORS_ORIGINS; production requires HTTPS origins');
    }
  }
  const key = env.AUTH_MAIL_KEY ?? '';
  if (key && !/^[a-f0-9]{64}$/.test(key)) throw new Error('Invalid AUTH_MAIL_KEY');
  if (production && !key) throw new Error('AUTH_MAIL_KEY is required');
  const webUrl = env.AUTH_WEB_URL ?? origins[0];
  if (!origins.includes(webUrl)) throw new Error('AUTH_WEB_URL must be an allowed origin');
  const smtpPort = Number(env.SMTP_PORT ?? 1025);
  if (!Number.isInteger(smtpPort) || smtpPort < 1 || smtpPort > 65535) throw new Error('Invalid SMTP_PORT');
  const trustProxy = env.TRUST_PROXY?.trim() || undefined;
  if (trustProxy && !/^[a-z0-9.:/, ]{1,200}$/i.test(trustProxy)) throw new Error('Invalid TRUST_PROXY');
  const googleClientId = env.GOOGLE_CLIENT_ID?.trim() || undefined;
  if (googleClientId && !/^[0-9]+-[a-z0-9]+\.apps\.googleusercontent\.com$/.test(googleClientId)) throw new Error('Invalid GOOGLE_CLIENT_ID');
  return { googleClientId, port, databaseUrl, redisUrl, origins, production, trustProxy, mail: key ? { host: env.SMTP_HOST ?? '127.0.0.1', port: smtpPort, user: env.SMTP_USER, password: env.SMTP_PASSWORD, from: env.SMTP_FROM ?? 'FootLeague <noreply@footleague.invalid>', webUrl, key } : undefined };
}

/** EX-08 settings, read lazily per request so the flag can be flipped without rebuilding. Default OFF; production can never lower the SRS 12.3 thresholds. */
export function predictionSettings(env: NodeJS.ProcessEnv = process.env) {
  const production = env.NODE_ENV === 'production';
  const positive = (value: string | undefined, fallback: number) => { const n = Number(value); return value !== undefined && Number.isInteger(n) && n >= 1 ? n : fallback; };
  const minMatches = production ? 1000 : positive(env.PREDICTION_MIN_MATCHES, 1000);
  const minPerClass = production ? 100 : positive(env.PREDICTION_MIN_PER_CLASS, 100);
  return { enabled: env.PREDICTION_ENABLED === 'true', minMatches, minPerClass };
}
