/**
 * Privacy filter for text that may leave the server (sent to the LLM provider) or be kept in short-term memory.
 * Contact details, identity numbers, birth dates and bearer-like tokens are replaced by neutral placeholders.
 * Applied to user input AND to every tool payload before it is serialised for the model.
 */
const rules: Array<[RegExp, string]> = [
  [/\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b/g, '[email]'],
  [/\bBearer\s+[A-Za-z0-9._~+/-]{8,}=*/gi, '[token]'],
  [/\b(?:sk|pk|rk)-[A-Za-z0-9_-]{8,}\b/g, '[token]'],
  // Opaque secrets (mixed case + digits, e.g. 43-char session tokens). Lower-case slugs and UUIDs never match.
  [/\b(?=[A-Za-z0-9_-]*[A-Z])(?=[A-Za-z0-9_-]*[a-z])(?=[A-Za-z0-9_-]*\d)[A-Za-z0-9_-]{32,}\b/g, '[token]'],
  // Birth dates only when introduced as such; ordinary dates ("trận ngày 22/8") are needed for schedule questions.
  [/((?:ngày|ngay)\s*(?:sinh)|sinh\s*(?:ngày|ngay|năm|nam)?|dob|birth(?:day|date)?)\s*[:-]?\s*\d{1,4}[./-]\d{1,2}(?:[./-]\d{1,4})?/gi, '$1 [ngày sinh]'],
  [/(?:\+?84|0)(?:[\s.-]?\d){9,10}\b/g, '[số điện thoại]'],
  [/\b\d{9,12}\b/g, '[mã số]'],
];

export function redact(text: string): string {
  let out = text;
  for (const [pattern, replacement] of rules) out = out.replace(pattern, replacement);
  return out;
}

/** Keys that are never forwarded to the provider or the client, whatever tool produced them. */
const forbiddenKeys = /^(email|emails?_?normalized|phone|phones?|contact|organizerContact|birth|birthDate|dateOfBirth|dob|idNumber|identity|document|documents|note|notes|internalNote|password|token|accessToken|refreshToken|csrf|address)$/i;

/** Deep copy keeping only plain JSON values, dropping forbidden keys and redacting every string. */
export function scrub<T>(value: T, depth = 0): T {
  if (depth > 8) return null as T;
  if (typeof value === 'string') return redact(value) as T;
  if (Array.isArray(value)) return value.slice(0, 50).map(v => scrub(v, depth + 1)) as T;
  if (value && typeof value === 'object') {
    if (value instanceof Date) return value.toISOString() as T;
    const out: Record<string, unknown> = {};
    for (const [k, v] of Object.entries(value as Record<string, unknown>)) if (!forbiddenKeys.test(k) && v !== undefined) out[k] = scrub(v, depth + 1);
    return out as T;
  }
  return value;
}
