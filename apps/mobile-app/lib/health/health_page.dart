import '../ui/footleague_ui.dart';
import 'package:flutter/material.dart';
import '../leagues/api.dart';
import '../leagues/pages.dart';

import 'health_result.dart';
import 'health_service.dart';

class HealthPage extends StatefulWidget {
  const HealthPage({
    required this.healthService,
    required this.apiUrl,
    super.key,
  });

  final HealthService healthService;
  final String apiUrl;

  @override
  State<HealthPage> createState() => _HealthPageState();
}

class _HealthPageState extends State<HealthPage> {
  bool _isChecking = true;
  HealthResult? _result;

  @override
  void initState() {
    super.initState();
    _checkConnection();
  }

  Future<void> _checkConnection() async {
    setState(() {
      _isChecking = true;
      _result = null;
    });

    final result = await widget.healthService.check();

    if (!mounted) {
      return;
    }

    setState(() {
      _result = result;
      _isChecking = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final result = _result;
    final isSuccessful = result?.isSuccessful ?? false;
    final statusColor = _isChecking
        ? theme.colorScheme.primary
        : isSuccessful
        ? FlPalette.green
        : theme.colorScheme.error;

    void enter() => Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => LeagueList(LeagueApi(widget.apiUrl))),
    );
    return Scaffold(
      appBar: AppBar(title: const Text('FootLeague')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const FlSection(
              title: 'Mỗi trận đấu. Một hành trình.',
              subtitle: 'Quản lý giải, đồng hành cùng đội bóng của bạn.',
              icon: Icons.sports_soccer,
            ),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          _isChecking
                              ? Icons.sync
                              : isSuccessful
                              ? Icons.check_circle_outline
                              : Icons.error_outline,
                          color: statusColor,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _statusTitle,
                            style: theme.textTheme.titleLarge?.copyWith(
                              color: statusColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(_statusMessage),
                    const SizedBox(height: 20),
                    if (_isChecking)
                      const LinearProgressIndicator()
                    else ...[
                      _StatusRow(
                        label: 'Backend .NET 10',
                        isHealthy: result!.isBackendReachable,
                      ),
                      const SizedBox(height: 10),
                      _StatusRow(
                        label: 'PostgreSQL',
                        isHealthy: result.isDatabaseHealthy,
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: enter,
              icon: const Icon(Icons.emoji_events_outlined),
              label: const Text('Danh sách giải'),
            ),
            if (!_isChecking)
              TextButton.icon(
                onPressed: _checkConnection,
                icon: const Icon(Icons.refresh),
                label: Text(isSuccessful ? 'Kiểm tra lại' : 'Thử lại'),
              ),
            const SizedBox(height: 16),
            ExpansionTile(
              title: const Text('Thông tin kết nối'),
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: SelectableText(widget.apiUrl),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  String get _statusTitle {
    if (_isChecking) {
      return 'Đang kiểm tra';
    }

    return _result!.isSuccessful ? 'Kết nối thành công' : 'Không thể kết nối';
  }

  String get _statusMessage {
    if (_isChecking) {
      return 'Ứng dụng đang kiểm tra backend và cơ sở dữ liệu.';
    }

    return _result!.message;
  }
}

class _StatusRow extends StatelessWidget {
  const _StatusRow({required this.label, required this.isHealthy});

  final String label;
  final bool isHealthy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = isHealthy ? FlPalette.green : theme.colorScheme.error;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          children: [
            Icon(
              isHealthy ? Icons.check_circle_outline : Icons.cancel_outlined,
              color: color,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                style: theme.textTheme.bodyLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Text(
              isHealthy ? 'Sẵn sàng' : 'Có lỗi',
              style: theme.textTheme.labelLarge?.copyWith(color: color),
            ),
          ],
        ),
      ),
    );
  }
}
