import { CanActivate, NotFoundException } from '@nestjs/common';

/** Checked on every request; disabling an extension does not alter its data. */
export class OptionalFeatureGuard implements CanActivate {
  constructor(private readonly flag: 'BOOKING_ENABLED' | 'COMMUNITY_ENABLED' | 'AI_ASSISTANT_ENABLED') {}
  canActivate(): boolean {
    if (process.env[this.flag] !== 'true') throw new NotFoundException();
    return true;
  }
}
