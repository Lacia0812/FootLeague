import { HttpException } from '@nestjs/common';
export class AuthError extends HttpException {
  constructor(readonly code: string, message: string, status: number, readonly fields: Record<string, string[]> = {}, readonly extra: Record<string, unknown> = {}) { super(message, status); }
}
export function object(value: unknown, allowed: string[]): Record<string, unknown> {
  if (!value || typeof value !== 'object' || Array.isArray(value) || Object.keys(value).some(k => !allowed.includes(k))) throw new AuthError('INVALID_INPUT', 'Invalid request fields', 400);
  return value as Record<string, unknown>;
}
export function string(value: unknown, field: string, min: number, max: number): string {
  if (typeof value !== 'string' || [...value].length < min || [...value].length > max) throw new AuthError('INVALID_INPUT', 'Check the highlighted fields', 422, { [field]: [`Length must be ${min}–${max}`] });
  return value;
}
export function passwordInput(value: unknown): string {
  return string(value, 'password', 12, 128);
}
export function email(value: unknown): string {
  const result = string(value, 'email', 3, 254).trim().toLowerCase();
  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(result)) throw new AuthError('INVALID_INPUT', 'Invalid email', 422, { email: ['Invalid email'] });
  return result;
}
/** Sign-in accepts an email or a short account name such as `admin` (only accounts created by an operator have one; sign-up needs an email). */
export function loginId(value: unknown): string {
  const result = string(value, 'email', 3, 254).trim().toLowerCase();
  return /^[a-z0-9][a-z0-9._-]{2,63}$/.test(result) ? result : email(value);
}
export const uuid = (value: unknown): string => {
  const result = string(value, 'id', 36, 36);
  if (!/^[a-f0-9]{8}-[a-f0-9]{4}-[1-5][a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/i.test(result)) throw new AuthError('INVALID_INPUT', 'Invalid identifier', 400);
  return result;
};
