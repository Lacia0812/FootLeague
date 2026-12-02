import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../leagues/api.dart';
import '../leagues/pages.dart';
import '../leagues/registrations.dart';
import '../leagues/score_presentation.dart';
import '../leagues/match_center.dart';
import '../health/health_page.dart';
import '../health/health_service.dart';
import '../ui/footleague_ui.dart';
import '../ui/sports_widgets.dart';

int latestFirst(Json a, Json b) {
  final time = (b['resultUpdatedAt'] ?? '').toString().compareTo(
    (a['resultUpdatedAt'] ?? '').toString(),
  );
  return time != 0 ? time : (b['round'] as int).compareTo(a['round'] as int);
}

String gameTime(dynamic value) {
  final d = DateTime.tryParse(
    value?.toString() ?? '',
  )?.toUtc().add(const Duration(hours: 7));
  if (d == null) return 'Chờ xếp giờ';
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(d.day)}/${two(d.month)} · ${two(d.hour)}:${two(d.minute)} (giờ Việt Nam)';
}

String leagueDate(dynamic value) {
  final date = DateTime.tryParse(value?.toString() ?? '');
  if (date == null) return 'Chưa xác định';
  return '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';
}

String matchRound(Json game) =>
    '${game['group'] ?? 'Vòng ${game['round']}'}\nLượt ${game['leg']}';

String matchDetail(Json game) {
  final score = game['score'] as Json?;
  if (score == null) {
    return '${gameTime(game['startsAt'])} · ${game['venue'] ?? 'Chưa xếp sân'}';
  }
  return [
    score['extraHome'] != null ? scoreLabel(score) : 'Đã kết thúc',
    if (scoreDetails(score).isNotEmpty) scoreDetails(score),
    if (aggregateLabel(game).isNotEmpty) aggregateLabel(game),
  ].join(' · ');
}

String publicStatus(dynamic s) => switch (s) {
  'ONGOING' => 'Đang diễn ra',
  'FINISHED' => 'Đã kết thúc',
  _ => 'Sắp khởi tranh',
};

class PlatformShell extends StatefulWidget {
  const PlatformShell(this.api, this.health, {super.key});
  final LeagueApi api;
  final HealthService health;
  @override
  State<PlatformShell> createState() => _PlatformShellState();
}

class _PlatformShellState extends State<PlatformShell> {
  int index = 0;
  String search = '';
  late Future<dynamic> data = load();
  Future<dynamic> load() async {
    widget.api.token = await const FlutterSecureStorage().read(
      key: 'session_${widget.api.baseUrl}',
    );
    final public = (await widget.api.request('/public/competitions') as List)
        .cast<Json>();
    if (widget.api.token == null) return public;
    try {
      final visible = (await widget.api.request('/competitions') as List)
          .cast<Json>();
      final ids = visible.map((l) => l['id']).toSet();
      return [
        for (final l in visible)
          {
            ...(public.where((p) => p['id'] == l['id']).firstOrNull ??
                {
                  ...l,
                  'privateOnly': true,
                  'status': 'PRIVATE',
                  'matches': <Json>[],
                }),
            'member': true,
          },
        for (final l in public)
          if (!ids.contains(l['id'])) l,
      ];
    } on ApiError catch (e) {
      if (e.status != 401) rethrow;
      widget.api.token = null;
      await const FlutterSecureStorage().delete(
        key: 'session_${widget.api.baseUrl}',
      );
      return public;
    }
  }

