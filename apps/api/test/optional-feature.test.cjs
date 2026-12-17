const { test } = require('node:test');
const assert = require('node:assert/strict');
const { start } = require('./fixture.cjs');

test('optional module gates reject public/private requests while health stays available', async () => {
  const f = await start();
  const saved = [process.env.BOOKING_ENABLED, process.env.COMMUNITY_ENABLED];
  try {
    delete process.env.BOOKING_ENABLED; delete process.env.COMMUNITY_ENABLED;
    for (const path of ['public/venues', 'bookings', 'venue-ops/venues', 'friendly/invitations', 'award-polls']) {
      assert.equal((await f.call(f.org, 'GET', path)).status, 404);
    }
    process.env.BOOKING_ENABLED = 'true';
    assert.equal((await f.call(f.org, 'GET', 'public/venues')).status, 200);
    process.env.BOOKING_ENABLED = 'false';
    assert.equal((await f.call(f.org, 'GET', 'public/venues')).status, 404);
    assert.equal((await f.call(f.org, 'GET', 'health')).status, 200);
  } finally {
    for (const [i, key] of ['BOOKING_ENABLED','COMMUNITY_ENABLED'].entries()) {
      if (saved[i] === undefined) delete process.env[key]; else process.env[key] = saved[i];
    }
    await f.stop();
  }
});
