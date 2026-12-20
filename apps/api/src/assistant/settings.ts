/**
 * P21 assistant settings, read lazily per request (same pattern as predictionSettings) so the flag can be flipped
 * without a rebuild. Default OFF. The API key is only ever read here, server side; it is never logged or returned.
 */
export interface AssistantSettings {
  enabled: boolean;
  /** LLM mode needs provider + model + key; otherwise the assistant runs in BASIC mode (no external call). */
  llm: { provider: 'anthropic' | 'gemini'; model: string; fallbackModels?: string[]; apiKey: string; baseUrl?: string; maxTokens: number; timeoutMs: number; stepTimeoutMs: number; effort?: 'low' | 'medium' | 'high'; fallbacks: boolean; maxCostUsd: number; priceInPerMTok: number; priceOutPerMTok: number } | null;
  /** Why LLM mode is off, for the status endpoint (no secret values). */
  llmMissing: string[];
  maxMessageLength: number;
  maxTurns: number;
  maxToolCalls: number;
  memoryTtlSeconds: number;
  rateUser: number;
  rateGuest: number;
  rateWindowSeconds: number;
}

const int = (value: string | undefined, fallback: number, min: number, max: number) => {
  const n = Number(value);
  return value !== undefined && value !== '' && Number.isInteger(n) && n >= min && n <= max ? n : fallback;
};
const num = (value: string | undefined, fallback: number, min: number, max: number) => {
  const n = Number(value);
  return value !== undefined && value !== '' && Number.isFinite(n) && n >= min && n <= max ? n : fallback;
};

const MODEL_NAME = /^[A-Za-z0-9._:@/-]{3,100}$/;

export function assistantSettings(env: NodeJS.ProcessEnv = process.env): AssistantSettings {
  const provider = (env.AI_PROVIDER ?? '').trim().toLowerCase();
  const model = (env.AI_MODEL ?? '').trim();
  // P21.04b: Anthropic or Google Gemini, chosen by AI_PROVIDER; each reads only its own server-side key.
  const apiKey = (provider === 'gemini' ? env.GEMINI_API_KEY : env.ANTHROPIC_API_KEY ?? '')?.trim() ?? '';
  const missing: string[] = [];
  if (provider !== 'anthropic' && provider !== 'gemini') missing.push('AI_PROVIDER');
  if (!MODEL_NAME.test(model)) missing.push('AI_MODEL');
  if (provider === 'anthropic' && !apiKey) missing.push('ANTHROPIC_API_KEY');
  if (provider === 'gemini' && !apiKey) missing.push('GEMINI_API_KEY');
  const baseUrl = provider === 'gemini' ? ((env.GEMINI_BASE_URL ?? '').trim() || 'https://generativelanguage.googleapis.com') : undefined;
  if (baseUrl && !/^https?:\/\/[A-Za-z0-9.:-]+$/.test(baseUrl)) missing.push('GEMINI_BASE_URL');
  const effort = ['low', 'medium', 'high'].includes(env.AI_EFFORT ?? '') ? env.AI_EFFORT as 'low' | 'medium' | 'high' : undefined;
  const fallbackModels = provider === 'gemini'
    ? [...new Set((env.AI_FALLBACK_MODELS ?? '').split(',').map(name => name.trim()))]
      .filter(name => name !== model && MODEL_NAME.test(name)).slice(0, 3)
    : undefined;
  return {
    enabled: env.AI_ASSISTANT_ENABLED === 'true',
    llm: missing.length ? null : {
      provider: provider as 'anthropic' | 'gemini', model, apiKey, ...(fallbackModels ? { fallbackModels } : {}), ...(baseUrl ? { baseUrl } : {}),
      maxTokens: int(env.AI_MAX_OUTPUT_TOKENS, 1024, 128, 4096),
      timeoutMs: int(env.AI_TIMEOUT_MS, 25000, 1000, 60000),
      stepTimeoutMs: int(env.AI_STEP_TIMEOUT_MS, 8000, 1000, 60000),
      effort,
      fallbacks: env.AI_FALLBACKS === 'default',
      maxCostUsd: num(env.AI_MAX_COST_USD, 0.05, 0.001, 1),
      priceInPerMTok: num(env.AI_PRICE_INPUT_PER_MTOK, 4, 0, 100),
      priceOutPerMTok: num(env.AI_PRICE_OUTPUT_PER_MTOK, 20, 0, 500),
    },
    llmMissing: missing,
    maxMessageLength: 500,
    maxTurns: int(env.AI_MAX_TURNS, 10, 2, 30),
    maxToolCalls: int(env.AI_MAX_TOOL_CALLS, 4, 1, 8),
    memoryTtlSeconds: int(env.AI_MEMORY_TTL_SECONDS, 1800, 60, 86400),
    rateUser: int(env.AI_RATE_USER, 40, 1, 1000),
    rateGuest: int(env.AI_RATE_GUEST, 15, 1, 1000),
    rateWindowSeconds: int(env.AI_RATE_WINDOW_SECONDS, 600, 10, 86400),
  };
}
