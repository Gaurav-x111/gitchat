<div align="center">
   <img src="./gitchatlogo.svg" alt="GitChat Logo" width="96" />
  <img src="./gitchat-logo.svg" alt="GitChat Logo" width="96" />
  <h1>GitChat</h1>
  <p><strong>Post-Quantum End-to-End Encrypted Developer Command Center &amp; GitHub-Native Workspace</strong></p>

  <p>
    <img src="https://img.shields.io/badge/Flutter-3.22%2B-02569B?style=for-the-badge&logo=flutter&logoColor=white" alt="Flutter" />
    <img src="https://img.shields.io/badge/Dart-3.3%2B-0175C2?style=for-the-badge&logo=dart&logoColor=white" alt="Dart" />
    <img src="https://img.shields.io/badge/Cloudflare%20Workers-Hono-F38020?style=for-the-badge&logo=cloudflare&logoColor=white" alt="Cloudflare Workers" />
    <img src="https://img.shields.io/badge/Cloudflare%20D1-Database-7C3AED?style=for-the-badge&logo=cloudflare&logoColor=white" alt="Cloudflare D1" />
    <img src="https://img.shields.io/badge/Hybrid%20E2EE-X25519%20%2B%20ML--KEM--768-2EA043?style=for-the-badge" alt="Hybrid E2EE" />
    <img src="https://img.shields.io/badge/Platforms-Linux%20%7C%20Android%20%7C%20iOS%20%7C%20Web-1F6FEB?style=for-the-badge" alt="Platforms" />
  </p>
</div>

<br/>

## What Is GitChat?

**GitChat** is a post-quantum end-to-end encrypted developer workspace that combines Signal-grade private messaging with GitHub-native collaboration—all in one dark-mode (`#0D1117`) app across Linux, Android, iOS, and Web.

With GitChat you can:
- Chat 1:1 or in groups with **hardware-backed E2E encryption** (keys never leave your device)
- Share code snippets, inspect repositories, and render `README.md` files with syntax highlighting
- Trigger GitHub Actions workflows, fetch repos and PRs via the `@github` slash-command bot
- Launch encrypted voice/video calls with multi-participant grid layout
- Exchange zero-knowledge encrypted invite links that expose **zero PII** until the recipient installs and authenticates
- Backup and restore encrypted archives locally or via private Google Drive

<br/>

## Key Features

| 🔐 | **Hybrid Post-Quantum E2EE Chat** | 1:1 and group messaging protected by X25519 + ML-KEM-768 key exchange and AEAD encryption |
|----|----------------------------------|------------------------------------------------------------|
| 🌐 | **Direct P2P + Edge Relay** | Low-latency QUIC (`iroh`) peer-to-peer transport with automatic encrypted Cloudflare edge fallback |
| 🤖 | **`@github` Control & Actions Bot** | Built-in slash-command assistant (`/repos`, `/workflows`, `/prs`, `/issues`, `/help`) to inspect repos and re-run CI workflows |
| 📁 | **My Code & Trending Explorer** | Browse repositories, read rendered `README.md` docs, share syntax-highlighted snippets, view 52-week GitHub contribution heatmaps |
| 📢 | **Developer Explore Feed** | Share updates, code snippets, and local images/GIFs with live `@username` GitHub autocomplete |
| 📞 | **Voice & Video Calls** | Real-time encrypted audio/video rooms with multi-participant grid layout |
| 💾 | **Zero-Knowledge Encrypted Backups** | Export and restore encrypted chat archives via private GitHub repo, Google Drive (`drive.appdata`), or local encrypted ZIP |

<br/>

## How It Works (4 Steps + Sequence Diagram)

<mermaid>
sequenceDiagram
    participant User
    participant Client as Flutter Client
    participant Worker as Cloudflare Worker
    participant Github as api.github.com
    participant Peer as Peer Device

    User->>Client: 1️⃣ GitHub OAuth Sign-In
    Client->>Github: Authenticate & fetch profile
    Client->>User: 2️⃣ On-Device Key Generation<br/>(X25519 + ML-KEM-768 keys in secure enclave)
    User->>Client: 3️⃣ Hybrid E2E Handshake<br/>(Derive shared AEAD key)
    Client->>Peer: 4️⃣ Encrypted P2P / Edge Delivery<br/>(QUIC iroh tunnel OR Cloudflare relay)
    Peer-->>Client: E2E-encrypted messages only<br/>(Zero plaintext visible on server)
