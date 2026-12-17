"""Generate the small P01 response DTOs from OpenAPI; reject unsupported schemas."""
import json
from pathlib import Path
import sys

root = Path(__file__).resolve().parents[1]
schemas = json.loads((root/'packages/contracts/openapi.json').read_text())['components']['schemas']
# This generator owns health_dto.dart only; business DTOs belong to their stages.
schemas = {name: schema for name, schema in schemas.items() if name != 'ApiErrorDto'}
lines = ['// Generated from packages/contracts/openapi.json. Do not edit.', '',
         'String _enumValue(Map<String, dynamic> json, String key, List<String> values) {',
         '  final value = json[key];',
         "  if (value is! String || !values.contains(value)) { throw FormatException('Invalid $key'); }",
         '  return value;', '}', '']
for name,schema in schemas.items():
    assert schema['type'] == 'object'
    props = schema['properties']
    assert set(schema['required']) == set(props)
    lines.extend([f'class {name} {{', f'  const {name}({{{", ".join("required this."+key for key in props)}}});'])
    for key,value in props.items():
        kind = value['$ref'].split('/')[-1] if '$ref' in value else 'String'
        lines.append(f'  final {kind} {key};')
    lines.append(f'  factory {name}.fromJson(Map<String, dynamic> json) => {name}(')
    for key,value in props.items():
        if '$ref' in value:
            expr=f"{value['$ref'].split('/')[-1]}.fromJson(json['{key}'] as Map<String, dynamic>)"
        else:
            assert value['type']=='string' and 'enum' in value
            expr=f"_enumValue(json, '{key}', {json.dumps(value['enum'])})"
        lines.append(f'    {key}: {expr},')
    lines.extend(['  );','}',''])
target=root/'apps/client/lib/core/contracts/health_dto.dart'
value='\n'.join(lines)
if '--check' in sys.argv:
    assert target.read_text(encoding='utf-8')==value, 'Dart contract drift: regenerate DTOs'
    print(f'PASS Dart DTOs match {len(schemas)} OpenAPI schemas')
else:
    target.parent.mkdir(parents=True,exist_ok=True)
    target.write_text(value,encoding='utf-8')
    print(f'Generated {len(schemas)} Dart DTOs')
