import { ArgumentsHost, Catch, ExceptionFilter, HttpException } from '@nestjs/common';
import type { Request, Response, NextFunction } from 'express';
import { randomUUID } from 'node:crypto';
import { BusinessException } from './errors';
import { AuthError } from './auth/input';

export function requestContext(request: Request, response: Response, next: NextFunction): void {
  const candidate = request.header('x-request-id');
  const requestId = candidate && /^[a-f0-9]{8}-[a-f0-9]{4}-[1-5][a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/i.test(candidate) ? candidate : randomUUID();
  response.setHeader('X-Request-Id', requestId);
  response.setHeader('X-Content-Type-Options', 'nosniff'); response.setHeader('X-Frame-Options', 'DENY'); response.setHeader('Referrer-Policy', 'no-referrer');
  const start = performance.now();
  response.on('finish', () => {
    // Deliberate allowlist: do not log URL/query, body, cookies or authorization.
    console.log(JSON.stringify({ level: 'info', event: 'http_request', requestId, method: request.method, statusCode: response.statusCode, durationMs: Math.round(performance.now() - start) }));
  });
  next();
}

@Catch()
export class SafeExceptionFilter implements ExceptionFilter {
  catch(error: unknown, host: ArgumentsHost): void {
    const response = host.switchToHttp().getResponse<Response>();
    if (error instanceof AuthError) {
      response.status(error.getStatus()).json({ ...error.extra, code: error.code, message: error.message, fieldErrors: error.fields, requestId: response.getHeader('X-Request-Id') });
      return;
    }
    const tooLarge = (error as { type?: string })?.type === 'entity.too.large';
    const status = error instanceof HttpException ? error.getStatus() : tooLarge ? 413 : 500;
    if (status >= 500) { const e = error as { name?: string; code?: string; message?: string }; console.error(JSON.stringify({ level: 'error', event: 'unhandled_error', requestId: response.getHeader('X-Request-Id'), name: e?.name, code: e?.code, message: String(e?.message ?? '').slice(0, 200) })); } // no body/headers/stack
    response.status(status).json({ code: error instanceof BusinessException ? error.code : status === 404 ? 'NOT_FOUND' : status >= 500 ? 'INTERNAL_ERROR' : 'REQUEST_REJECTED', message: error instanceof BusinessException ? error.message : status === 404 ? 'Resource not found' : 'Request could not be completed', fieldErrors: {}, requestId: response.getHeader('X-Request-Id'), ...(error instanceof BusinessException ? error.details : {}) });
  }
}