  void reload() => setState(() {
    data = load();
  });
  void league(Json l) => Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => l['privateOnly'] == true
          ? LeagueDetail(widget.api, l['id'])
          : PublicLeaguePage(widget.api, l['id']),
    ),
  );
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('FootLeague'),
      actions: [
        IconButton(
          tooltip: 'Tải lại',
          onPressed: reload,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    bottomNavigationBar: NavigationBar(
      selectedIndex: index,
      onDestinationSelected: (v) {
        final accountChanged = index == 3 && v != 3;
        setState(() => index = v);
        if (accountChanged) reload();
      },
      destinations: const [
        NavigationDestination(
          icon: Icon(Icons.home_outlined),
          selectedIcon: Icon(Icons.home),
          label: 'Trang chủ',
        ),
        NavigationDestination(
          icon: Icon(Icons.emoji_events_outlined),
          label: 'Giải đấu',
        ),
        NavigationDestination(
          icon: Icon(Icons.sports_soccer),
          label: 'Trận đấu',
        ),
        NavigationDestination(
          icon: Icon(Icons.person_outline),
          label: 'Tài khoản',
        ),
      ],
    ),
    body: index == 3
        ? PlatformAccount(widget.api, widget.health)
        : FutureBuilder(
            future: data,
            builder: (context, s) {
              if (s.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (s.hasError) return RetryPanel(s.error.toString(), reload);
              final leagues = (s.data as List).cast<Json>();
              final filtered = leagues
                  .where(
                    (l) => (l['name'] as String).toLowerCase().contains(
                      search.toLowerCase(),
                    ),
                  )
                  .toList();
              final games = filtered
                  .expand((l) => (l['matches'] as List).cast<Json>())
                  .toList();
              final myIds = filtered
                  .where((l) => l['member'] == true)
                  .map((l) => l['id'])
                  .toSet();
              final upcoming =
                  games
                      .where(
                        (m) =>
                            m['score'] == null &&
                            m['startsAt'] != null &&
                            DateTime.parse(
                              m['startsAt'],
                            ).isAfter(DateTime.now()),
                      )
                      .toList()
                    ..sort((a, b) {
                      final priority =
                          (myIds.contains(b['competitionId']) ? 1 : 0) -
                          (myIds.contains(a['competitionId']) ? 1 : 0);
                      return priority != 0
                          ? priority
                          : (a['startsAt'] as String).compareTo(b['startsAt']);
                    });
              final results = games.where((m) => m['score'] != null).toList()
                ..sort(latestFirst);
              final featured =
                  filtered
                      .where(
                        (l) => l['member'] == true && l['privateOnly'] != true,
                      )
                      .firstOrNull ??
                  filtered.firstOrNull;
              return RefreshIndicator(
                onRefresh: () async {
                  reload();
                  try {
                    await data;
                  } catch (_) {}
                },
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    if (index != 2) ...[
                      if (index == 0 && featured != null)
                        FlHero(
                          title: featured['name'],
                          eyebrow: formatLabel(
                            featured['formatCode'],
                          ).toUpperCase(),
                          subtitle: featured['privateOnly'] == true
                              ? 'Giải của bạn · Xem lịch và công cụ theo quyền'
                              : '${publicStatus(featured['status'])} · ${featured['teamCount']} đội · ${(featured['matches'] as List).length} trận',
                          onAction: () => league(featured),
                        )
                      else
                        const FlHero(
                          title: 'Sân cỏ của chúng ta',
                          subtitle: 'Tìm giải của bạn. Theo dõi từng trận đấu.',
                        ),
                      TextField(
                        decoration: const InputDecoration(
                          labelText: 'Tìm giải',
                          hintText: 'Nhập tên giải đấu…',
                          prefixIcon: Icon(Icons.search),
                        ),
                        textInputAction: TextInputAction.search,
                        onSubmitted: (_) => FocusScope.of(context).unfocus(),
                        onChanged: (v) => setState(() => search = v),
                      ),
                      const SizedBox(height: 20),
                      if (index == 0) ...[
                        FlSectionHeading(
                          'Lịch sắp tới',
                          action: 'Xem lịch',
                          onAction: () => setState(() => index = 2),
                        ),
                        for (final m in upcoming.take(2))
                          PublicGameTile(widget.api, m),
                        if (upcoming.isEmpty)
                          const FlNotice('Chưa có trận sắp đá đã xếp giờ.'),
                      ],
                      FlSectionHeading(
                        widget.api.token != null
                            ? 'Giải của bạn & cộng đồng'
                            : 'Giải đã công bố',
                        action: index == 0 ? 'Tất cả' : null,
                        onAction: () => setState(() => index = 1),
                      ),
                      for (final l
                          in index == 0 && search.isEmpty
                              ? filtered.take(3)
                              : filtered)
                        Card(
                          child: ListTile(
                            leading: const FlTeamMark(name: 'FL'),
                            title: Text(
                              l['name'],
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            subtitle: Text(
                              l['privateOnly'] == true
                                  ? 'Chưa công bố · Bạn có quyền quản lý/xem\n${formatLabel(l['formatCode'])}'
                                  : '${publicStatus(l['status'])} · ${l['teamCount']} đội\n${formatLabel(l['formatCode'])}',
                            ),
                            isThreeLine: true,
                            trailing: const Icon(Icons.arrow_forward),
                            onTap: () => league(l),
                          ),
                        ),
                      if (filtered.isEmpty)
                        const FlNotice('Chưa có giải đã công bố phù hợp.'),
                    ],
                    if (index == 0) ...[
                      const SizedBox(height: 20),
                      Text(
                        'Kết quả gần nhất',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      for (final m in results.take(3))
                        PublicGameTile(widget.api, m),
                      if (results.isEmpty)
                        const FlNotice('Chưa có kết quả được công bố.'),
                    ],
                    if (index == 2) ...[
                      Text(
                        'Lịch & kết quả',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      for (final m in games) PublicGameTile(widget.api, m),
                      if (games.isEmpty)
                        const FlNotice('Chưa có lịch được công bố.'),
                    ],
                  ],
                ),
              );
            },
          ),
  );
}

class PublicGameTile extends StatelessWidget {
  const PublicGameTile(this.api, this.game, {this.linked = true, super.key});
  final LeagueApi api;
  final Json game;
  final bool linked;
  @override
  Widget build(BuildContext context) {
    final score = game['score'] as Json?;
    return FlMatchCard(
      home: game['homeName'],
      away: game['awayName'],
      round: matchRound(game),
      detail: matchDetail(game),
      competition: linked ? game['competitionName'] : null,
      homeScore: score == null ? null : homeGoals(score),
      awayScore: score == null ? null : awayGoals(score),
      onTap: linked
          ? () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => PublicGamePage(api, game)),
            )
          : null,
    );
  }
}

