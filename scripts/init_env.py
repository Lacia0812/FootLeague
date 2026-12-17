"""Generate local-only credentials without printing them or replacing user config."""
from pathlib import Path
import secrets

root = Path(__file__).resolve().parents[1]
target = root/'.env'
if target.exists():
    print('.env already exists; preserved')
else:
    value = (root/'.env.example').read_text(encoding='utf-8')
    target.write_text(value.replace('REPLACE_WITH_RANDOM_LOCAL_VALUE', secrets.token_hex(24)), encoding='utf-8')
    print('Created ignored .env with random local credentials')
value = target.read_text(encoding='utf-8')
if 'AUTH_MAIL_KEY=' not in value:
    with target.open('a', encoding='utf-8') as stream:
        stream.write('\nAUTH_MAIL_KEY=' + secrets.token_hex(32) + '\nAUTH_WEB_URL=http://localhost:18080\n')
    print('Added private auth mail key; existing values preserved')
