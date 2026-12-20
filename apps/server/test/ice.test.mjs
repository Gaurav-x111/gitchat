// Modular ICE provider: STUN-only default plus clean TURN fallbacks.
import { test, describe } from 'node:test';
import assert from 'node:assert/strict';

import { resolveIceServers } from './.bundle/app.mjs';

const STUN = [
  'stun:stun.cloudflare.com:3478',
  'stun:stun.l.google.com:19302',
  'stun:stun1.l.google.com:19302',
];

describe('resolveIceServers', () => {
  test('"stun" default returns Cloudflare + Google STUN with hasTurn:false', () => {
    for (const env of [{}, { TURN_PROVIDER: undefined }, { TURN_PROVIDER: 'stun' }]) {
      const cfg = resolveIceServers(env);
      assert.equal(cfg.hasTurn, false);
      assert.equal(cfg.iceProvider, 'stun');
      assert.deepEqual(cfg.iceServers, [{ urls: STUN }]);
    }
    // No fabricated TURN credentials anywhere.
    assert.ok(!JSON.stringify(resolveIceServers({})).includes('turn:'));
  });

  test('"static" falls back to STUN when env is incomplete', () => {
    for (const env of [
      { TURN_PROVIDER: 'static' },
      { TURN_PROVIDER: 'static', TURN_URLS: 'turn:turn.example.com:3478' },
      { TURN_PROVIDER: 'static', TURN_URLS: 'turn:turn.example.com:3478', TURN_USERNAME: 'u' },
      { TURN_PROVIDER: 'static', TURN_USERNAME: 'u', TURN_CREDENTIAL: 'p' },
    ]) {
      const cfg = resolveIceServers(env);
      assert.equal(cfg.hasTurn, false);
      assert.deepEqual(cfg.iceServers, [{ urls: STUN }]);
    }
  });

  test('"static" emits TURN with hasTurn:true when complete', () => {
    const cfg = resolveIceServers({
      TURN_PROVIDER: 'static',
      TURN_URLS: 'turn:turn.example.com:3478',
      TURN_USERNAME: 'u1',
      TURN_CREDENTIAL: 'secret1',
    });
    assert.equal(cfg.hasTurn, true);
    assert.equal(cfg.iceProvider, 'static');
    const turn = cfg.iceServers.find((x) => (x.urls ?? []).some((u) => String(u).startsWith('turn:')));
    assert.ok(turn);
    assert.equal(turn.username, 'u1');
    assert.equal(turn.credential, 'secret1');
    assert.ok(turn.urls.includes('turn:turn.example.com:3478'));
    // STUN endpoints are always present alongside TURN.
    const urls = cfg.iceServers.flatMap((x) => x.urls);
    for (const u of STUN) assert.ok(urls.includes(u));
  });

  test('"metered" falls back cleanly to STUN when secrets are unset', () => {
    const cfg = resolveIceServers({ TURN_PROVIDER: 'metered' });
    assert.equal(cfg.hasTurn, false);
    assert.deepEqual(cfg.iceServers, [{ urls: STUN }]);
    assert.ok(!cfg.iceServers.flatMap((x) => x.urls).some((u) => String(u).startsWith('turn:')));
  });

  test('"cloudflare" falls back cleanly to STUN when secrets are unset', () => {
    const cfg = resolveIceServers({ TURN_PROVIDER: 'cloudflare' });
    assert.equal(cfg.hasTurn, false);
    assert.deepEqual(cfg.iceServers, [{ urls: STUN }]);
    assert.ok(!cfg.iceServers.flatMap((x) => x.urls).some((u) => String(u).startsWith('turn:')));
  });

  test('unknown provider defaults to STUN', () => {
    const cfg = resolveIceServers({ TURN_PROVIDER: 'nonsense' });
    assert.equal(cfg.iceProvider, 'stun');
    assert.equal(cfg.hasTurn, false);
  });
});
