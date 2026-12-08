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
  /// Server-issued 32-hex id; unique so redelivery is deduplicated.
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
  /// Client-generated id used to dedup optimistic and received messages.
  TextColumn get clientMessageId =>
      text().withDefault(const Constant('')).unique()();
  TextColumn get peerUsername =>
      text().withDefault(const Constant('')).nullable()();
  TextColumn get groupId => text().nullable()();
  /// sending | sent | delivered | failed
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
])
class AppDatabase extends _$AppDatabase {
  /// Pass a platform-specific executor from the app entry point. Keeping the
  /// constructor executor-based avoids `dart:io` in web builds.
  AppDatabase(super.executor);

  @override
  int get schemaVersion => 3;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) => m.createAll(),
        onUpgrade: (m, from, to) async {
          if (from < 2) {
            await m.addColumn(users, users.mlkem768PublicKeyB64);
          }
          if (from < 3) {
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
        },
      );
}
