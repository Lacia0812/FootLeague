import { HttpException } from '@nestjs/common';
import { ApiProperty, ApiPropertyOptional } from '@nestjs/swagger';

const definitions = {
  REGISTRATION_CLOSED: [422, 'Registration is closed'],
  PLAYER_ALREADY_REGISTERED: [409, 'Player is already registered'],
  SHIRT_NUMBER_DUPLICATE: [409, 'Shirt number is already registered'],
  PLAYER_SUSPENDED: [422, 'Player is suspended'],
  INVALID_LINEUP: [422, 'Lineup is invalid'],
  RESOURCE_CONFLICT: [409, 'Resource is unavailable'],
  SCHEDULE_STALE: [409, 'Schedule has changed'],
  OPTIMIZER_NO_SOLUTION: [422, 'No schedule solution is available'],
  MATCH_STATE_INVALID: [422, 'Match state does not allow this operation'],
  SCORE_EVENT_MISMATCH: [422, 'Score does not match events'],
  RESULT_ALREADY_CONFIRMED: [409, 'Result is already confirmed'],
  DOWNSTREAM_MATCH_STARTED: [409, 'A dependent match has started'],
  IDEMPOTENCY_CONFLICT: [409, 'Idempotency key was used for another request'],
  VERSION_CONFLICT: [409, 'Resource version has changed'],
  WINNER_REQUIRED: [422, 'A winner is required'],
} as const;
type BusinessCode = keyof typeof definitions;
type SolverStatus = 'UNKNOWN' | 'INFEASIBLE';
type Details = { currentVersion?: number };

export class BusinessException extends HttpException {
  readonly details: Details & { solverStatus?: SolverStatus };
  constructor(readonly code: BusinessCode, details: Details & { solverStatus?: SolverStatus } = {}) {
    super(definitions[code][1], definitions[code][0]);
    if (code === 'OPTIMIZER_NO_SOLUTION' && !['UNKNOWN', 'INFEASIBLE'].includes(details.solverStatus ?? '')) {
      throw new Error('Solver status is required');
    }
    if (details.currentVersion !== undefined && (!Number.isSafeInteger(details.currentVersion) || details.currentVersion < 0)) {
      throw new Error('Invalid current version');
    }
    // Caller supplies a version only after authorizing visibility of the resource.
    this.details = {
      ...(details.currentVersion === undefined ? {} : { currentVersion: details.currentVersion }),
      ...(code === 'OPTIMIZER_NO_SOLUTION' ? { solverStatus: details.solverStatus } : {}),
    };
  }
}

export class ApiErrorDto {
  @ApiProperty({ enum: [...Object.keys(definitions), 'NOT_FOUND', 'INTERNAL_ERROR', 'REQUEST_REJECTED'] }) code!: string;
  @ApiProperty() message!: string;
  @ApiProperty({ type: 'object', additionalProperties: { type: 'array', items: { type: 'string' } } }) fieldErrors!: Record<string, string[]>;
  @ApiProperty({ format: 'uuid' }) requestId!: string;
  @ApiPropertyOptional({ type: 'integer', minimum: 0, description: 'Only after resource visibility is authorized' }) currentVersion?: number;
  @ApiPropertyOptional({ enum: ['UNKNOWN', 'INFEASIBLE'] }) solverStatus?: SolverStatus;
}
