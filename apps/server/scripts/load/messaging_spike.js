// Load test script for GitChat - messaging spike
// Run: node scripts/load/messaging_spike.js (after starting wrangler dev)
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
  console.log(`Running messaging spike test against ${BASE_URL}`);

  try {
    const warmup = await fetch(`${BASE_URL}/health`);
    assert(warmup.ok, `Server warmup: status ${warmup.status}`);

    const messagesPerUser = 5;
    for (let i = 0; i < messagesPerUser; i++) {
      const res = await timedFetch(`${BASE_URL}/inbox`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          recipient_username: 'bob',
          sender_username: 'alice',
          ciphertext: 'ENC-' + i,
          nonce: 'hybrid-v2'
        })
      });
      assert(res.ok || res.status === 401 || res.status === 413, `Message send ${i}: status ${res.status}`);
    }

    const readRes = await timedFetch(`${BASE_URL}/inbox?username=alice`, {
      headers: { 'X-User-Id': 'alice' }
    });
    assert(readRes.ok, `Read inbox: status ${readRes.status}`);

    const ackRes = await timedFetch(`${BASE_URL}/inbox/ack`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        'X-User-Id': 'alice'
      },
      body: JSON.stringify({ ids: ['msg-0'] })
    });
    assert(ackRes.ok || ackRes.status === 404 || ackRes.status === 401, `ACK: status ${ackRes.status}`);

    console.log(`  Sent ${messagesPerUser} messages per user cycle`);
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
  console.log(`Messaging spike: ${passed} passed, ${failed} failed`);
  process.exit(failed > 0 ? 1 : 0);
}

run();
