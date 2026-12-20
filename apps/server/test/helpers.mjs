// Test helpers: real-SQLite fake D1 (node:sqlite), fake UserHub namespace,
// HMAC signing, and JWT crafting. No network, no workerd.
import { DatabaseSync } from 'node:sqlite';
import { readFileSync } from 'node:fs';
import { createHmac, randomUUID } from 'node:crypto';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');

function coerce(value) {
  if (value === undefined) return null;
  if (typeof value === 'boolean') return value ? 1 : 0;
  return value;
}

class FakeStatement {
  constructor(db, sql) { this.db = db; this.sql = sql; this.args = []; }
  bind(...args) { this.args = args.map(coerce); return this; }
  run() {
    const res = this.db.prepare(this.sql).run(...this.args);
    return { success: true, meta: { changes: Number(res.changes ?? 0) } };
  }
  first() {
    return this.db.prepare(this.sql).get(...this.args) ?? null;
  }
  all() {
    return { success: true, results: this.db.prepare(this.sql).all(...this.args) };
  }
}

export class FakeD1 {
  constructor(db) { this.db = db; }
  prepare(sql) { return new FakeStatement(this.db, sql); }
  async batch(statements) { return statements.map((s) => s.run()); }
  dump(sql, ...args) { return this.db.prepare(sql).all(...args); }
}

export function createTestDb() {
  const sqlite = new DatabaseSync(':memory:');
  sqlite.exec('PRAGMA foreign_keys = ON');
  sqlite.exec(readFileSync(join(root, 'migrations/0001_init.sql'), 'utf8'));
  sqlite.exec(readFileSync(join(root, 'migrations/0002_bots.sql'), 'utf8'));
  sqlite.exec(readFileSync(join(root, 'migrations/0003_chat_status.sql'), 'utf8'));
  sqlite.exec(readFileSync(join(root, 'migrations/0004_user_repo_links_active.sql'), 'utf8'));
  sqlite.exec(readFileSync(join(root, 'migrations/0005_saved_posts.sql'), 'utf8'));
  sqlite.exec(readFileSync(join(root, 'migrations/0006_realtime.sql'), 'utf8'));
  sqlite.exec(readFileSync(join(root, 'migrations/0007_device_tokens.sql'), 'utf8'));
  sqlite.exec(readFileSync(join(root, 'migrations/0008_post_interactions.sql'), 'utf8'));
  sqlite.exec(readFileSync(join(root, 'migrations/0009_safety_privacy.sql'), 'utf8'));
  sqlite.exec(readFileSync(join(root, 'migrations/0010_chat_timeline_replies.sql'), 'utf8'));
  sqlite.exec(readFileSync(join(root, 'migrations/0011_post_media_and_mentions.sql'), 'utf8'));
  sqlite.exec(readFileSync(join(root, 'migrations/0012_call_sessions.sql'), 'utf8'));
  sqlite.exec(readFileSync(join(root, 'migrations/0013_call_engine_hardening.sql'), 'utf8'));
  sqlite.exec(readFileSync(join(root, 'migrations/0014_group_chat_rich_features.sql'), 'utf8'));
  sqlite.exec(readFileSync(join(root, 'migrations/0015_notifications_and_activity.sql'), 'utf8'));
  return new FakeD1(sqlite);
}

export function seedUser(db, { id, githubId, username }) {
  db.prepare(
    'INSERT INTO users (id, github_id, username, created_at) VALUES (?, ?, ?, ?)',
  ).bind(id, githubId, username, 0).run();
}

export function seedInstallation(db, id = 4242) {
  const ts = Date.now();
  db.prepare(
    'INSERT INTO installations (id, account_login, account_id, updated_at, created_at) VALUES (?, ?, ?, ?, ?)',
  ).bind(id, 'alice', 7, ts, ts).run();
}

export function seedLink(db, { userId, repoId = 123, repoFullName = 'alice/repo', installationId = 4242 }) {
  db.prepare(
    'INSERT INTO user_repo_links (id, user_id, installation_id, repo_id, repo_full_name, added_at) VALUES (?, ?, ?, ?, ?, ?)',
  ).bind(randomUUID(), userId, installationId, repoId, repoFullName, Date.now()).run();
}

export function createFakeUserHub() {
  const calls = [];
  const namespace = {
    idFromName: (name) => ({ name }),
    get: (id) => ({
      fetch: async (input, init) => {
        const url = typeof input === 'string' ? input : input.url;
        let body = null;
        try { body = await new Request(input, init).json(); } catch { /* ws */ }
        calls.push({ user: id.name, url, body });
        return Response.json({ ok: true, delivered: 1 }, { headers: { 'x-userhub': String(id.name) } });
      },
    }),
  };
  return { namespace, calls };
}

export const WEBHOOK_SECRET = 'test-webhook-secret';
export const JWT_SECRET = 'test-jwt-secret';

export function makeEnv(db, hub, overrides = {}) {
  return {
    GITCHAT_D1: db,
    JWT_SECRET,
    MOCK_MODE: 'true',
    GITHUB_CLIENT_ID: 'test-client',
    GITHUB_CLIENT_SECRET: 'test-client-secret',
    GITHUB_APP_WEBHOOK_SECRET: WEBHOOK_SECRET,
    USER_HUB: hub.namespace,
    CALL_ROOM: hub.namespace,
    ...overrides,
  };
}

