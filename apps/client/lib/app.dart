import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'core/theme/theme_mode.dart';
import 'shared/ui/ui.dart';
import 'shared/main_shell.dart';
import 'features/social/follows_page.dart';
import 'features/social/notifications_page.dart';
import 'features/social/my_schedule_page.dart';
import 'package:go_router/go_router.dart';
import 'features/status/status_page.dart';
import 'features/auth/auth_page.dart';
import 'features/auth/dashboard_page.dart';
import 'features/assistant/assistant_entry.dart';
import 'features/seasons/public_seasons_page.dart';
import 'features/seasons/season_detail_page.dart';
import 'features/seasons/manage_seasons_page.dart';
import 'features/teams/teams_pages.dart';
import 'features/competition/draw_page.dart';
import 'features/scheduling/schedule_page.dart';
import 'features/scheduling/venues_manage_page.dart';
import 'features/lineups/lineup_page.dart';
import 'features/admin/admin_audit_page.dart';
import 'features/admin/admin_organizer_requests_page.dart';
import 'features/admin/admin_roles_page.dart';
import 'features/matches/live_match_page.dart';
import 'features/matches/public_match_page.dart';
import 'features/results/audit_page.dart';
import 'features/results/results_page.dart';
import 'features/competition/standings_page.dart';
import 'features/profiles/profile_pages.dart';
import 'features/teams/registration_pages.dart';
import 'features/teams/roster_import.dart';
import 'features/content/manage_content_page.dart';
import 'features/social/notification_settings_page.dart';
import 'features/booking/venues_pages.dart';
import 'features/booking/bookings_pages.dart';
import 'features/booking/rental_page.dart';
import 'features/community/friendly_page.dart';
import 'features/community/polls_pages.dart';

class FootLeagueApp extends StatefulWidget {
  const FootLeagueApp({super.key});
  @override
  State<FootLeagueApp> createState() => _FootLeagueAppState();
}

