// Generated from packages/contracts/openapi.json. Do not edit.

String _enumValue(Map<String, dynamic> json, String key, List<String> values) {
  final value = json[key];
  if (value is! String || !values.contains(value)) { throw FormatException('Invalid $key'); }
  return value;
}

class HealthDto {
  const HealthDto({required this.status, required this.service});
  final String status;
  final String service;
  factory HealthDto.fromJson(Map<String, dynamic> json) => HealthDto(
    status: _enumValue(json, 'status', ["ok"]),
    service: _enumValue(json, 'service', ["footleague-api"]),
  );
}

class DependencyDto {
  const DependencyDto({required this.postgres, required this.redis});
  final String postgres;
  final String redis;
  factory DependencyDto.fromJson(Map<String, dynamic> json) => DependencyDto(
    postgres: _enumValue(json, 'postgres', ["up", "down"]),
    redis: _enumValue(json, 'redis', ["up", "down"]),
  );
}

class ReadinessDto {
  const ReadinessDto({required this.status, required this.dependencies});
  final String status;
  final DependencyDto dependencies;
  factory ReadinessDto.fromJson(Map<String, dynamic> json) => ReadinessDto(
    status: _enumValue(json, 'status', ["ready", "not_ready"]),
    dependencies: DependencyDto.fromJson(json['dependencies'] as Map<String, dynamic>),
  );
}
