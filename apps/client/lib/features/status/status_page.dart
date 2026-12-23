import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../shared/back_override.dart';
import '../../shared/ui/ui.dart';
import 'status_repository.dart';

class StatusPage extends ConsumerWidget {
  const StatusPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(statusProvider);
    final ready = status.value?.status == 'ready' && !status.hasError;
    return Scaffold(appBar: PageBar(maxWidth: 820, title: const Text('Trạng thái hệ thống'), leading: BackButton(onPressed: () => goBack(context, '/seasons'))), body: PageBody(maxWidth: 820, children: [
      BannerCard(closed: !ready, title: 'FootLeague', subtitle: 'Máy chủ và cơ sở dữ liệu có đang hoạt động hay không.',
        crest: Container(padding: const EdgeInsets.all(14), decoration: BoxDecoration(color: Colors.white.withValues(alpha: .16), shape: BoxShape.circle), child: Icon(status.isLoading ? Icons.hourglass_top : ready ? Icons.cloud_done_outlined : Icons.cloud_off_outlined, color: Colors.white, size: 32)),
        below: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Semantics(liveRegion: true, child: status.when(
            loading: () => const Row(children: [SizedBox(width: 24, height: 24, child: CircularProgressIndicator()), SizedBox(width: Space.md), Flexible(child: Text('Đang kiểm tra kết nối…'))]),
            error: (_, _) => _line(context, false, 'Chưa kết nối được hệ thống. Vui lòng thử lại.', const Key('connection-error')),
            data: (data) => _line(context, data.status == 'ready', data.status == 'ready' ? 'Hệ thống sẵn sàng' : 'Hệ thống tạm thời chưa sẵn sàng', const Key('connection-status')),
          )),
          const SizedBox(height: Space.lg),
          FilledButton.icon(onPressed: status.isLoading ? null : () => ref.invalidate(statusProvider), icon: const Icon(Icons.refresh), label: const Text('Kiểm tra lại'), style: FilledButton.styleFrom(minimumSize: const Size(48, 48))),
        ])),
    ]));
  }

  Widget _line(BuildContext context, bool ok, String text, Key key) => Row(children: [
    Icon(ok ? Icons.check_circle : Icons.error_outline, color: ok ? AppColors.success : Theme.of(context).colorScheme.error), const SizedBox(width: Space.sm),
    Flexible(child: Text(text, key: key, style: Theme.of(context).textTheme.titleMedium)),
  ]);
}
