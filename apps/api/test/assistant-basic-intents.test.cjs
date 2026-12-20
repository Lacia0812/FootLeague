const test = require('node:test');
const assert = require('node:assert/strict');
const { BasicEngine, intentOf } = require('../dist/assistant/basic.js');
const { dedupe } = require('../dist/assistant/types.js');
const { guideFor } = require('../dist/assistant/rules-kb.js');
const { fold } = require('../dist/seasons/rules.js');

const context = { seasonSlug: 'mua-thu' };
const teams = [{ name: 'Arsenal', teamId: 'a' }, { name: 'Aston Villa', teamId: 'b' }];
const rows = teams.map(({ name, teamId }, i) => ({
  team: name, teamId, rank: i + 1, points: 41 - i * 3, played: 16, goalDifference: i ? -2 : 12,
}));

function ask(question, overrides = {}, ctx = context) {
  const tools = {
    publicSeasons: async () => [],
    teams: async () => teams,
    async run(_, name, input) {
      const reply = (kind, data, route = '/seasons/mua-thu') => ({
        data, sources: [{ kind, route, label: name }], links: [{ route, label: name }],
      });
      switch (name) {
        case 'season_info': return reply('SEASON', { ...context, name: 'Mùa thu', format: 'vòng tròn', teamCount: 20, ...overrides.season });
        case 'standings': return reply('STANDINGS', { rows: overrides.rows ?? rows });
        case 'list_matches':
          assert.equal(input.team, 'a');
          assert.equal(input.status, 'upcoming');
          return reply('SCHEDULE', { schedulePublished: true, totalMatching: 7, ...overrides.schedule });
        case 'team_form': return reply('FIXTURES', input.teamId === 'a' ? { count: 3, wins: 2, draws: 1, losses: 0 } : { count: 0 });
        case 'rules_lookup': return reply('RULES', { found: false });
        case 'app_guide': {
          const guide = guideFor(fold(input.query));
          return reply('GUIDE', { found: true, ...guide }, guide.route);
        }
        default: assert.fail(name);
      }
    },
  };
  return new BasicEngine(tools, {}).answer(question, ctx, {});
}

const race = 'Giải này có bao nhiêu đội và ai có khả năng vô địch?';
test('count comes from season, title race uses published table and schedule', async () => {
  const d = await ask(race);
  assert.match(d.text, /20 đội/);
  assert.match(d.text, /chưa thể dự đoán chắc/i);
  assert.match(d.text, /Arsenal.*41 điểm.*Aston Villa 3 điểm/);
  assert.match(d.text, /còn 7 trận/);
  assert.doesNotMatch(d.text, /%/);
  assert.deepEqual(d.sources.map(s => s.kind), ['SEASON', 'STANDINGS', 'SCHEDULE']);
  assert.match((await ask('Giai co may doi?', { season: { teamCount: 0 } })).text, /có 0 đội/);
});

test('equal points and compound standings questions', async () => {
  const d = await ask(race, { rows: [rows[0], { ...rows[1], points: 41 }] });
  assert.match(d.text, /bằng điểm với Aston Villa/);
  const table = await ask('Có bao nhiêu đội và ai dẫn đầu?');
  assert.match(table.text, /20 đội.*\nArsenal đang dẫn đầu/);
});

const tableRows = [...rows, { team: 'Chelsea', teamId: 'c', rank: 3, points: 30, played: 16, goalDifference: -4 }];
test('leader, bottom and named rank only answer the requested position', async () => {
  const data = { rows: tableRows };
  const leader = await ask('Đội nào đang dẫn đầu?', data);
  assert.equal(leader.text, 'Arsenal đang dẫn đầu Mùa thu với 41 điểm sau 16 trận, hơn đội nhì Aston Villa 3 điểm.');
  assert.doesNotMatch(leader.text, /Chelsea|\n/);
  assert.ok(leader.sources.some(s => s.kind === 'STANDINGS'));
  assert.equal((await ask('Ai bét bảng?', data)).text, 'Chelsea đang đứng cuối bảng Mùa thu với 30 điểm sau 16 trận.');
  for (const q of ['Arsenal hạng mấy?', 'Arsenal đứng thứ mấy?']) {
    assert.equal((await ask(q, data)).text, 'Arsenal xếp hạng 1 với 41 điểm sau 16 trận.');
  }
});

