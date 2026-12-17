import { Body, Controller, Delete, Get, HttpCode, Param, Post, Req, Res, UseGuards } from '@nestjs/common';
import { ApiBearerAuth, ApiBody, ApiOkResponse, ApiResponse, ApiTags } from '@nestjs/swagger';
import type { Request, Response } from 'express';
import { OptionalFeatureGuard } from '../optional-feature.guard';
import { AssistantService } from './assistant.service';

const context = { type: 'object', additionalProperties: false, description: 'Page context; validated and re-authorized server side', properties: {
  seasonSlug: { type: 'string', pattern: '^[a-z0-9][a-z0-9-]{2,79}$' }, matchId: { type: 'string', format: 'uuid' }, teamId: { type: 'string', format: 'uuid' } } };
const source = { type: 'object', required: ['kind', 'label', 'route'], properties: {
  kind: { type: 'string', enum: ['SEASONS', 'SEASON', 'RULES', 'SCHEDULE', 'FIXTURES', 'STANDINGS', 'STATS', 'MATCH', 'ACCOUNT', 'CHARTER', 'GUIDE', 'WORK'] }, label: { type: 'string' },
  route: { type: 'string', description: 'Internal app route built by the server from validated ids' }, seasonSlug: { type: 'string' }, matchId: { type: 'string' },
  revision: { type: 'integer' }, versionNo: { type: 'integer' }, updatedAt: { type: 'string', format: 'date-time' }, official: { type: 'boolean' }, timezone: { type: 'string' } } };
const link = { type: 'object', required: ['label', 'route'], properties: { label: { type: 'string' }, route: { type: 'string' } } };
const reply = { type: 'object', required: ['conversationId', 'messageId', 'status', 'mode', 'degraded', 'text', 'sources', 'links', 'clarifications', 'context', 'turn', 'maxTurns', 'generatedAt'], properties: {
  conversationId: { type: 'string', format: 'uuid' }, messageId: { type: 'string', format: 'uuid' },
  status: { type: 'string', enum: ['ANSWERED', 'CLARIFY', 'NO_DATA', 'REFUSED', 'LIMIT'] }, mode: { type: 'string', enum: ['LLM', 'BASIC'] },
  degraded: { type: 'boolean', description: 'LLM was configured but failed; answer built by the deterministic tools' },
  text: { type: 'string', description: 'Plain text; never HTML or links' }, sources: { type: 'array', items: source }, links: { type: 'array', items: link },
  clarifications: { type: 'array', items: { type: 'object', required: ['label', 'context'], properties: { label: { type: 'string' }, context } } },
  context: { type: 'object', properties: { ...context.properties, seasonName: { type: 'string' }, teamName: { type: 'string' } } },
  turn: { type: 'integer' }, maxTurns: { type: 'integer' }, generatedAt: { type: 'string', format: 'date-time' } } };

/** P21 AI assistant: read-only lookups; 404 unless AI_ASSISTANT_ENABLED=true (same convention as other optional modules). */
@ApiTags('Assistant (P21, read-only, optional)') @ApiBearerAuth()
@ApiResponse({ status: 'default', description: 'Safe error', schema: { $ref: '#/components/schemas/ApiErrorDto' } })
@UseGuards(new OptionalFeatureGuard('AI_ASSISTANT_ENABLED'))
@Controller('assistant')
export class AssistantController {
  constructor(private readonly assistant: AssistantService) {}

  @Get('status')
  @ApiOkResponse({ schema: { type: 'object', required: ['enabled', 'mode', 'provider', 'maxMessageLength', 'maxTurns', 'readOnly'], properties: {
    enabled: { type: 'boolean' }, mode: { type: 'string', enum: ['LLM', 'BASIC'] }, provider: { type: 'string', nullable: true }, maxMessageLength: { type: 'integer' }, maxTurns: { type: 'integer' }, readOnly: { type: 'boolean' } } } })
  status(@Res({ passthrough: true }) res: Response) { res.setHeader('Cache-Control', 'no-store'); return this.assistant.status(); }

  @Post('messages') @HttpCode(200)
  @ApiBody({ schema: { type: 'object', required: ['message', 'clientMessageId'], additionalProperties: false, properties: {
    message: { type: 'string', minLength: 1, maxLength: 500 }, clientMessageId: { type: 'string', format: 'uuid', description: 'Retry key; the same id returns the stored reply' },
    conversationId: { type: 'string', format: 'uuid', description: 'Optional; looked up only inside the caller’s own session memory' }, context } } })
  @ApiOkResponse({ schema: reply })
  async message(@Body() body: unknown, @Req() req: Request, @Res({ passthrough: true }) res: Response) { res.setHeader('Cache-Control', 'no-store'); return this.assistant.message(req, body); }

  @Delete('conversations')
  @ApiOkResponse({ schema: { type: 'object', properties: { cleared: { type: 'boolean' } } } })
  async clearAll(@Req() req: Request) { return this.assistant.clear(req, undefined); }

  @Delete('conversations/:id')
  @ApiOkResponse({ schema: { type: 'object', properties: { cleared: { type: 'boolean' } } } })
  async clear(@Param('id') id: string, @Req() req: Request) { return this.assistant.clear(req, id); }
}
