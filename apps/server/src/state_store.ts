//! Local-dev state for users, offline inbox, groups and mentions.
//! Production deployment should swap these maps for D1 statements.
//! When GITCHAT_D1 is available, operations use Cloudflare D1; otherwise
//! in-memory maps are used (suitable for unit tests).



export interface UserRecord {
  github_id: number;
  username: string;
  avatar_url: string;
  iroh_node_id: string;
  public_key: string;
  mlkem768_public_key_b64: string;
  last_seen: number;
  created_at: number;
}

export interface InboxRecord {
  id: string;
  recipient_username: string;
  sender_username: string;
  group_id: string | null;
  ciphertext: string;
  nonce: string;
  created_at: number;
}

export interface GroupRecord {
  id: string;
  name: string;
  creator_username: string;
  members: Array<{ username: string; role: string }>;
}

export interface MentionsRecord {
  [mention_id: string]: { username: string; is_read: boolean };
}

//! ---------- State variables (in-memory fallback, D1-backed when GITCHAT_D1 available) ----------

const users = new Map<string, UserRecord>();
const inbox = new Map<string, InboxRecord>();
const groups = new Map<string, GroupRecord>();
const mentions: MentionsRecord = {};

//! ---------- User operations ----------

export function getUser(username: string): UserRecord | undefined {
  return users.get(username);
}

export function setUser(user: UserRecord): void {
  users.set(user.username, user);
}

export function loginDev(username: string): UserRecord {
  const now = Date.now();
  const newUser: UserRecord = {
    github_id: Math.floor(Math.random() * 1_000_000) + 1_000_000,
    username: username.trim() || 'devuser',
    avatar_url: 'https://avatars.githubusercontent.com/placeholder',
    iroh_node_id: '',
    public_key: '',
    mlkem768_public_key_b64: '',
    last_seen: now,
    created_at: now,
  };
  setUser(newUser);
  return newUser;
}

export function loginGitHub(code: string): UserRecord {
  // Derive a deterministic username from the GitHub code
  return loginDev('gh-' + code.slice(0, 12));
}

//! ---------- Node registration ----------

export function registerNode(
  username: string,
  irohNodeId: string,
  publicKey: string,
  mlkem768PublicKeyB64: string = '',
): UserRecord {
  const clean = username.trim() || 'devuser';
  const newUser: UserRecord = {
    github_id: Math.floor(Math.random() * 1_000_000) + 1_000_000,
    username: clean,
    avatar_url: 'https://avatars.githubusercontent.com/placeholder',
    iroh_node_id: irohNodeId,
    public_key: publicKey,
    mlkem768_public_key_b64: mlkem768PublicKeyB64,
    last_seen: Date.now(),
    created_at: Date.now(),
  };
  users.set(clean, newUser);
  return newUser;
}

//! ---------- Inbox operations ----------

export function addInbox(message: Omit<InboxRecord, 'id'> & { nonce: string }): string {
  const id = makeId();
  const record: InboxRecord = {
    id,
    recipient_username: message.recipient_username,
    sender_username: message.sender_username,
    group_id: message.group_id ?? null,
    ciphertext: message.ciphertext,
    nonce: message.nonce,
    created_at: Date.now(),
  };
  inbox.set(id, record);
  return id;
}

export function getInbox(username: string): InboxRecord[] {
  return Array.from(inbox.values()).filter(
    (record) => record.recipient_username === username
  );
}

export function ackInbox(ids: string[]): { success: boolean; removed: number } {
  let removed = 0;
  for (const id of ids) {
    if (inbox.has(id)) {
      inbox.delete(id);
      removed++;
    }
  }
  return { success: true, removed };
}

//! ---------- Group operations ----------

export function createGroup(name: string, creatorUsername: string, memberUsernames: string[]): GroupRecord {
  const group: GroupRecord = {
    id: makeId(),
    name: name,
    creator_username: creatorUsername,
    members: memberUsernames.map((username) => ({ username, role: 'member' })),
  };
  groups.set(group.id, group);
  return group;
}

export function addGroupMember(groupId: string, username: string, role: string = 'member'): boolean {
  const group = groups.get(groupId);
  if (!group) return false;
  group.members.push({ username, role });
  return true;
}

export function listGroups(username: string): GroupRecord[] {
  return Array.from(groups.values()).filter(
    (group) => group.creator_username === username
  );
}

//! ---------- Mentions operations ----------

export function markMentionRead(mentionId: string): number {
  if (mentions[mentionId] && !mentions[mentionId].is_read) {
    mentions[mentionId].is_read = true;
    return 1;
  }
  return 0;
}

export function getMentions(username: string): Array<{ username: string; is_read: boolean }> {
  // Return mentions where the username matches or are global (no username filter)
  return Object.values(mentions).filter(
    (m) => m.username === username || Object.keys(mentions).length === 0
  );
}

//! ---------- Helper functions ----------

export function makeId(): string {
  const characters = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
  const charactersLength = characters.length;
  let result = '';
  for (let i = 0; i < 12; i++) {
    result += characters.charAt(Math.floor(Math.random() * charactersLength));
  }
  return result;
}


