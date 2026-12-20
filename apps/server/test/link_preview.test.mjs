// Link preview endpoint: OG extraction + SSRF hardening; /health minimal.
import { test, describe, afterEach } from 'node:test';
import assert from 'node:assert/strict';

import app from './.bundle/app.mjs';
import {
  createTestDb, createFakeUserHub, makeEnv, seedUser, fakeCtx, craftJwt,
} from './helpers.mjs';

function setup() {
  const db = createTestDb();
  const hub = createFakeUserHub();
  seedUser(db, { id: 'u-alice', githubId: 1001, username: 'alice' });
  const env = makeEnv(db, hub, { MOCK_MODE: 'false' });
  return { db, hub, env };
}
const asAlice = () => ({ Authorization: `Bearer ${craftJwt({ sub: 'alice', github_id: 1001 })}` });

const originalFetch = globalThis.fetch;
afterEach(() => {
  globalThis.fetch = originalFetch;
});

function req(env, path, headers = {}) {
  return app.request(path, { method: 'GET', headers }, env, fakeCtx().ctx);
}

const OG_HTML = `<!doctype html><html><head>
<title>Fallback Title</title>
<meta property="og:title" content="OG &amp; Title">
<meta property="og:description" content="A &quot;quoted&quot; description">
<meta property="og:image" content="/preview.png">
</head><body>x</body></html>`;

describe('GET /health', () => {
  test('minimal {ok:true} with no author attribution exposed', async () => {
    const s = setup();
    const res = await req(s.env, '/health');
    assert.equal(res.status, 200);
    const body = await res.json();
    assert.deepEqual(body, { ok: true });
    assert.equal('author' in body, false);
  });
});

describe('GET /link-preview', () => {
  test('unauthenticated -> 401', async () => {
    const s = setup();
    const res = await req(s.env, '/link-preview?url=https://example.com/');
    assert.equal(res.status, 401);
  });

  test('valid OG extraction with HTML decoding and relative image resolution', async () => {
    const s = setup();
    globalThis.fetch = async () => new Response(OG_HTML, {
      status: 200,
      headers: { 'content-type': 'text/html' },
    });
    const res = await req(
      s.env,
      `/link-preview?url=${encodeURIComponent('https://example.com/page?x=1')}`,
      asAlice(),
    );
    assert.equal(res.status, 200);
    assert.match(res.headers.get('cache-control') ?? '', /private, max-age=3600/);
    const body = await res.json();
    assert.equal(body.domain, 'example.com');
    assert.equal(body.title, 'OG & Title');
    assert.equal(body.description, 'A "quoted" description');
    assert.equal(body.image, 'https://example.com/preview.png');
  });

  test('falls back to <title> when OG tags are absent', async () => {
    const s = setup();
    globalThis.fetch = async () => new Response(
      '<html><head><title>Plain Title</title></head></html>',
      { status: 200 },
    );
    const res = await req(
      s.env,
      `/link-preview?url=${encodeURIComponent('https://news.example.org/a')}`,
      asAlice(),
    );
    const body = await res.json();
    assert.equal(body.title, 'Plain Title');
    assert.equal(body.description, '');
    assert.equal(body.image, null);
  });

  test('rejects private/metadata/file/credential URLs before fetching', async () => {
    const s = setup();
    let fetched = false;
    globalThis.fetch = async () => { fetched = true; return new Response('x'); };
    const bad = [
      'http://127.0.0.1/admin',
      'http://169.254.169.254/latest/meta-data/',
      'file:///etc/passwd',
      'http://localhost:3000/x',
      'http://10.0.0.5/x',
      'http://192.168.1.20/x',
      'https://user:pass@example.com/x',
      'http://[::1]/x',
      'ftp://example.com/x',
      'not-a-url',
    ];
    for (const url of bad) {
      const res = await req(
        s.env,
        `/link-preview?url=${encodeURIComponent(url)}`,
        asAlice(),
      );
      assert.equal(res.status, 400, url);
    }
    assert.equal(fetched, false);
  });

  test('redirect to a private range is refused', async () => {
    const s = setup();
    globalThis.fetch = async () => new Response(null, {
      status: 302,
      headers: { location: 'http://169.254.169.254/latest/meta-data/' },
    });
    const res = await req(
      s.env,
      `/link-preview?url=${encodeURIComponent('https://example.com/jump')}`,
      asAlice(),
    );
    assert.equal(res.status, 502);
  });

  test('upstream failure yields 502, not a hang', async () => {
    const s = setup();
    globalThis.fetch = async () => { throw new Error('network down'); };
    const res = await req(
      s.env,
      `/link-preview?url=${encodeURIComponent('https://down.example.com/x')}`,
      asAlice(),
    );
    assert.equal(res.status, 502);
  });
});