class _FootLeagueAppState extends State<FootLeagueApp> {
  late final router = GoRouter(routes: [
    GoRoute(path: '/', redirect: (_, _) => '/seasons'),
    GoRoute(path: '/login', builder: (_, _) => const AuthPage()),
    GoRoute(path: '/register', builder: (_, _) => const AuthPage(register: true)),
    GoRoute(path: '/auth/action', builder: (_, _) => const AuthPage(action: true)),
    ShellRoute(builder: (_, state, child) => MainShell(location: state.uri.path, uri: state.uri, child: child), routes: [
      GoRoute(path: '/dashboard', builder: (_, _) => const DashboardPage()),
      GoRoute(path: '/schedule', builder: (_, _) => const MySchedulePage()),
      GoRoute(path: '/follows', builder: (_, _) => const FollowsPage()),
      GoRoute(path: '/assistant', builder: (_, _) => const AssistantPage()),
      GoRoute(path: '/notifications', builder: (_, _) => const NotificationsPage()),
      GoRoute(path: '/seasons', builder: (_, state) => PublicSeasonsPage(query: state.uri.queryParameters)),
      GoRoute(path: '/seasons/:slug', builder: (_, state) => SeasonDetailPage(key: ValueKey(state.pathParameters['slug']), slug: state.pathParameters['slug']!)),
      GoRoute(path: '/manage', builder: (_, _) => const ManageSeasonsPage()),
      GoRoute(path: '/manage/venues', builder: (_, _) => const VenuesManagePage()),
      GoRoute(path: '/manage/rental', builder: (_, state) => FeatureGate(module: OptionalModule.booking, child: RentalPage(key: ValueKey(state.uri.toString()), venueId: state.uri.queryParameters['venue'], tab: state.uri.queryParameters['tab']))),
      GoRoute(path: '/manage/:id', builder: (_, state) => ManageSeasonPage(id: state.pathParameters['id']!)),
      GoRoute(path: '/teams', builder: (_, _) => const TeamsPage()),
      GoRoute(path: '/teams/:id', builder: (_, state) => TeamPage(key: ValueKey(state.pathParameters['id']), id: state.pathParameters['id']!)),
      GoRoute(path: '/registrations/:id', builder: (_, state) => RegistrationPage(key: ValueKey(state.pathParameters['id']), id: state.pathParameters['id']!)),
      GoRoute(path: '/registrations/:id/import', builder: (_, state) => RosterImportPage(key: ValueKey(state.pathParameters['id']), registrationId: state.pathParameters['id']!)),
      GoRoute(path: '/manage/:id/registrations', builder: (_, state) => SeasonRegistrationsPage(seasonId: state.pathParameters['id']!)),
      GoRoute(path: '/admin', builder: (_, _) => const AdminGate(child: AdminRolesPage())),
      GoRoute(path: '/admin/audit', builder: (_, _) => const AdminGate(child: AdminAuditPage())),
      GoRoute(path: '/admin/organizer-requests', builder: (_, _) => const AdminGate(child: AdminOrganizerRequestsPage())),
      GoRoute(path: '/lineups/:matchId/:teamId', builder: (_, state) => LineupPage(matchId: state.pathParameters['matchId']!, seasonTeamId: state.pathParameters['teamId']!)),
      GoRoute(path: '/matches/:id/live', builder: (_, state) => LiveMatchPage(key: ValueKey(state.uri.path), matchId: state.pathParameters['id']!)),
      GoRoute(path: '/clubs/:id', builder: (_, state) => ClubPage(key: ValueKey(state.uri.path), teamId: state.pathParameters['id']!)),
      GoRoute(path: '/players/:id', builder: (_, state) => PlayerPage(key: ValueKey(state.uri.path), seasonPlayerId: state.pathParameters['id']!)),
      GoRoute(path: '/matches/:id', builder: (_, state) => PublicMatchPage(key: ValueKey(state.uri.path), matchId: state.pathParameters['id']!)),
      GoRoute(path: '/manage/:id/audit', builder: (_, state) => AuditPage(seasonId: state.pathParameters['id']!)),
      GoRoute(path: '/manage/:id/results', builder: (_, state) => ResultsPage(seasonId: state.pathParameters['id']!)),
      GoRoute(path: '/seasons/:slug/standings', builder: (_, state) => StandingsPage(slug: state.pathParameters['slug']!, tab: state.uri.queryParameters['tab'])),
      GoRoute(path: '/manage/:id/schedule', builder: (_, state) => SchedulePage(seasonId: state.pathParameters['id']!)),
      GoRoute(path: '/manage/:id/draws', builder: (_, state) => DrawPage(seasonId: state.pathParameters['id']!)),
      GoRoute(path: '/manage/:id/content', builder: (_, state) => ManageContentPage(seasonId: state.pathParameters['id']!)),
      GoRoute(path: '/settings/notifications', builder: (_, _) => const NotificationSettingsPage()),
      GoRoute(path: '/venues', builder: (_, state) => FeatureGate(module: OptionalModule.booking, child: VenuesPage(query: state.uri.queryParameters))),
      GoRoute(path: '/venues/:id', builder: (_, state) => FeatureGate(module: OptionalModule.booking, child: VenueDetailPage(key: ValueKey('${state.pathParameters['id']}|${state.uri.queryParameters['date']}|${state.uri.queryParameters['reschedule']}'), venueId: state.pathParameters['id']!, date: state.uri.queryParameters['date'], reschedule: state.uri.queryParameters['reschedule'], pitch: state.uri.queryParameters['pitch']))),
      GoRoute(path: '/bookings', builder: (_, _) => FeatureGate(module: OptionalModule.booking, child: const MyBookingsPage())),
      GoRoute(path: '/bookings/:id', builder: (_, state) => FeatureGate(module: OptionalModule.booking, child: BookingPage(key: ValueKey(state.pathParameters['id']), id: state.pathParameters['id']!))),
      GoRoute(path: '/venue-ops', redirect: (_, _) => '/manage/rental'), // P22.04: merged into "Sân của tôi" → Cho thuê sân
      GoRoute(path: '/friendly', builder: (_, _) => FeatureGate(module: OptionalModule.community, child: const FriendlyPage())),
      GoRoute(path: '/polls', builder: (_, _) => FeatureGate(module: OptionalModule.community, child: const PollsPage())),
      GoRoute(path: '/polls/:id', builder: (_, state) => FeatureGate(module: OptionalModule.community, child: PollPage(key: ValueKey(state.pathParameters['id']), id: state.pathParameters['id']!))),
      GoRoute(path: '/manage/:id/polls/new', builder: (_, state) => FeatureGate(module: OptionalModule.community, child: PollCreatePage(seasonId: state.pathParameters['id']!))),
      GoRoute(path: '/status', builder: (_, _) => const StatusPage()),
    ]),
  ], errorBuilder: (context, _) => Scaffold(body: EmptyState(keeper: true, icon: Icons.search_off, message: 'Không tìm thấy trang',
    action: FilledButton(onPressed: () => context.go('/seasons'), child: const Text('Về trang Khám phá')))));

  @override
  void dispose() { router.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) => Consumer(builder: (context, ref, _) => MaterialApp.router(
    title: 'FootLeague', debugShowCheckedModeBanner: false,
    theme: buildTheme(Brightness.light), darkTheme: buildTheme(Brightness.dark), themeMode: ref.watch(themeModeProvider),
    routerConfig: router,
    onNavigationNotification: _navigationNotification,
  ));

  /// Android 16 (targetSdk 36) predictive back only forwards back to Flutter while the framework claims it. Pages are opened
  /// with go(), so often nothing can pop and the default claim is false (back closed the app). Claim it whenever the current
  /// page has a parent (MainShell's BackButtonListener then goes there); only the home tab lets back leave the app.
  bool _navigationNotification(NavigationNotification notification) {
    final state = WidgetsBinding.instance.lifecycleState;
    if (state == null || state == AppLifecycleState.detached) return true;
    SystemNavigator.setFrameworkHandlesBack(notification.canHandlePop || backTarget(router.routeInformationProvider.value.uri.path) != null);
    return true;
  }
}
