class HealthResult {
  const HealthResult({
    required this.isSuccessful,
    required this.isBackendReachable,
    required this.isDatabaseHealthy,
    required this.message,
  });

  const HealthResult.success()
    : isSuccessful = true,
      isBackendReachable = true,
      isDatabaseHealthy = true,
      message = 'Ứng dụng đã kết nối được đến backend và PostgreSQL.';

  final bool isSuccessful;
  final bool isBackendReachable;
  final bool isDatabaseHealthy;
  final String message;
}