class PublicGamePage extends StatefulWidget {
  const PublicGamePage(this.api, this.game, {super.key});
  final LeagueApi api;
  final Json game;
  @override
  State<PublicGamePage> createState() => _PublicGamePageState();
}

class _PublicGamePageState extends State<PublicGamePage> {
  late Future<dynamic> data = widget.api.request(
    '/public/matches/${widget.game['id']}',
  );
  void reload() => setState(() {
    data = widget.api.request('/public/matches/${widget.game['id']}');
  });
  void openLeague(Json game, int tab) => Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) =>
          PublicLeaguePage(widget.api, game['competitionId'], initialTab: tab),
    ),
  );
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Chi tiết trận đấu'),
      actions: [
        IconButton(
          tooltip: 'Tải lại',
          onPressed: reload,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: FutureBuilder(
      future: data,
      builder: (context, s) {
        if (s.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (s.hasError) return RetryPanel(s.error.toString(), reload);
        final game = s.data as Json;
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            FlHero(
              title: game['competitionName'],
              subtitle: 'Chi tiết trận đấu',
              eyebrow: game['score'] == null ? 'CHỜ THI ĐẤU' : 'KẾT QUẢ',
            ),
            PublicGameTile(widget.api, game, linked: false),
            MatchCenterShortcut(
              widget.api,
              game['competitionId'],
              game['id'],
              onReturn: reload,
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: () => openLeague(game, 3),
              icon: const Icon(Icons.account_tree_outlined),
              label: const Text('Bảng xếp hạng / Nhánh đấu'),
            ),
            OutlinedButton(
              onPressed: () => openLeague(game, 1),
              child: const Text('Xem lịch & kết quả của giải'),
            ),
          ],
        );
      },
    ),
  );
}

class PublicLeaguePage extends StatefulWidget {
  const PublicLeaguePage(this.api, this.id, {this.initialTab = 0, super.key});
  final int initialTab;
  final LeagueApi api;
  final String id;
  @override
  State<PublicLeaguePage> createState() => _PublicLeaguePageState();
}

class _PublicLeaguePageState extends State<PublicLeaguePage> {
  late int tab = widget.initialTab;
  late Future<dynamic> data = load();
  Json? me;
  Future<dynamic> load() async {
    try {
      if (widget.api.token != null) {
        me = await widget.api.request('/me') as Json;
      }
    } on ApiError {
      me = null;
    }
    return widget.api.request('/public/competitions/${widget.id}');
  }