test('explicit standings requests still show the table', async () => {
  for (const q of ['Bảng xếp hạng', 'Top 3 đội dẫn đầu', 'Top 10', 'BXH', 'Cả bảng', 'Danh sách']) {
    assert.match((await ask(q, { rows: tableRows })).text, /BXH chính thức.*\n1\. Arsenal.*\n2\. Aston Villa.*\n3\. Chelsea/);
  }
});

test('leader uses published ranks for ties and needs counted matches', async () => {
  const tied = { ...rows[1], points: 41 };
  assert.match((await ask('Top 1?', { rows: [rows[0], tied] })).text, /bằng điểm với Aston Villa nhưng xếp trên/);
  const shared = await ask('Ai nhất?', { rows: [rows[0], { ...tied, rank: 1, played: 17 }] });
  assert.equal(shared.text, 'Arsenal, Aston Villa đang đồng dẫn đầu Mùa thu với 41 điểm.');
  assert.equal(intentOf(fold('Tỷ số 1-0?'), true), 'result');
  for (const empty of [[], rows.map(r => ({ ...r, played: 0 }))]) {
    assert.match((await ask('Đội nào đầu bảng?', { rows: empty })).text, /chưa có trận nào được tính/);
  }
});

test('no invented totals or title odds when data is missing', async () => {
  const d = await ask(race, { rows: [] });
  assert.match(d.text, /20 đội/);
  assert.doesNotMatch(d.text, /Arsenal|còn \d+ trận/);
  assert.doesNotMatch((await ask(race, { schedule: { schedulePublished: false } })).text, /còn 7 trận/);
  assert.match((await ask('Ai sẽ vô địch, xác suất bao nhiêu?')).text, /không tự đưa ra xác suất/);
});

test('two named teams get official stats and actual form sample sizes', async () => {
  const d = await ask('So sánh Arsenal với Aston Villa');
  assert.equal(d.status, 'ANSWERED');
  assert.match(d.text, /Arsenal.*hạng 1.*41 điểm.*\+12.*3 trận.*2 thắng, 1 hòa, 0 thua/);
  assert.match(d.text, /Aston Villa.*hạng 2.*38 điểm.*-2.*chưa có dữ liệu/);
  assert.deepEqual(d.sources.map(s => s.kind), ['SEASON', 'STANDINGS', 'FIXTURES', 'FIXTURES']);
});

test('standalone greetings never need a tool', async () => {
  for (const q of ['cảm ơn nhé', 'chào bạn!', 'bạn là ai?', 'ok']) {
    const d = await new BasicEngine({}, {}).answer(q, context, {});
    assert.match(d.text, /Bạn có thể hỏi/);
  }
  assert.match((await ask('Chào bạn, giải có bao nhiêu đội?')).text, /20 đội/);
});

test('guides have allowed routes, direct write is still refused', async () => {
  const d = await ask('làm sao để đặt sân');
  assert.match(d.text, /đăng nhập.*Đặt sân.*máy tính.*Khám phá.*điện thoại.*ô giờ còn trống.*10 phút/);
  assert.equal(dedupe(d.links, 4)[0].route, '/venues');
  assert.equal(dedupe(d.sources, 6)[0].kind, 'GUIDE');
  assert.equal(dedupe([{ route: '/venues/other' }], 4).length, 0);
  assert.equal((await ask('Đặt sân giúp tôi')).status, 'REFUSED');
  assert.match((await ask('Làm sao để đăng ký đội?')).text, /Đội của tôi/);
  assert.match((await ask('Làm sao để theo dõi giải?')).text, /Theo dõi giải/);
});

test('unknown questions get examples, explicit overview is preserved', async () => {
  for (const ctx of [context, {}]) {
    const d = await ask('xyz abc', {}, ctx);
    assert.equal(d.status, 'NO_DATA');
    assert.equal(d.text.match(/\?/g).length, 4);
  }
  assert.match((await ask('Giới thiệu mùa giải')).text, /thể thức vòng tròn/);
});
