# GitHub Bots

GitChat **Bots** are webhook-bridged threads inside Messages that mirror live
activity from real GitHub bots — `dependabot[bot]`, `copilot-swe-agent[bot]`,
`github-actions[bot]`, and `renovate[bot]` — and send real actions back to
GitHub. They replaced the old local `@github` slash-command bot.

> **Boundary:** Bot threads are *server-bridged GitHub activity*, never E2EE
> P2P chats. Human chats stay local-first over iroh with Hybrid
> Post-Quantum E2EE (X25519 + ML-KEM-768, AES-256-GCM). Bot messages live in
> Cloudflare D1 (`bot_messages.body_md` is sanitized, untrusted GitHub
> Markdown) and are pushed to clients over a WebSocket — they never traverse
> the iroh transport or the encrypted offline inbox.

## Architecture

```
Bot -> GitChat
  GitHub App webhook
    -> POST /webhooks/github            (HMAC-SHA256 verified, 1 MiB cap)
    -> gitchat-server Worker            (apps/server/src/bots/)
         normalize + sanitize -> D1     (migrations/0002_bots.sql)
         -> UserHub Durable Object WS   (online, WebSocket Hibernation)
         -> Drift v4 cursor sync        (offline / on reconnect)

GitChat -> Bot
  Flutter BotThreadScreen
    -> POST /bots/threads/:id/command   (JWT + ownership + repo-link + permission check)
    -> GitHub REST API                  (as the real user; AES-256-GCM token at rest)
    -> status card in-thread + webhook reply card arrives back via the flow above
```

Key pieces:

| Piece | Location |
|---|---|
| Webhook ingestion, normalizer, sanitizer | `apps/server/src/bots/{routes,normalize,sanitize}.ts` |
| HMAC verification + AES-256-GCM vault | `apps/server/src/lib/crypto.ts` |
| Command executor (dispatch, retry, error mapping) | `apps/server/src/bots/commands.ts` |
| Rate limiting | `apps/server/src/bots/rate_limit.ts` |
| Per-user push Durable Object | `apps/server/src/do/UserHub.ts` (`GET /ws/bots`) |
| D1 schema | `apps/server/migrations/0002_bots.sql` (`bots`, `installations`, `user_repo_links`, `bot_threads`, `bot_messages`, `bot_tokens`, `webhook_deliveries`) |
| Flutter UI + sync | `apps/client/lib/features/bots/` (Drift v4 cache, `UserHub` socket with exponential-backoff reconnect) |

Thread model: one thread per `(user_id, repo_id, bot_login)`. Webhooks route
to users via `user_repo_links` matched on `(installation_id, repo_id)` with a
repo-only fallback. Deliveries deduplicate on `X-GitHub-Delivery`
(replays return `200 {deduplicated:true}`).

### Endpoints

| Route | Auth | Purpose |
|---|---|---|
| `POST /webhooks/github` | HMAC-SHA256 | GitHub App webhooks (see events below) |
| `GET /bots/threads` | JWT | Own threads, latest-message preview |
| `GET /bots/threads/:id/messages?cursor=&limit=` | JWT + ownership | Cursor-paginated messages |
| `POST /bots/threads/:id/command` | JWT + ownership + repo permission | Execute a bot command |
| `POST /bots/threads/:id/read` | JWT + ownership | Reset `unread_count` |
| `GET /bots/repos` · `POST /bots/repos/link` · `DELETE /bots/repos/:id` | JWT | Linked repositories |
| `POST /bots/tokens/revoke` | JWT | Revoke + delete stored GitHub tokens (sign-out) |
| `GET /ws/bots` | JWT (header or `?token=`) | Upgrade to the user's `UserHub` DO |

### Commands

| Bot | Commands |
|---|---|
| Dependabot | `rebase`, `recreate`, `ignore_major/minor/dependency`, `show_ignore` (PR comments) · `merge`, `squash_merge`, `close`, `reopen` (**native PR REST endpoints**) |
| Copilot Coding Agent | `assign_copilot` (assignee `copilot-swe-agent[bot]`), `ask_copilot` (`@copilot <instruction>` comment) |
| GitHub Actions / generic PR | `rerun_failed_jobs`, `approve`, `request_changes` (feedback required), `comment`, native merge/close/reopen |
| Renovate | `rebase` (`@renovate rebase`), native merge/close/reopen, `approve`, `comment` |

GitHub retired `@dependabot merge` / `squash and merge` / `close` /
`reopen` **comments** in January 2026, so those actions always use
`PUT /repos/{owner}/{repo}/pulls/{number}/merge` and
`PATCH …/pulls/{number}` — executed as the signed-in GitHub user.

Destructive commands (`merge`, `squash_merge`, `close`, `recreate`,
`ignore_*`, `request_changes`) require confirmation in a bottom sheet in the
app. Every execution — success or mapped failure (401/403/404/422/429) —
lands in-thread as a `status` card.

### Security notes

- Webhooks: `X-Hub-Signature-256` verified with `crypto.subtle.verify`
  (constant-time) over raw bytes **before** parsing; missing/invalid → `401`;
  body capped at 1 MiB → `413`.
- Tokens: GitHub App user-to-server tokens stored AES-256-GCM-encrypted in
  `bot_tokens` (`nonce(12) ‖ ciphertext ‖ tag(16)`, key in
  `BOT_TOKEN_ENC_KEY` secret); expired tokens refresh automatically when a
  refresh token + App credentials are configured. Plaintext tokens are never
  logged. Sign-out calls `POST /bots/tokens/revoke` (best effort) then wipes
  local Drift bot tables and preferences.
