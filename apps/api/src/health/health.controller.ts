import { Controller, Get, Res } from '@nestjs/common';
import { ApiOkResponse, ApiServiceUnavailableResponse, ApiTags } from '@nestjs/swagger';
import type { Response } from 'express';
import { DependenciesService } from './dependencies.service';
import { HealthDto, ReadinessDto } from './health.dto';

@ApiTags('operations')
@Controller()
export class HealthController {
  constructor(private readonly dependencies: DependenciesService) {}

  @Get('health')
  @ApiOkResponse({ type: HealthDto, description: 'Process liveness; does not assert database readiness.' })
  health(): HealthDto { return { status: 'ok', service: 'footleague-api' }; }

  @Get('ready')
  @ApiOkResponse({ type: ReadinessDto })
  @ApiServiceUnavailableResponse({ type: ReadinessDto })
  async ready(@Res({ passthrough: true }) response: Response): Promise<ReadinessDto> {
    const dependencies = await this.dependencies.probe();
    const ready = Object.values(dependencies).every(value => value === 'up');
    response.status(ready ? 200 : 503);
    response.setHeader('Cache-Control', 'no-store');
    return { status: ready ? 'ready' : 'not_ready', dependencies };
  }
}
