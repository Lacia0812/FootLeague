import { createHash, randomBytes, scrypt, timingSafeEqual } from 'node:crypto';

export const digest = (value: string): string => createHash('sha256').update(value).digest('hex');
export const token = (): string => randomBytes(32).toString('base64url');
function derive(password: string, salt: string): Promise<Buffer> {
  return new Promise((resolve, reject) => scrypt(password, salt, 64, { N: 131072, r: 8, p: 1, maxmem: 160 * 1024 * 1024 }, (error, key) => error ? reject(error) : resolve(key)));
}
export async function hashPassword(password: string): Promise<string> {
  const salt = randomBytes(16).toString('hex');
  return `scrypt$131072$8$1$${salt}$${(await derive(password, salt)).toString('hex')}`;
}
export async function passwordMatches(password: string, encoded: string | null): Promise<boolean> {
  const parts = encoded?.split('$');
  const valid = parts?.length === 6 && parts.slice(0, 4).join('$') === 'scrypt$131072$8$1';
  const key = await derive(password, valid ? parts[4] : '00000000000000000000000000000000');
  const expected = valid ? Buffer.from(parts[5], 'hex') : Buffer.alloc(64);
  return !!valid && expected.length === key.length && timingSafeEqual(key, expected);
}