- Untrusted content: server strips `<script>`/`<style>`/raw HTML handlers and
  control characters, allows only public `https:` links in Markdown and
  `https://github.com/...` card URLs (private/loopback/link-local hosts
  blocked), caps bodies, and wraps PR text in
  `<!-- untrusted-github-content -->` data markers. The client re-sanitizes
  and only launches validated `https://github.com/` URLs.
- Authorization: every command re-checks thread ownership, repo link, and
  live GitHub repo `permissions` (push/maintain/admin for mutating actions,
  triage+ for comment-tier) with the user's token.
- Rate limits (per-isolate in-memory burst guards): commands 30/min,
  reads 60/min, links 30/min per user; webhooks 300/min/installation
  (a 50-PR Dependabot burst passes comfortably).

## Setup

### 1. Worker secrets

Generate secrets locally (never commit them):

```bash
openssl rand -base64 32   # BOT_TOKEN_ENC_KEY (AES-256 key vault)
openssl rand -hex 32      # GITHUB_APP_WEBHOOK_SECRET
```

```bash
cd apps/server
npx wrangler secret put GITHUB_APP_WEBHOOK_SECRET
npx wrangler secret put BOT_TOKEN_ENC_KEY
npx wrangler secret put GITHUB_APP_ID            # GitHub App numeric id
npx wrangler secret put GITHUB_APP_CLIENT_ID     # GitHub App client id
npx wrangler secret put GITHUB_APP_CLIENT_SECRET # or GITHUB_APP_PRIVATE_KEY
```

### 2. Remote D1 migration + deploy

```bash
cd apps/server
npm run db:migrate:remote   # applies 0001_init (if needed) + 0002_bots (idempotent)
npm run deploy              # wrangler deploy (binds USER_HUB DO migration v2)
```

> Pre-flight (existing databases): confirm prod `users` matches
> `0001_init.sql` (`id TEXT PRIMARY KEY`) before applying `0002`:
> `npx wrangler d1 execute gitchat-db --remote --command "SELECT sql FROM sqlite_master WHERE name='users';"`

Local development instead: `npm run db:migrate` (local D1), `npm run dev`.

### 3. Create the GitHub App

On <https://github.com/settings/apps/new>:

- **Webhook URL:** `https://gitchat-server.080bei018.workers.dev/webhooks/github`
- **Webhook secret:** same value as `GITHUB_APP_WEBHOOK_SECRET`
- **Repository permissions:** Pull requests **Read & write**, Issues
  **Read & write**, Actions **Read & write**, Contents **Read-only**,
  Checks **Read-only**, Metadata **Read-only**, Dependabot alerts **Read-only**
- **Subscribed events:** `pull_request`, `pull_request_review`,
  `pull_request_review_comment`, `issue_comment`, `issues`, `check_run`,
  `check_suite`, `workflow_run`, `dependabot_alert`, `installation`,
  `installation_repositories`

### 4. End-to-end verification checklist

1. Install the App on a test repository (it appears as an installation;
   GitChat upserts it from the `installation` webhook).
2. In GitChat: **Settings → GitHub Bots → Link a repository** → pick the test
   repo. (Settings uses `POST /bots/repos/link`.)
3. Enable Dependabot on the test repo (`.github/dependabot.yml` or security
   updates), or push a commit that fails a GitHub Actions workflow.
4. Receive the PR/check card in real time under **Messages → Bots** (or
   reopen the app offline-to-online and confirm cursor sync catches up).
5. Tap **Rebase** on a Dependabot card → status card
   “Dispatched @dependabot rebase on #N” appears in-thread, and Dependabot
   replies on GitHub (webhook card follows). Composer also accepts typed
   `@dependabot rebase` / `@copilot <instruction>` / `/merge`.
6. Tap **Merge** → confirmation sheet shows target + consequence → Confirm →
   native merge executes as you; merged state pill arrives via webhook.
7. Sign out → `POST /bots/tokens/revoke` fires (best effort) and local bot
   tables/preferences are wiped; sign back in as another user and confirm no
   stale bot threads remain.

## Known limits & operational notes

- **Dependabot** needs `.github/dependabot.yml` or Dependabot security
  updates enabled on the repo. Merge/Squash/Close/Reopen use native PR REST
  endpoints because GitHub retired the `@dependabot merge/close` comment
  commands in January 2026.
- **Copilot Coding Agent** depends on the user's GitHub Copilot plan and
  repo enablement; assignment uses the `copilot-swe-agent[bot]` assignee and
  follow-ups use `@copilot <instruction>` PR comments.
- **GitHub rate limits:** commands consume the acting user's GitHub hourly
  quota; `429`/secondary-limit responses surface as in-thread status cards.
  Transient `502/503/504` responses retry twice with jittered backoff;
  `4xx` never retries.
- **Cloudflare free tier:** designed for $0 Workers/D1/DO usage (SQLite-backed
  DOs + WebSocket Hibernation). Rate limiters are per-isolate in-memory burst
  guards, not global distributed counters — abuse beyond a single isolate is
  bounded by HMAC verification, dedup, and GitHub-side limits.
- **Token enrollment:** commands run with the vault token in `bot_tokens`
  when present, falling back to the OAuth token stored at sign-in
  (`users.github_access_token`). The refresh flow activates once a
  user-to-server token (with refresh token) is enrolled in `bot_tokens`;
  until then, reconnecting GitHub after expiry is the recovery path.
- **Client preferences:** per-bot/per-repo mute and notification digest are
  stored locally on-device and cleared on sign-out; they are not yet synced
  server-side.
- **Local dev/tests:** Worker — `npm test` (node:test over a real-SQLite fake
  D1, incl. a 50-webhook burst test); client — `flutter test` (54 tests,
  incl. Drift v3→v4 migration and offline/sync tests).