  void reload() => setState(() {
    data = load();
  });
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Trang giải'),
      actions: [
        IconButton(
          tooltip: 'Tải lại',
          onPressed: reload,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: FutureBuilder(
      future: data,
      builder: (context, s) {
        if (s.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (s.hasError) return RetryPanel(s.error.toString(), reload);
        final l = s.data as Json;
        final games = (l['matches'] as List).cast<Json>();
        final teams = (l['teams'] as List).cast<Json>();
        final roles = (me?['roles'] as List? ?? [])
            .where((r) => r['competitionId'] == widget.id)
            .map((r) => r['roleCode'])
            .toList();
        final cup = l['formatCode'] != 'DOUBLE_ROUND_ROBIN';
        String name(dynamic id) =>
            teams
                .where((t) => t['id'] == id)
                .map((t) => t['name'] as String)
                .firstOrNull ??
            'Chờ đội / Miễn đấu';
        final next = games.where((m) => m['score'] == null).toList()
          ..sort(
            (a, b) => (a['startsAt'] ?? 'z').compareTo(b['startsAt'] ?? 'z'),
          );
        final recent = games.where((m) => m['score'] != null).toList()
          ..sort(latestFirst);
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            FlHero(
              title: l['name'],
              eyebrow: publicStatus(l['status']).toUpperCase(),
              subtitle:
                  '${formatLabel(l['formatCode'])} · ${l['teamCount']} đội\n${leagueDate(l['startsOn'])} — ${leagueDate(l['endsOn'])}',
            ),
            if (roles.contains('ORGANIZER'))
              FilledButton(
                onPressed: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => LeagueDetail(widget.api, widget.id),
                    ),
                  );
                  reload();
                },
                child: const Text('Quản lý giải'),
              ),
            if (roles.contains('TEAM_MANAGER'))
              OutlinedButton(
                onPressed: () async {
                  final detail =
                      await widget.api.request('/competitions/${widget.id}')
                          as Json;
                  if (!context.mounted) return;
                  await Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => RegistrationPage(
                        widget.api,
                        '/competitions/${widget.id}/teams',
                        canRegister: true,
                        maximum: detail['rules']['maxPlayersPerTeam'],
                      ),
                    ),
                  );
                },
                child: const Text('Đội của tôi'),
              ),
            Wrap(
              spacing: 6,
              runSpacing: 0,
              children: [
                for (final e in [
                  'Tổng quan',
                  'Lịch & kết quả',
                  'Đội tham dự',
                  cup
                      ? (l['groups'] as List).isEmpty
                            ? 'Nhánh đấu'
                            : 'Bảng đấu'
                      : 'Bảng xếp hạng',
                ].indexed)
                  Padding(
                    padding: const EdgeInsets.only(right: 8, top: 4, bottom: 4),
                    child: ChoiceChip(
                      label: Text(e.$2),
                      selected: tab == e.$1,
                      onSelected: (_) => setState(() => tab = e.$1),
                    ),
                  ),
              ],
            ),
            if (tab == 0) ...[
              Text(
                'Trận kế tiếp',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              if (next.isNotEmpty)
                PublicGameTile(widget.api, next.first)
              else
                const FlNotice('Không còn trận chờ thi đấu.'),
              Text(
                'Kết quả gần nhất',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              for (final m in recent.take(2)) PublicGameTile(widget.api, m),
              if (recent.isEmpty) const FlNotice('Chưa có kết quả.'),
            ],
            if (tab == 1) ...[
              if (games.isEmpty) const FlNotice('Chưa có lịch thi đấu.'),
              for (final entry in games.indexed) ...[
                if (entry.$1 == 0 ||
                    games[entry.$1 - 1]['round'] != entry.$2['round'] ||
                    games[entry.$1 - 1]['leg'] != entry.$2['leg'])
                  Padding(
                    padding: const EdgeInsets.only(top: 16, bottom: 6),
                    child: Text(
                      'Lượt ${entry.$2['leg']} · Vòng ${entry.$2['round']}',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                PublicGameTile(widget.api, entry.$2),
              ],
            ],
            if (tab == 2)
              if (teams.isEmpty) const FlNotice('Chưa có đội tham dự.'),
            if (tab == 2)
              for (final t in teams)
                Card(
                  child: ListTile(
                    leading: FlTeamMark(name: t['name']),
                    title: Text(t['name']),
                  ),
                ),
            if (tab == 3 || tab == 0) ...[
              if (tab == 3 &&
                  (l['standings'] as List).isEmpty &&
                  (l['groups'] as List).isEmpty &&
                  (l['bracket'] as List).isEmpty)
                const FlNotice(
                  'Chưa có bảng xếp hạng hoặc nhánh đấu. Hãy xem lại khi lịch được tạo.',
                ),
              if ((l['standings'] as List).isNotEmpty) ...[
                Text(
                  'Bảng xếp hạng',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                PublicTable(l['standings'] as List),
              ],
              for (final g in l['groups']) ...[
                Text(g['name'], style: Theme.of(context).textTheme.titleLarge),
                PublicTable(g['rows'] as List),
              ],
              if (l['champion'] != null)
                FlSection(
                  title: 'Vô địch: ${name(l['champion'])}',
                  subtitle: 'Nhà vô địch của giải',
                  icon: Icons.emoji_events,
                ),
              for (final n in l['bracket'])
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Vòng ${n['round']} · ${n['homeSource']} / ${n['awaySource']}',
                          style: Theme.of(context).textTheme.labelLarge,
                        ),
                        const SizedBox(height: 8),
                        Text('${name(n['home'])} — ${name(n['away'])}'),
                        if (n['winner'] != null)
                          Text(
                            'Đi tiếp: ${name(n['winner'])}',
                            style: const TextStyle(color: FlPalette.green),
                          ),
                      ],
                    ),
                  ),
                ),
            ],
          ],
        );
      },
    ),
  );
}

