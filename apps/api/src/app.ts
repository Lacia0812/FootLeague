import 'reflect-metadata';
import { DynamicModule, Module } from '@nestjs/common';
import { NestFactory } from '@nestjs/core';
import type { NestExpressApplication } from '@nestjs/platform-express';
import { DocumentBuilder, SwaggerModule } from '@nestjs/swagger';
import { AppConfig } from './config';
import { DependenciesService } from './health/dependencies.service';
import { HealthController } from './health/health.controller';
import { requestContext, SafeExceptionFilter } from './http';
import { ApiErrorDto } from './errors';
import { AVATAR_MAX_BYTES } from './auth/avatar';
import { AuthStore } from './auth/store';
import { AuthMail } from './auth/mail';
import { Accounts } from './auth/accounts';
import { Sessions } from './auth/sessions';
import { GoogleSignIn } from './auth/google';
import { AuthController } from './auth/auth.controller';
import { Permissions } from './auth/permissions';
import { MeController } from './auth/me.controller';
import { OrganizerRequestsController } from './auth/organizer-requests.controller';
import { OrganizerRequests } from './auth/organizer-requests';
import { SeasonsService } from './seasons/seasons.service';
import { TeamsService } from './teams/teams.service';
import { RegistrationsService } from './teams/registrations.service';
import { RosterImportService } from './teams/roster-import.service';
import { ExportsService } from './exports/exports.service';
import { ExportsController, PublicExportsController } from './exports/exports.controller';
import { TeamsController } from './teams/teams.controller';
import { CompetitionService } from './competition/competition.service';
import { CompetitionController } from './competition/competition.controller';
import { LineupsController } from './lineups/lineups.controller';
import { LineupsService } from './lineups/lineups.service';
import { RealtimeService } from './realtime/realtime.service';
import { SocialController } from './realtime/social.controller';
import { MatchesController, PublicLiveController, MyMatchesController } from './matches/matches.controller';
import { MatchesService } from './matches/matches.service';
import { DisciplineService } from './results/discipline.service';
import { ResultsService } from './results/results.service';
import { PublicProfilesController, PublicResultsController, ResultsController } from './results/results.controller';
import { ProfilesService } from './results/profiles.service';
import { ResourcesService } from './scheduling/resources.service';
import { OptimizationService } from './scheduling/optimization.service';
import { SchedulesService } from './scheduling/schedules.service';
import { PublicScheduleController, ResourcesController, SchedulesController, OptimizationController } from './scheduling/scheduling.controller';
import { PublicCompetitionsController, PublicSeasonsController, SeasonsController } from './seasons/seasons.controller';
import { ContentService } from './content/content.service';
import { VideosService } from './content/videos.service';
import { ContentController, PublicContentController, PublicVideosController, VideosController } from './content/content.controller';
import { PushDispatcher } from './notifications/push.dispatcher';
import { PushController } from './notifications/push.controller';
import { BookingSupport } from './booking/booking.support';
import { BookingService } from './booking/booking.service';
import { VenueOpsService } from './booking/venue-ops.service';
import { BookingsController, PublicVenuesController, VenueOpsController } from './booking/booking.controller';
import { FriendlyService } from './community/friendly.service';
import { PollsService } from './community/polls.service';
import { FriendlyController, PollsController } from './community/community.controller';
import { PredictionService } from './prediction/prediction.service';
import { PredictionModelsController, PublicPredictionController } from './prediction/prediction.controller';
import { AssistantController } from './assistant/assistant.controller';
import { AssistantService } from './assistant/assistant.service';
import { AssistantTools } from './assistant/tools';
import { AssistantMemory } from './assistant/memory';

@Module({})
class ApplicationModule {
  static configure(config: AppConfig): DynamicModule {
    return { module: ApplicationModule, controllers: [HealthController, OptimizationController, AuthController, MeController, OrganizerRequestsController, SeasonsController, PublicSeasonsController, PublicCompetitionsController, TeamsController, CompetitionController, ResourcesController, SchedulesController, PublicScheduleController, LineupsController, MatchesController, PublicLiveController, MyMatchesController, SocialController, ResultsController, PublicResultsController, PublicProfilesController, ExportsController, PublicExportsController, ContentController, PublicContentController, VideosController, PublicVideosController, PushController, PublicVenuesController, BookingsController, VenueOpsController, FriendlyController, PollsController, PublicPredictionController, PredictionModelsController, AssistantController], providers: [DependenciesService, AuthStore, AuthMail, Accounts, Sessions, GoogleSignIn, Permissions, OrganizerRequests, SeasonsService, TeamsService, RegistrationsService, RosterImportService, ExportsService, CompetitionService, ResourcesService, SchedulesService, OptimizationService, LineupsService, MatchesService, ResultsService, ProfilesService, DisciplineService, RealtimeService, ContentService, VideosService, PushDispatcher, BookingSupport, BookingService, VenueOpsService, FriendlyService, PollsService, PredictionService, AssistantTools, AssistantMemory, AssistantService, { provide: 'CONFIG', useValue: config }] };
  }
}

export async function createApp(config: AppConfig) {
  const app = await NestFactory.create<NestExpressApplication>(ApplicationModule.configure(config), { logger: false });
  // Behind nginx every request comes from the proxy; without this all web users share one rate-limit bucket (review 12/12/2026).
  if (config.trustProxy) (app.getHttpAdapter().getInstance() as { set: (k: string, v: unknown) => void }).set('trust proxy', /^\d+$/.test(config.trustProxy) ? Number(config.trustProxy) : config.trustProxy);
  app.use(requestContext);
  app.useBodyParser('raw', { type: 'image/png', limit: AVATAR_MAX_BYTES }); // read only by PUT me/avatar and PUT competitions/:id/logo
  app.setGlobalPrefix('api/v1');
  app.enableCors({ origin: config.origins, credentials: true, exposedHeaders: ['X-Request-Id'], allowedHeaders: ['Content-Type', 'Authorization', 'X-Request-Id', 'X-CSRF-Token', 'Idempotency-Key'] });
  app.useGlobalFilters(new SafeExceptionFilter());
  const document = SwaggerModule.createDocument(app, new DocumentBuilder().setTitle('FootLeague API').setDescription('Foundation endpoints and SRS 1.2 error contract. Business endpoints are implemented in their assigned stages.').setVersion('1.1.0').build(), { extraModels: [ApiErrorDto] });
  document.components!.responses = { SafeError: { description: 'Safe error envelope; domain codes are emitted only by implemented services.', content: { 'application/json': { schema: { $ref: '#/components/schemas/ApiErrorDto' } } } } };
  SwaggerModule.setup('api/docs', app, document, { jsonDocumentUrl: 'api/openapi.json', swaggerOptions: { persistAuthorization: false } });
  app.enableShutdownHooks();
  await app.init();
  if (process.env.REALTIME_DISABLED !== '1') await app.get(RealtimeService).attach(app.getHttpServer(), config.origins, config.redisUrl);
  return { app, document };
}