export function signWebhook(secret, bodyString) {
  const hex = createHmac('sha256', secret).update(bodyString, 'utf8').digest('hex');
  return `sha256=${hex}`;
}

export function webhookInit(secret, payloadObj, { event, delivery, signature } = {}) {
  const body = typeof payloadObj === 'string' ? payloadObj : JSON.stringify(payloadObj);
  return {
    body,
    headers: {
      'Content-Type': 'application/json',
      'X-GitHub-Event': event,
      'X-GitHub-Delivery': delivery,
      'X-Hub-Signature-256': signature ?? signWebhook(secret, body),
    },
  };
}

export function fakeCtx() {
  const waits = [];
  return {
    waits,
    ctx: {
      waitUntil: (p) => { waits.push(Promise.resolve(p)); },
      passThroughOnException: () => {},
    },
  };
}

const b64url = (buf) => Buffer.from(buf).toString('base64url');
export function craftJwt({ sub, github_id }, secret = JWT_SECRET) {
  const header = b64url(JSON.stringify({ alg: 'HS256', typ: 'JWT' }));
  const payload = b64url(JSON.stringify({ sub, github_id, exp: Math.floor(Date.now() / 1000) + 3600 }));
  const sig = createHmac('sha256', secret).update(`${header}.${payload}`).digest('base64url');
  return `${header}.${payload}.${sig}`;
}

// ── GitHub payload fixture factories ────────────────────────────────
export const REPO = { id: 123, full_name: 'alice/repo' };
const botSender = (login) => ({ login, type: 'Bot', avatar_url: `https://avatars.githubusercontent.com/${login}` });

export function dependabotPrPayload(action = 'opened') {
  return {
    action,
    pull_request: {
      number: 7, title: 'Bump lodash from 4.17.20 to 4.17.21', state: 'open',
      html_url: 'https://github.com/alice/repo/pull/7',
      body: 'Bumps [lodash](https://github.com/lodash/lodash) to 4.17.21.',
      additions: 2, deletions: 2, changed_files: 1,
      head: { sha: 'abc123' }, user: { login: 'dependabot[bot]', type: 'Bot' },
    },
    repository: REPO,
    sender: botSender('dependabot[bot]'),
  };
}

export function copilotPrPayload() {
  return {
    action: 'opened',
    pull_request: {
      number: 11, title: 'Fix login redirect loop', state: 'open',
      html_url: 'https://github.com/alice/repo/pull/11',
      body: 'Copilot opened this PR from issue #10.',
      additions: 40, deletions: 5, changed_files: 3,
      head: { sha: 'def456' }, user: { login: 'copilot-swe-agent[bot]', type: 'Bot' },
    },
    repository: REPO,
    sender: botSender('copilot-swe-agent[bot]'),
  };
}

export function copilotCommentPayload() {
  return {
    action: 'created',
    issue: {
      number: 11, title: 'Fix login redirect loop', state: 'open',
      html_url: 'https://github.com/alice/repo/issues/11',
      pull_request: { url: 'https://api.github.com/repos/alice/repo/pulls/11' },
    },
    comment: {
      body: '@alice Draft PR is ready for review; all checks passing except lint.',
      html_url: 'https://github.com/alice/repo/pull/11#issuecomment-1',
      user: { login: 'copilot-swe-agent[bot]', type: 'Bot' },
    },
    repository: REPO,
    sender: botSender('copilot-swe-agent[bot]'),
  };
}

export function workflowRunPayload(conclusion = 'failure') {
  return {
    action: 'completed',
    workflow_run: {
      id: 555, name: 'CI', event: 'push', status: 'completed', conclusion,
      html_url: 'https://github.com/alice/repo/actions/runs/555',
      display_title: 'CI run on main', head_branch: 'main',
    },
    repository: REPO,
    sender: botSender('github-actions[bot]'),
  };
}

export function checkRunPayload(conclusion = 'failure') {
  return {
    action: 'completed',
    check_run: {
      id: 777, name: 'build (node 20)', status: 'completed', conclusion,
      html_url: 'https://github.com/alice/repo/runs/777',
      output: { title: '2 failing tests', summary: 'test/login.test.ts failed' },
      pull_requests: [{ number: 7 }],
    },
    repository: REPO,
    sender: botSender('github-actions[bot]'),
  };
}

export function dependabotAlertPayload(severity = 'critical') {
  return {
    action: 'created',
    alert: {
      number: 3, state: 'open',
      html_url: 'https://github.com/alice/repo/security/dependabot/3',
      dependency: { package: { name: 'lodash', ecosystem: 'npm' } },
      security_advisory: {
        severity, summary: 'Prototype pollution in lodash',
        ghsa_id: 'GHSA-xxxx', cve_id: 'CVE-2021-23337',
        description: 'lodash before 4.17.21 is vulnerable.',
      },
    },
    repository: REPO,
    sender: { login: 'dependabot[bot]', type: 'Bot' },
  };
}

export function renovatePrPayload() {
  return {
    action: 'opened',
    pull_request: {
      number: 21, title: 'Update dependency react to v19', state: 'open',
      html_url: 'https://github.com/alice/repo/pull/21',
      body: 'This PR updates React.',
      additions: 10, deletions: 10, changed_files: 2,
      head: { sha: 'ghi789' }, user: { login: 'renovate[bot]', type: 'Bot' },
    },
    repository: REPO,
    sender: botSender('renovate[bot]'),
  };
}
