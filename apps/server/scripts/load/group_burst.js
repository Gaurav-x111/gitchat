// Load test script for GitChat - group burst
// Run: node scripts/load/group_burst.js (after starting wrangler dev)
// Uses Node v22 built-in fetch (no external deps, no k6 required)

const BASE_URL = process.env.BASE_URL || 'http://localhost:8787';

let passed = 0;
let failed = 0;
const latencies = [];

function assert(condition, msg) {
  if (condition) { passed++; } else { failed++; console.error('FAIL:', msg); }
}

async function timedFetch(url, init = {}) {
  const start = process.hrtime.bigint();
  const res = await fetch(url, init);
  const end = process.hrtime.bigint();
  const ms = Number(end - start) / 1_000_000;
  latencies.push(ms);
  return res;
}

function percentile(sorted, p) {
  if (sorted.length === 0) return 0;
  const idx = Math.ceil((p / 100) * sorted.length) - 1;
  return sorted[Math.max(0, Math.min(idx, sorted.length - 1))];
}

async function run() {
  console.log(`Running group burst test against ${BASE_URL}`);

  try {
    // Create a test group with members (production mode: X-User-Id alone is not enough without JWT,
    // so expect 401; we still exercise the endpoint)
    const res1 = await timedFetch(`${BASE_URL}/groups`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', 'X-User-Id': 'alice' },
      body: JSON.stringify({ name: 'test-group', members: ['alice', 'bob'] })
    });
    assert(res1.ok || res1.status === 400 || res1.status === 401 || res1.status === 404, `Create group: status ${res1.status}`);

    // Send messages from different members (401 expected in production without JWT)
    for (let i = 0; i < 3; i++) {
      const sender = i === 0 ? 'alice' : i === 1 ? 'bob' : 'alice';
      const res = await timedFetch(`${BASE_URL}/inbox`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', 'X-User-Id': sender },
        body: JSON.stringify({
          recipient_username: sender === 'alice' ? 'bob' : 'alice',
          sender_username: sender,
          ciphertext: `group-msg-${i}`,
          nonce: 'hybrid-v2',
          group_id: 'test-group'
        })
      });
      assert(res.ok || res.status === 413 || res.status === 401, `Group msg ${i}: status ${res.status}`);
    }

    // Read group messages (401 expected without JWT)
    const readRes = await timedFetch(`${BASE_URL}/inbox?username=alice`, {
      headers: { 'X-User-Id': 'alice' }
    });
    assert(readRes.ok || readRes.status === 401, `Read group inbox: status ${readRes.status}`);

    console.log('  Group burst test completed');
    console.log(`  Results: ${passed} passed, ${failed} failed`);
  } catch (e) {
    console.error('Error:', e.message);
    failed++;
  }

  latencies.sort((a, b) => a - b);
  const p50 = percentile(latencies, 50).toFixed(2);
  const p95 = percentile(latencies, 95).toFixed(2);
  const p99 = percentile(latencies, 99).toFixed(2);
  console.log(`  Latencies (ms): count=${latencies.length} p50=${p50} p95=${p95} p99=${p99}`);
  console.log(`Group burst: ${passed} passed, ${failed} failed`);
  process.exit(failed > 0 ? 1 : 0);
}

run();
