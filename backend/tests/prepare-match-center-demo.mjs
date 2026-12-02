import fs from 'node:fs';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
import {provisionUI} from './match-center-ui-fixtures.mjs';
const manifest=path.join(path.dirname(fileURLToPath(import.meta.url)),'.artifacts/match-center-fixture.json');
if(!fs.existsSync(manifest))throw Error('Run node backend/tests/match-center.mjs first.');
await provisionUI(JSON.parse(fs.readFileSync(manifest,'utf8')),manifest);
console.log('Prepared an unassigned web league and a returned Android draft. Test accounts/IDs: backend/tests/.artifacts/match-center-fixture.json (Git ignored).');