class PublicTable extends StatelessWidget {
  const PublicTable(this.rows, {super.key});
  final List rows;
  @override
  Widget build(BuildContext context) => FlScoreTable(rows.cast<Json>());
}

class PlatformAccount extends StatefulWidget {
  const PlatformAccount(this.api, this.health, {super.key});
  final LeagueApi api;
  final HealthService health;
  @override
  State<PlatformAccount> createState() => _PlatformAccountState();
}

class _PlatformAccountState extends State<PlatformAccount> {
  final storage = const FlutterSecureStorage();
  late Future<dynamic> me = load();
  Future<dynamic> load() async {
    widget.api.token = await storage.read(key: 'session_${widget.api.baseUrl}');
    if (widget.api.token == null) return null;
    try {
      return await widget.api.request('/me');
    } on ApiError catch (e) {
      if (e.status != 401) rethrow;
      await storage.delete(key: 'session_${widget.api.baseUrl}');
      widget.api.token = null;
      return null;
    }
  }

  void reload() => setState(() {
    me = load();
  });
  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: me,
    builder: (context, s) {
      if (s.connectionState != ConnectionState.done) {
        return const Center(child: CircularProgressIndicator());
      }
      if (s.hasError) return RetryPanel(s.error.toString(), reload);
      if (s.data == null) {
        return LoginForm(widget.api, () async {
          await storage.write(
            key: 'session_${widget.api.baseUrl}',
            value: widget.api.token,
          );
          reload();
        });
      }
      final user = s.data as Json;
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          FlSection(
            title: user['displayName'],
            subtitle: user['email'],
            icon: Icons.person_outline,
          ),
          if ((user['roles'] as List).any((r) => r['roleCode'] == 'REFEREE'))
            AssignedMatches(widget.api),
          FilledButton(
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => LeagueList(widget.api)),
            ),
            child: const Text('Quản lý giải / Đội của tôi'),
          ),
          if ((user['roles'] as List).any(
            (r) => r['roleCode'] == 'TEAM_MANAGER',
          )) ...[
            Text('Đội của tôi', style: Theme.of(context).textTheme.titleLarge),
            for (final r in (user['roles'] as List).where(
              (r) => r['roleCode'] == 'TEAM_MANAGER',
            ))
              FutureBuilder(
                future: widget.api.request(
                  '/competitions/${r['competitionId']}',
                ),
                builder: (context, d) {
                  if (!d.hasData) return const SizedBox();
                  final league = d.data as Json;
                  return Card(
                    child: ListTile(
                      title: Text(league['name']),
                      subtitle: const Text('Hồ sơ, cầu thủ & trạng thái duyệt'),
                      trailing: const Icon(Icons.arrow_forward),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => RegistrationPage(
                            widget.api,
                            '/competitions/${r['competitionId']}/teams',
                            canRegister: true,
                            maximum: league['rules']['maxPlayersPerTeam'],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
          ],
          OutlinedButton(
            onPressed: () async {
              await storage.delete(key: 'session_${widget.api.baseUrl}');
              widget.api.token = null;
              reload();
            },
            child: const Text('Đổi tài khoản'),
          ),
          ListTile(
            leading: const Icon(Icons.settings_outlined),
            title: const Text('Kỹ thuật · Kết nối hệ thống'),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => HealthPage(
                  healthService: widget.health,
                  apiUrl: widget.api.baseUrl,
                ),
              ),
            ),
          ),
        ],
      );
    },
  );
}