</mermaid>

### Step-by-Step
1. **GitHub OAuth Sign-In** – User authenticates via GitHub; token stored locally only (`flutter_secure_storage`).
2. **On-Device Key Generation** – Device generates hybrid X25519 + ML-KEM-768 key pair; never uploaded.
3. **Hybrid E2E Handshake** – Both peers exchange public keys; derive shared AES-256-GCM / ChaCha20-Poly1305 key.
4. **Encrypted P2P / Edge Delivery** – Messages travel via QUIC `iroh` tunnels; if offline, Cloudflare edge relays ciphertext only (zero plaintext storage).

<br/>

## Pure Security & Privacy Architecture

- **Hybrid Cryptography:** Classical **X25519** ECDH + NIST-standardized post-quantum **ML-KEM-768** key derivation → **HKDF-SHA256** → **AES-256-GCM** / **ChaCha20-Poly1305** message encryption. Defends against *"harvest now, decrypt later"* threats.
- **Hardware-Backed Local Keystore** – Private E2E keys and GitHub OAuth tokens stored exclusively on-device (`flutter_secure_storage` — Linux `libsecret`, Android Keystore, iOS Keychain). **Never** uploaded to the backend.
- **Zero-PII Cryptographic Invites (`/i/<token>`)** – Invite links use 256-bit random tokens stored in D1 **only as SHA-256 hashes**. Unauthenticated web visits see a generic download page with `Referrer-Policy: no-referrer` and `X-Robots-Tag: noindex`—exposing **zero** usernames, avatars, or metadata until the recipient installs the app and authenticates.
- **Zero Tracking & Zero Telemetry** – No analytics SDKs, no ad trackers, and **zero** observability event logging.

<br/>

## Ultra-Lightweight Cloudflare Backend & Resource Footprint

GitChat runs effortlessly on **Cloudflare Workers (Hono) + Cloudflare D1**: heavy GitHub API reads (`repos`, `following`, `README.md`, `search`) run directly from the authenticated client, leaving the edge worker solely for lightweight key discovery, encrypted relay, and ephemeral signaling.

| Metric | Typical Daily Usage | Cloudflare Free Tier Allowance | Footprint |
| :--- | :--- | :--- | :--- |
| **Edge Worker Requests** | **~62 requests / day** | 100,000 requests / day | **0.06%** |
| **Observability / Telemetry Events** | **0 events / day** | 200,000 events / day | **0.00% (Zero Telemetry)** |
| **Server Knowledge of Messages** | **0 bytes plaintext** | — | **100% E2E Ciphertext** |

<br/>

## Self-Hosting & Quick Start (Sanitized Commands)

> **Note:** Replace all placeholder values (`<...>`) with your actual configuration before deploying.

### Cloudflare Worker Deployment

```bash
# 1. Create D1 database
npx wrangler d1 create <D1_DATABASE_ID>

# 2. Configure Worker secrets (placeholder values)
npx wrangler secret put JWT_SECRET          # e.g. a 32-byte base64 string
npx wrangler secret put GITHUB_CLIENT_ID    # <GITHUB_CLIENT_ID>
npx wrangler secret put GOOGLE_CLIENT_ID    # <GOOGLE_CLIENT_ID>

# 3. Deploy the Worker
npx wrangler deploy
```

### Flutter Client Quick Start

```bash
# Clone & run
git clone https://github.com/Gaurav-x111/gitchat
cd gitchat

# Run the Flutter client with your worker URL
flutter run --dart-define=API_BASE_URL=https://<your-worker>.workers.dev
```

### Requirements
- Flutter `3.22+`, Dart `3.3+`
- Cloudflare account with Workers + D1 enabled
- GitHub OAuth App configured (Authorized redirect: `https://<your-worker>.workers.dev/auth/github/callback`)

### GitHub Bots

Messages → **Bots** mirrors live Dependabot / Copilot / GitHub Actions /
Renovate activity (webhook-bridged, **not** E2EE P2P chats) and sends real
commands back to GitHub. Setup, secrets, and the manual GitHub App
checklist: [`docs/GITHUB_BOTS.md`](docs/GITHUB_BOTS.md).

<br/>

---
<p align="center">
  <sub>GitChat — Post-Quantum E2E Encrypted Developer Workspace</sub>
</p>
<p align="center">
  <sub>✦ Built with Flutter, Dart, Cloudflare Workers & D1, Hono, and Hybrid PQ Cryptography ✦</sub>
</p>
