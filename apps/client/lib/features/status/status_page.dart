import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../shared/app_frame.dart';
import 'status_repository.dart';

class StatusPage extends ConsumerWidget {
  const StatusPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(statusProvider);
    return AppFrame(child: Card(child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Chào mừng đến FootLeague', style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 12),
        const Text('Nền tảng quản lý giải bóng đá. Trang này cho biết máy chủ có đang hoạt động hay không.'),
        const SizedBox(height: 24),
        Semantics(liveRegion: true, child: status.when(
          loading: () => const Row(children: [SizedBox(width: 24, height: 24, child: CircularProgressIndicator()), SizedBox(width: 12), Text('Đang kiểm tra kết nối…')]),
          error: (_, _) => const Text('Chưa kết nối được hệ thống. Vui lòng thử lại.', key: Key('connection-error')),
          data: (data) => Text(data.status == 'ready' ? 'Hệ thống sẵn sàng' : 'Hệ thống tạm thời chưa sẵn sàng', key: const Key('connection-status')),
        )),
        const SizedBox(height: 20),
        FilledButton.icon(
          onPressed: status.isLoading ? null : () => ref.invalidate(statusProvider),
          icon: const Icon(Icons.refresh),
          label: const Text('Kiểm tra lại'),
          style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
        ),
      ]),
    )));
  }
}
