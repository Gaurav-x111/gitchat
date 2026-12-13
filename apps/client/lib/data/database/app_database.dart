// apps/client/lib/data/database/app_database.dart
// Local SQLite mirror of the Worker schema. Generated code lives in
// app_database.g.dart (run `dart run build_runner build` after editing).
import 'package:drift/drift.dart';

part 'app_database.g.dart';

@DataClassName('DbUser')
class Users extends Table {
  IntColumn get githubId => integer().autoIncrement()();
  TextColumn get username => text().unique()();
  TextColumn get avatarUrl => text().withDefault(const Constant(''))();
  TextColumn get irohNodeId => text().withDefault(const Constant(''))();
  TextColumn get publicKey => text().withDefault(const Constant(''))();
  TextColumn get mlkem768PublicKeyB64 =>
      text().withDefault(const Constant(''))();
  IntColumn get lastSeen => integer().nullable()();
  IntColumn get createdAt => integer()();
}

@TableIndex(name: 'offline_inbox_server_id', columns: {#serverId}, unique: true)
@TableIndex(name: 'offline_inbox_recipient_created',
    columns: {#recipientUsername, #createdAt})
@DataClassName('DbOfflineInbox')
class OfflineInbox extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get serverId => text().withDefault(const Constant(''))();
  TextColumn get recipientUsername => text()();
  TextColumn get senderUsername => text()();
  TextColumn get groupId => text().nullable()();
  TextColumn get encryptedPayload => text()();
  TextColumn get nonce => text().withDefault(const Constant(''))();
  IntColumn get createdAt => integer()();
}

@DataClassName('DbChat')
class Chats extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get title => text()();
  TextColumn get lastMessage => text().withDefault(const Constant(''))();
  IntColumn get lastMessageAt => integer()();
  IntColumn get unreadCount => integer().withDefault(const Constant(0))();
  TextColumn get participantsJson => text().withDefault(const Constant('[]'))();
  IntColumn get createdAt => integer()();
}

@TableIndex(name: 'messages_peer_created', columns: {#peerUsername, #createdAt})
@TableIndex(name: 'messages_group_created', columns: {#groupId, #createdAt})
@TableIndex(name: 'messages_pending', columns: {#deliveryStatus, #nextAttemptAt})
@DataClassName('DbMessage')
class Messages extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get chatId => integer()();
  TextColumn get role => text()();
  TextColumn get content => text()();
  TextColumn get clientMessageId =>
      text().withDefault(const Constant('')).unique()();
  TextColumn get peerUsername =>
      text().withDefault(const Constant('')).nullable()();
  TextColumn get groupId => text().nullable()();
  TextColumn get deliveryStatus =>
      text().withDefault(const Constant('delivered'))();
  TextColumn get serverMessageId => text().nullable()();
  IntColumn get attempts => integer().withDefault(const Constant(0))();
  IntColumn get nextAttemptAt => integer().nullable()();
  TextColumn get localMediaPath => text().nullable()();
  TextColumn get irohBlobTicket => text().nullable()();
  BoolColumn get isSyncedToGitHub =>
      boolean().withDefault(const Constant(false))();
  IntColumn get createdAt => integer()();
  // Edit / reply metadata (schema v5). senderClientId is the peer's
  // clientMessageId embedded in the wire marker on incoming rows, used
  // to match later edit packets to the original bubble.
  IntColumn get editedAt => integer().nullable()();
  TextColumn get replyToClientId => text().nullable()();
  TextColumn get replyToSender => text().nullable()();
  TextColumn get replyToSnippet => text().nullable()();
  TextColumn get senderClientId => text().nullable()();
}

@DataClassName('DbGroup')
class Groups extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get createdBy => text()();
  TextColumn get linkedGitHubRepo => text().nullable()();
  IntColumn get createdAt => integer()();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('DbGroupMember')
class GroupMembers extends Table {
  TextColumn get groupId => text()();
  TextColumn get username => text()();
  TextColumn get role => text().withDefault(const Constant('member'))();
  IntColumn get joinedAt => integer()();

  @override
  Set<Column> get primaryKey => {groupId, username};
}

@DataClassName('DbExplorePost')
class ExplorePosts extends Table {
  TextColumn get id => text()();
  TextColumn get authorUsername => text()();
  TextColumn get content => text()();
  TextColumn get imageUrl => text().nullable()();
  TextColumn get gifUrl => text().nullable()();
  TextColumn get linkMetaJson => text().nullable()();
  IntColumn get createdAt => integer()();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('DbExploreComment')
class ExploreComments extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get postId => text()();
  TextColumn get authorUsername => text()();
  TextColumn get content => text()();
  IntColumn get createdAt => integer()();
}

@DataClassName('DbExploreLike')
class ExploreLikes extends Table {
  TextColumn get postId => text()();
  TextColumn get username => text()();

  @override
  Set<Column> get primaryKey => {postId, username};
}

@DataClassName('DbMention')
class Mentions extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get postId => text()();
  TextColumn get mentionedUsername => text()();
  TextColumn get authorUsername => text()();
  BoolColumn get isRead => boolean().withDefault(const Constant(false))();
  IntColumn get createdAt => integer()();
}

@DataClassName('DbPendingMedia')
class PendingMediaQueue extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get key => text()();
  TextColumn get peerId => text()();
  TextColumn get localPath => text()();
  TextColumn get status => text()();
  IntColumn get createdAt => integer()();
}

@DataClassName('DbBot')
class Bots extends Table {
  TextColumn get login => text()();
  TextColumn get displayName => text()();
  TextColumn get avatarUrl => text().nullable()();
  TextColumn get supportedCommandsJson =>
      text().withDefault(const Constant('[]'))();
  IntColumn get createdAt => integer()();

  @override
  Set<Column> get primaryKey => {login};
}

@TableIndex(
    name: 'bot_threads_user_repo_bot',
    columns: {#username, #repoId, #botLogin},
    unique: true)
@TableIndex(name: 'bot_threads_username_last', columns: {#username, #lastMessageAt})
@DataClassName('DbBotThread')
class BotThreads extends Table {
  TextColumn get id => text()();
  // Local mirror keyed by GitHub username (server user_id stays server-side).
  TextColumn get username => text()();
  IntColumn get repoId => integer()();
  TextColumn get repoFullName => text()();
  TextColumn get botLogin => text().references(Bots, #login)();
  BoolColumn get isMuted => boolean().withDefault(const Constant(false))();
  IntColumn get unreadCount => integer().withDefault(const Constant(0))();
  IntColumn get lastReadAt => integer().nullable()();
  IntColumn get lastMessageAt => integer().nullable()();
  IntColumn get createdAt => integer()();

  @override
  Set<Column> get primaryKey => {id};
}

@TableIndex(
    name: 'bot_messages_thread_cursor',
    columns: {#threadId, #createdAt, #id})
@DataClassName('DbBotMessage')
class BotMessages extends Table {
  TextColumn get id => text()();
  TextColumn get threadId => text().references(BotThreads, #id)();
  TextColumn get botLogin => text()();
  TextColumn get repoFullName => text()();
  TextColumn get kind => text()();
  TextColumn get title => text().nullable()();
  TextColumn get url => text().nullable()();
  IntColumn get number => integer().nullable()();
  TextColumn get state => text().nullable()();
  TextColumn get bodyMd => text().nullable()();
  TextColumn get metaJson => text().nullable()();
  TextColumn get actionsJson => text().withDefault(const Constant('[]'))();
  TextColumn get githubEventId => text().nullable()();
  IntColumn get createdAt => integer()();

  @override
  Set<Column> get primaryKey => {id};
}

@DriftDatabase(tables: [
  Users,
  OfflineInbox,
  Chats,
  Messages,
  Groups,
  GroupMembers,
  ExplorePosts,
  ExploreComments,
  ExploreLikes,
  Mentions,
  PendingMediaQueue,
  Bots,
  BotThreads,
  BotMessages,
])
class AppDatabase extends _$AppDatabase {
  /// Pass a platform-specific executor from the app entry point. Keeping the
  /// constructor executor-based avoids `dart:io` in web builds.
  AppDatabase(super.executor);

  @override
  int get schemaVersion => 5;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) => m.createAll(),
        onUpgrade: (m, from, to) async {
          if (from < 1) {
            // from 0 to 1: original schema
          }
          if (from < 2) {
            // from 1 to 2: add mlkem768PublicKeyB64 to users
            await m.addColumn(users, users.mlkem768PublicKeyB64);
          }
          if (from < 3) {
            // from 2 to 3: add serverId/nonce to offlineInbox + new message columns
            await m.addColumn(offlineInbox, offlineInbox.serverId);
            await m.addColumn(offlineInbox, offlineInbox.nonce);
            await m.addColumn(messages, messages.clientMessageId);
            await m.addColumn(messages, messages.peerUsername);
            await m.addColumn(messages, messages.groupId);
            await m.addColumn(messages, messages.deliveryStatus);
            await m.addColumn(messages, messages.serverMessageId);
            await m.addColumn(messages, messages.attempts);
            await m.addColumn(messages, messages.nextAttemptAt);
            await m.createIndex(offlineInboxServerId);
            await m.createIndex(offlineInboxRecipientCreated);
            await m.createIndex(messagesPeerCreated);
            await m.createIndex(messagesGroupCreated);
            await m.createIndex(messagesPending);
          }
          if (from < 4) {
            // from 3 to 4: GitHub Bots local mirror (bot_threads/bot_messages
            // plus the bots registry cache). Server-only tables (installations,
            // user_repo_links, bot_tokens, webhook_deliveries) deliberately have
            // no client copy: live delivery is a server concern and tokens must
            // never be stored on the client. Existing rows are untouched.
            await m.createTable(bots);
            await m.createTable(botThreads);
            await m.createTable(botMessages);
            await m.createIndex(botThreadsUserRepoBot);
            await m.createIndex(botThreadsUsernameLast);
            await m.createIndex(botMessagesThreadCursor);
          }
          if (from < 5) {
            // from 4 to 5: message edit/reply metadata.
            await m.addColumn(messages, messages.editedAt);
            await m.addColumn(messages, messages.replyToClientId);
            await m.addColumn(messages, messages.replyToSender);
            await m.addColumn(messages, messages.replyToSnippet);
            await m.addColumn(messages, messages.senderClientId);
          }
        },
      );
}