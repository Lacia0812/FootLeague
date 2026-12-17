import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/feature_flags.dart';
import 'page_bar.dart';
import 'states.dart';

enum OptionalModule { booking, community }

/// Route guard for optional modules (BOOKING_ENABLED / COMMUNITY_ENABLED). A deep link to a switched-off module shows a clear
/// "chưa khả dụng" page instead of a generic error; the server still enforces the flag (404) on every call.
class FeatureGate extends ConsumerWidget {
  const FeatureGate({super.key, required this.module, required this.child});
  final OptionalModule module; final Widget child;
  static const _names = {OptionalModule.booking: 'Đặt sân', OptionalModule.community: 'Giao hữu và bình chọn'};
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final flags = ref.watch(featureFlagsProvider);
    final name = _names[module]!;
    Widget page(Widget body) => Scaffold(appBar: PageBar(title: Text(name), leading: BackButton(onPressed: () => context.go('/dashboard'))), body: body);
    return flags.when(
      loading: () => page(const Center(child: CircularProgressIndicator())),
      error: (_, _) => page(ErrorState(message: 'Không kiểm tra được tính năng $name. Kiểm tra kết nối và thử lại.', onRetry: () => ref.invalidate(featureFlagsProvider))),
      data: (f) {
        final state = module == OptionalModule.booking ? f.bookingState : f.communityState;
        if (state == true) return child;
        if (state == null) return page(ErrorState(message: 'Không kiểm tra được tính năng $name. Kiểm tra kết nối và thử lại.', onRetry: () => ref.invalidate(featureFlagsProvider)));
        return page(EmptyState(icon: Icons.block_outlined, message: 'Tính năng $name chưa khả dụng trên hệ thống này.',
          action: FilledButton.tonal(onPressed: () => context.go('/dashboard'), child: const Text('Về trang Tài khoản'))));
      },
    );
  }
}
