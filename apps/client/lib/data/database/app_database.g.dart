// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'app_database.dart';

// ignore_for_file: type=lint
class $UsersTable extends Users with TableInfo<$UsersTable, DbUser> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $UsersTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _githubIdMeta =
      const VerificationMeta('githubId');
  @override
  late final GeneratedColumn<int> githubId = GeneratedColumn<int>(
      'github_id', aliasedName, false,
      hasAutoIncrement: true,
      type: DriftSqlType.int,
      requiredDuringInsert: false,
      defaultConstraints:
          GeneratedColumn.constraintIsAlways('PRIMARY KEY AUTOINCREMENT'));
  static const VerificationMeta _usernameMeta =
      const VerificationMeta('username');
  @override
  late final GeneratedColumn<String> username = GeneratedColumn<String>(
      'username', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: true,
      defaultConstraints: GeneratedColumn.constraintIsAlways('UNIQUE'));
  static const VerificationMeta _avatarUrlMeta =
      const VerificationMeta('avatarUrl');
  @override
  late final GeneratedColumn<String> avatarUrl = GeneratedColumn<String>(
      'avatar_url', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant(''));
  static const VerificationMeta _irohNodeIdMeta =
      const VerificationMeta('irohNodeId');
  @override
  late final GeneratedColumn<String> irohNodeId = GeneratedColumn<String>(
      'iroh_node_id', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant(''));
  static const VerificationMeta _publicKeyMeta =
      const VerificationMeta('publicKey');
  @override
  late final GeneratedColumn<String> publicKey = GeneratedColumn<String>(
      'public_key', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant(''));
  static const VerificationMeta _mlkem768PublicKeyB64Meta =
      const VerificationMeta('mlkem768PublicKeyB64');
  @override
  late final GeneratedColumn<String> mlkem768PublicKeyB64 =
      GeneratedColumn<String>('mlkem768_public_key_b64', aliasedName, false,
          type: DriftSqlType.string,
          requiredDuringInsert: false,
          defaultValue: const Constant(''));
  static const VerificationMeta _lastSeenMeta =
      const VerificationMeta('lastSeen');
  @override
  late final GeneratedColumn<int> lastSeen = GeneratedColumn<int>(
      'last_seen', aliasedName, true,
      type: DriftSqlType.int, requiredDuringInsert: false);
  static const VerificationMeta _createdAtMeta =
      const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<int> createdAt = GeneratedColumn<int>(
      'created_at', aliasedName, false,
      type: DriftSqlType.int, requiredDuringInsert: true);
  @override
  List<GeneratedColumn> get $columns => [
        githubId,
        username,
        avatarUrl,
        irohNodeId,
        publicKey,
        mlkem768PublicKeyB64,
        lastSeen,
        createdAt
      ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'users';
  @override
  VerificationContext validateIntegrity(Insertable<DbUser> instance,
      {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('github_id')) {
      context.handle(_githubIdMeta,
          githubId.isAcceptableOrUnknown(data['github_id']!, _githubIdMeta));
    }
    if (data.containsKey('username')) {
      context.handle(_usernameMeta,
          username.isAcceptableOrUnknown(data['username']!, _usernameMeta));
    } else if (isInserting) {
      context.missing(_usernameMeta);
    }
    if (data.containsKey('avatar_url')) {
      context.handle(_avatarUrlMeta,
          avatarUrl.isAcceptableOrUnknown(data['avatar_url']!, _avatarUrlMeta));
    }
    if (data.containsKey('iroh_node_id')) {
      context.handle(
          _irohNodeIdMeta,
          irohNodeId.isAcceptableOrUnknown(
              data['iroh_node_id']!, _irohNodeIdMeta));
    }
    if (data.containsKey('public_key')) {
      context.handle(_publicKeyMeta,
          publicKey.isAcceptableOrUnknown(data['public_key']!, _publicKeyMeta));
    }
    if (data.containsKey('mlkem768_public_key_b64')) {
      context.handle(
          _mlkem768PublicKeyB64Meta,
          mlkem768PublicKeyB64.isAcceptableOrUnknown(
              data['mlkem768_public_key_b64']!, _mlkem768PublicKeyB64Meta));
    }
    if (data.containsKey('last_seen')) {
      context.handle(_lastSeenMeta,
          lastSeen.isAcceptableOrUnknown(data['last_seen']!, _lastSeenMeta));
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta,
          createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {githubId};
  @override
  DbUser map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return DbUser(
      githubId: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}github_id'])!,
      username: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}username'])!,
      avatarUrl: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}avatar_url'])!,
      irohNodeId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}iroh_node_id'])!,
      publicKey: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}public_key'])!,
      mlkem768PublicKeyB64: attachedDatabase.typeMapping.read(
          DriftSqlType.string,
          data['${effectivePrefix}mlkem768_public_key_b64'])!,
      lastSeen: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}last_seen']),
      createdAt: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}created_at'])!,
    );
  }

  @override
  $UsersTable createAlias(String alias) {
    return $UsersTable(attachedDatabase, alias);
  }
}

class DbUser extends DataClass implements Insertable<DbUser> {
  final int githubId;
  final String username;
  final String avatarUrl;
  final String irohNodeId;
  final String publicKey;
  final String mlkem768PublicKeyB64;
  final int? lastSeen;
  final int createdAt;
  const DbUser(
      {required this.githubId,
      required this.username,
      required this.avatarUrl,
      required this.irohNodeId,
      required this.publicKey,
      required this.mlkem768PublicKeyB64,
      this.lastSeen,
      required this.createdAt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['github_id'] = Variable<int>(githubId);
    map['username'] = Variable<String>(username);
    map['avatar_url'] = Variable<String>(avatarUrl);
    map['iroh_node_id'] = Variable<String>(irohNodeId);
    map['public_key'] = Variable<String>(publicKey);
    map['mlkem768_public_key_b64'] = Variable<String>(mlkem768PublicKeyB64);
    if (!nullToAbsent || lastSeen != null) {
      map['last_seen'] = Variable<int>(lastSeen);
    }
    map['created_at'] = Variable<int>(createdAt);
    return map;
  }

  UsersCompanion toCompanion(bool nullToAbsent) {
    return UsersCompanion(
      githubId: Value(githubId),
      username: Value(username),
      avatarUrl: Value(avatarUrl),
      irohNodeId: Value(irohNodeId),
      publicKey: Value(publicKey),
      mlkem768PublicKeyB64: Value(mlkem768PublicKeyB64),
      lastSeen: lastSeen == null && nullToAbsent
          ? const Value.absent()
          : Value(lastSeen),
      createdAt: Value(createdAt),
    );
  }

  factory DbUser.fromJson(Map<String, dynamic> json,
      {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return DbUser(
      githubId: serializer.fromJson<int>(json['githubId']),
      username: serializer.fromJson<String>(json['username']),
      avatarUrl: serializer.fromJson<String>(json['avatarUrl']),
      irohNodeId: serializer.fromJson<String>(json['irohNodeId']),
      publicKey: serializer.fromJson<String>(json['publicKey']),
      mlkem768PublicKeyB64:
          serializer.fromJson<String>(json['mlkem768PublicKeyB64']),
      lastSeen: serializer.fromJson<int?>(json['lastSeen']),
      createdAt: serializer.fromJson<int>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'githubId': serializer.toJson<int>(githubId),
      'username': serializer.toJson<String>(username),
      'avatarUrl': serializer.toJson<String>(avatarUrl),
      'irohNodeId': serializer.toJson<String>(irohNodeId),
      'publicKey': serializer.toJson<String>(publicKey),
      'mlkem768PublicKeyB64': serializer.toJson<String>(mlkem768PublicKeyB64),
      'lastSeen': serializer.toJson<int?>(lastSeen),
      'createdAt': serializer.toJson<int>(createdAt),
    };
  }

  DbUser copyWith(
          {int? githubId,
          String? username,
          String? avatarUrl,
          String? irohNodeId,
          String? publicKey,
          String? mlkem768PublicKeyB64,
          Value<int?> lastSeen = const Value.absent(),
          int? createdAt}) =>
      DbUser(
        githubId: githubId ?? this.githubId,
        username: username ?? this.username,
        avatarUrl: avatarUrl ?? this.avatarUrl,
        irohNodeId: irohNodeId ?? this.irohNodeId,
        publicKey: publicKey ?? this.publicKey,
        mlkem768PublicKeyB64: mlkem768PublicKeyB64 ?? this.mlkem768PublicKeyB64,
        lastSeen: lastSeen.present ? lastSeen.value : this.lastSeen,
        createdAt: createdAt ?? this.createdAt,
      );
  DbUser copyWithCompanion(UsersCompanion data) {
    return DbUser(
      githubId: data.githubId.present ? data.githubId.value : this.githubId,
      username: data.username.present ? data.username.value : this.username,
      avatarUrl: data.avatarUrl.present ? data.avatarUrl.value : this.avatarUrl,
      irohNodeId:
          data.irohNodeId.present ? data.irohNodeId.value : this.irohNodeId,
      publicKey: data.publicKey.present ? data.publicKey.value : this.publicKey,
      mlkem768PublicKeyB64: data.mlkem768PublicKeyB64.present
          ? data.mlkem768PublicKeyB64.value
          : this.mlkem768PublicKeyB64,
      lastSeen: data.lastSeen.present ? data.lastSeen.value : this.lastSeen,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('DbUser(')
          ..write('githubId: $githubId, ')
          ..write('username: $username, ')
          ..write('avatarUrl: $avatarUrl, ')
          ..write('irohNodeId: $irohNodeId, ')
          ..write('publicKey: $publicKey, ')
          ..write('mlkem768PublicKeyB64: $mlkem768PublicKeyB64, ')
          ..write('lastSeen: $lastSeen, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(githubId, username, avatarUrl, irohNodeId,
      publicKey, mlkem768PublicKeyB64, lastSeen, createdAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is DbUser &&
          other.githubId == this.githubId &&
          other.username == this.username &&
          other.avatarUrl == this.avatarUrl &&
          other.irohNodeId == this.irohNodeId &&
          other.publicKey == this.publicKey &&
          other.mlkem768PublicKeyB64 == this.mlkem768PublicKeyB64 &&
          other.lastSeen == this.lastSeen &&
          other.createdAt == this.createdAt);
}

class UsersCompanion extends UpdateCompanion<DbUser> {
  final Value<int> githubId;
  final Value<String> username;
  final Value<String> avatarUrl;
  final Value<String> irohNodeId;
  final Value<String> publicKey;
  final Value<String> mlkem768PublicKeyB64;
  final Value<int?> lastSeen;
  final Value<int> createdAt;
  const UsersCompanion({
    this.githubId = const Value.absent(),
    this.username = const Value.absent(),
    this.avatarUrl = const Value.absent(),
    this.irohNodeId = const Value.absent(),
    this.publicKey = const Value.absent(),
    this.mlkem768PublicKeyB64 = const Value.absent(),
    this.lastSeen = const Value.absent(),
    this.createdAt = const Value.absent(),
  });
  UsersCompanion.insert({
    this.githubId = const Value.absent(),
    required String username,
    this.avatarUrl = const Value.absent(),
    this.irohNodeId = const Value.absent(),
    this.publicKey = const Value.absent(),
    this.mlkem768PublicKeyB64 = const Value.absent(),
    this.lastSeen = const Value.absent(),
    required int createdAt,
  })  : username = Value(username),
        createdAt = Value(createdAt);
  static Insertable<DbUser> custom({
    Expression<int>? githubId,
    Expression<String>? username,
    Expression<String>? avatarUrl,
    Expression<String>? irohNodeId,
    Expression<String>? publicKey,
    Expression<String>? mlkem768PublicKeyB64,
    Expression<int>? lastSeen,
    Expression<int>? createdAt,
  }) {
    return RawValuesInsertable({
      if (githubId != null) 'github_id': githubId,
      if (username != null) 'username': username,
      if (avatarUrl != null) 'avatar_url': avatarUrl,
      if (irohNodeId != null) 'iroh_node_id': irohNodeId,
      if (publicKey != null) 'public_key': publicKey,
      if (mlkem768PublicKeyB64 != null)
        'mlkem768_public_key_b64': mlkem768PublicKeyB64,
      if (lastSeen != null) 'last_seen': lastSeen,
      if (createdAt != null) 'created_at': createdAt,
    });
  }

  UsersCompanion copyWith(
      {Value<int>? githubId,
      Value<String>? username,
      Value<String>? avatarUrl,
      Value<String>? irohNodeId,
      Value<String>? publicKey,
      Value<String>? mlkem768PublicKeyB64,
      Value<int?>? lastSeen,
      Value<int>? createdAt}) {
    return UsersCompanion(
      githubId: githubId ?? this.githubId,
      username: username ?? this.username,
      avatarUrl: avatarUrl ?? this.avatarUrl,
      irohNodeId: irohNodeId ?? this.irohNodeId,
      publicKey: publicKey ?? this.publicKey,
      mlkem768PublicKeyB64: mlkem768PublicKeyB64 ?? this.mlkem768PublicKeyB64,
      lastSeen: lastSeen ?? this.lastSeen,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (githubId.present) {
      map['github_id'] = Variable<int>(githubId.value);
    }
    if (username.present) {
      map['username'] = Variable<String>(username.value);
    }
    if (avatarUrl.present) {
      map['avatar_url'] = Variable<String>(avatarUrl.value);
    }
    if (irohNodeId.present) {
      map['iroh_node_id'] = Variable<String>(irohNodeId.value);
    }
    if (publicKey.present) {
      map['public_key'] = Variable<String>(publicKey.value);
    }
    if (mlkem768PublicKeyB64.present) {
      map['mlkem768_public_key_b64'] =
          Variable<String>(mlkem768PublicKeyB64.value);
    }
    if (lastSeen.present) {
      map['last_seen'] = Variable<int>(lastSeen.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<int>(createdAt.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('UsersCompanion(')
          ..write('githubId: $githubId, ')
          ..write('username: $username, ')
          ..write('avatarUrl: $avatarUrl, ')
          ..write('irohNodeId: $irohNodeId, ')
          ..write('publicKey: $publicKey, ')
          ..write('mlkem768PublicKeyB64: $mlkem768PublicKeyB64, ')
          ..write('lastSeen: $lastSeen, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }
}

class $OfflineInboxTable extends OfflineInbox
    with TableInfo<$OfflineInboxTable, DbOfflineInbox> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $OfflineInboxTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
      'id', aliasedName, false,
      hasAutoIncrement: true,
      type: DriftSqlType.int,
      requiredDuringInsert: false,
      defaultConstraints:
          GeneratedColumn.constraintIsAlways('PRIMARY KEY AUTOINCREMENT'));
  static const VerificationMeta _serverIdMeta =
      const VerificationMeta('serverId');
  @override
  late final GeneratedColumn<String> serverId = GeneratedColumn<String>(
      'server_id', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant(''));
  static const VerificationMeta _recipientUsernameMeta =
      const VerificationMeta('recipientUsername');
  @override
  late final GeneratedColumn<String> recipientUsername =
      GeneratedColumn<String>('recipient_username', aliasedName, false,
          type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _senderUsernameMeta =
      const VerificationMeta('senderUsername');
  @override
  late final GeneratedColumn<String> senderUsername = GeneratedColumn<String>(
      'sender_username', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _groupIdMeta =
      const VerificationMeta('groupId');
  @override
  late final GeneratedColumn<String> groupId = GeneratedColumn<String>(
      'group_id', aliasedName, true,
      type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _encryptedPayloadMeta =
      const VerificationMeta('encryptedPayload');
  @override
  late final GeneratedColumn<String> encryptedPayload = GeneratedColumn<String>(
      'encrypted_payload', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _nonceMeta = const VerificationMeta('nonce');
  @override
  late final GeneratedColumn<String> nonce = GeneratedColumn<String>(
      'nonce', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant(''));
  static const VerificationMeta _createdAtMeta =
      const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<int> createdAt = GeneratedColumn<int>(
      'created_at', aliasedName, false,
      type: DriftSqlType.int, requiredDuringInsert: true);
  @override
  List<GeneratedColumn> get $columns => [
        id,
        serverId,
        recipientUsername,
        senderUsername,
        groupId,
        encryptedPayload,
        nonce,
        createdAt
      ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'offline_inbox';
  @override
  VerificationContext validateIntegrity(Insertable<DbOfflineInbox> instance,
      {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('server_id')) {
      context.handle(_serverIdMeta,
          serverId.isAcceptableOrUnknown(data['server_id']!, _serverIdMeta));
    }
    if (data.containsKey('recipient_username')) {
      context.handle(
          _recipientUsernameMeta,
          recipientUsername.isAcceptableOrUnknown(
              data['recipient_username']!, _recipientUsernameMeta));
    } else if (isInserting) {
      context.missing(_recipientUsernameMeta);
    }
    if (data.containsKey('sender_username')) {
      context.handle(
          _senderUsernameMeta,
          senderUsername.isAcceptableOrUnknown(
              data['sender_username']!, _senderUsernameMeta));
    } else if (isInserting) {
      context.missing(_senderUsernameMeta);
    }
    if (data.containsKey('group_id')) {
      context.handle(_groupIdMeta,
          groupId.isAcceptableOrUnknown(data['group_id']!, _groupIdMeta));
    }
    if (data.containsKey('encrypted_payload')) {
      context.handle(
          _encryptedPayloadMeta,
          encryptedPayload.isAcceptableOrUnknown(
              data['encrypted_payload']!, _encryptedPayloadMeta));
    } else if (isInserting) {
      context.missing(_encryptedPayloadMeta);
    }
    if (data.containsKey('nonce')) {
      context.handle(
          _nonceMeta, nonce.isAcceptableOrUnknown(data['nonce']!, _nonceMeta));
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta,
          createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  DbOfflineInbox map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return DbOfflineInbox(
      id: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}id'])!,
      serverId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}server_id'])!,
      recipientUsername: attachedDatabase.typeMapping.read(
          DriftSqlType.string, data['${effectivePrefix}recipient_username'])!,
      senderUsername: attachedDatabase.typeMapping.read(
          DriftSqlType.string, data['${effectivePrefix}sender_username'])!,
      groupId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}group_id']),
      encryptedPayload: attachedDatabase.typeMapping.read(
          DriftSqlType.string, data['${effectivePrefix}encrypted_payload'])!,
      nonce: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}nonce'])!,
      createdAt: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}created_at'])!,
    );
  }

  @override
  $OfflineInboxTable createAlias(String alias) {
    return $OfflineInboxTable(attachedDatabase, alias);
  }
}

class DbOfflineInbox extends DataClass implements Insertable<DbOfflineInbox> {
  final int id;

  /// Server-issued 32-hex id; unique so redelivery is deduplicated.
  final String serverId;
  final String recipientUsername;
  final String senderUsername;
  final String? groupId;
  final String encryptedPayload;
  final String nonce;
  final int createdAt;
  const DbOfflineInbox(
      {required this.id,
      required this.serverId,
      required this.recipientUsername,
      required this.senderUsername,
      this.groupId,
      required this.encryptedPayload,
      required this.nonce,
      required this.createdAt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['server_id'] = Variable<String>(serverId);
    map['recipient_username'] = Variable<String>(recipientUsername);
    map['sender_username'] = Variable<String>(senderUsername);
    if (!nullToAbsent || groupId != null) {
      map['group_id'] = Variable<String>(groupId);
    }
    map['encrypted_payload'] = Variable<String>(encryptedPayload);
    map['nonce'] = Variable<String>(nonce);
    map['created_at'] = Variable<int>(createdAt);
    return map;
  }

  OfflineInboxCompanion toCompanion(bool nullToAbsent) {
    return OfflineInboxCompanion(
      id: Value(id),
      serverId: Value(serverId),
      recipientUsername: Value(recipientUsername),
      senderUsername: Value(senderUsername),
      groupId: groupId == null && nullToAbsent
          ? const Value.absent()
          : Value(groupId),
      encryptedPayload: Value(encryptedPayload),
      nonce: Value(nonce),
      createdAt: Value(createdAt),
    );
  }

  factory DbOfflineInbox.fromJson(Map<String, dynamic> json,
      {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return DbOfflineInbox(
      id: serializer.fromJson<int>(json['id']),
      serverId: serializer.fromJson<String>(json['serverId']),
      recipientUsername: serializer.fromJson<String>(json['recipientUsername']),
      senderUsername: serializer.fromJson<String>(json['senderUsername']),
      groupId: serializer.fromJson<String?>(json['groupId']),
      encryptedPayload: serializer.fromJson<String>(json['encryptedPayload']),
      nonce: serializer.fromJson<String>(json['nonce']),
      createdAt: serializer.fromJson<int>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'serverId': serializer.toJson<String>(serverId),
      'recipientUsername': serializer.toJson<String>(recipientUsername),
      'senderUsername': serializer.toJson<String>(senderUsername),
      'groupId': serializer.toJson<String?>(groupId),
      'encryptedPayload': serializer.toJson<String>(encryptedPayload),
      'nonce': serializer.toJson<String>(nonce),
      'createdAt': serializer.toJson<int>(createdAt),
    };
  }

  DbOfflineInbox copyWith(
          {int? id,
          String? serverId,
          String? recipientUsername,
          String? senderUsername,
          Value<String?> groupId = const Value.absent(),
          String? encryptedPayload,
          String? nonce,
          int? createdAt}) =>
      DbOfflineInbox(
        id: id ?? this.id,
        serverId: serverId ?? this.serverId,
        recipientUsername: recipientUsername ?? this.recipientUsername,
        senderUsername: senderUsername ?? this.senderUsername,
        groupId: groupId.present ? groupId.value : this.groupId,
        encryptedPayload: encryptedPayload ?? this.encryptedPayload,
        nonce: nonce ?? this.nonce,
        createdAt: createdAt ?? this.createdAt,
      );
  DbOfflineInbox copyWithCompanion(OfflineInboxCompanion data) {
    return DbOfflineInbox(
      id: data.id.present ? data.id.value : this.id,
      serverId: data.serverId.present ? data.serverId.value : this.serverId,
      recipientUsername: data.recipientUsername.present
          ? data.recipientUsername.value
          : this.recipientUsername,
      senderUsername: data.senderUsername.present
          ? data.senderUsername.value
          : this.senderUsername,
      groupId: data.groupId.present ? data.groupId.value : this.groupId,
      encryptedPayload: data.encryptedPayload.present
          ? data.encryptedPayload.value
          : this.encryptedPayload,
      nonce: data.nonce.present ? data.nonce.value : this.nonce,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('DbOfflineInbox(')
          ..write('id: $id, ')
          ..write('serverId: $serverId, ')
          ..write('recipientUsername: $recipientUsername, ')
          ..write('senderUsername: $senderUsername, ')
          ..write('groupId: $groupId, ')
          ..write('encryptedPayload: $encryptedPayload, ')
          ..write('nonce: $nonce, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, serverId, recipientUsername,
      senderUsername, groupId, encryptedPayload, nonce, createdAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is DbOfflineInbox &&
          other.id == this.id &&
          other.serverId == this.serverId &&
          other.recipientUsername == this.recipientUsername &&
          other.senderUsername == this.senderUsername &&
          other.groupId == this.groupId &&
          other.encryptedPayload == this.encryptedPayload &&
          other.nonce == this.nonce &&
          other.createdAt == this.createdAt);
}

class OfflineInboxCompanion extends UpdateCompanion<DbOfflineInbox> {
  final Value<int> id;
  final Value<String> serverId;
  final Value<String> recipientUsername;
  final Value<String> senderUsername;
  final Value<String?> groupId;
  final Value<String> encryptedPayload;
  final Value<String> nonce;
  final Value<int> createdAt;
  const OfflineInboxCompanion({
    this.id = const Value.absent(),
    this.serverId = const Value.absent(),
    this.recipientUsername = const Value.absent(),
    this.senderUsername = const Value.absent(),
    this.groupId = const Value.absent(),
    this.encryptedPayload = const Value.absent(),
    this.nonce = const Value.absent(),
    this.createdAt = const Value.absent(),
  });
  OfflineInboxCompanion.insert({
    this.id = const Value.absent(),
    this.serverId = const Value.absent(),
    required String recipientUsername,
    required String senderUsername,
    this.groupId = const Value.absent(),
    required String encryptedPayload,
    this.nonce = const Value.absent(),
    required int createdAt,
  })  : recipientUsername = Value(recipientUsername),
        senderUsername = Value(senderUsername),
        encryptedPayload = Value(encryptedPayload),
        createdAt = Value(createdAt);
  static Insertable<DbOfflineInbox> custom({
    Expression<int>? id,
    Expression<String>? serverId,
    Expression<String>? recipientUsername,
    Expression<String>? senderUsername,
    Expression<String>? groupId,
    Expression<String>? encryptedPayload,
    Expression<String>? nonce,
    Expression<int>? createdAt,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (serverId != null) 'server_id': serverId,
      if (recipientUsername != null) 'recipient_username': recipientUsername,
      if (senderUsername != null) 'sender_username': senderUsername,
      if (groupId != null) 'group_id': groupId,
      if (encryptedPayload != null) 'encrypted_payload': encryptedPayload,
      if (nonce != null) 'nonce': nonce,
      if (createdAt != null) 'created_at': createdAt,
    });
  }

  OfflineInboxCompanion copyWith(
      {Value<int>? id,
      Value<String>? serverId,
      Value<String>? recipientUsername,
      Value<String>? senderUsername,
      Value<String?>? groupId,
      Value<String>? encryptedPayload,
      Value<String>? nonce,
      Value<int>? createdAt}) {
    return OfflineInboxCompanion(
      id: id ?? this.id,
      serverId: serverId ?? this.serverId,
      recipientUsername: recipientUsername ?? this.recipientUsername,
      senderUsername: senderUsername ?? this.senderUsername,
      groupId: groupId ?? this.groupId,
      encryptedPayload: encryptedPayload ?? this.encryptedPayload,
      nonce: nonce ?? this.nonce,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (serverId.present) {
      map['server_id'] = Variable<String>(serverId.value);
    }
    if (recipientUsername.present) {
      map['recipient_username'] = Variable<String>(recipientUsername.value);
    }
    if (senderUsername.present) {
      map['sender_username'] = Variable<String>(senderUsername.value);
    }
    if (groupId.present) {
      map['group_id'] = Variable<String>(groupId.value);
    }
    if (encryptedPayload.present) {
      map['encrypted_payload'] = Variable<String>(encryptedPayload.value);
    }
    if (nonce.present) {
      map['nonce'] = Variable<String>(nonce.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<int>(createdAt.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('OfflineInboxCompanion(')
          ..write('id: $id, ')
          ..write('serverId: $serverId, ')
          ..write('recipientUsername: $recipientUsername, ')
          ..write('senderUsername: $senderUsername, ')
          ..write('groupId: $groupId, ')
          ..write('encryptedPayload: $encryptedPayload, ')
          ..write('nonce: $nonce, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }
}

class $ChatsTable extends Chats with TableInfo<$ChatsTable, DbChat> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ChatsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
      'id', aliasedName, false,
      hasAutoIncrement: true,
      type: DriftSqlType.int,
      requiredDuringInsert: false,
      defaultConstraints:
          GeneratedColumn.constraintIsAlways('PRIMARY KEY AUTOINCREMENT'));
  static const VerificationMeta _titleMeta = const VerificationMeta('title');
  @override
  late final GeneratedColumn<String> title = GeneratedColumn<String>(
      'title', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _lastMessageMeta =
      const VerificationMeta('lastMessage');
  @override
  late final GeneratedColumn<String> lastMessage = GeneratedColumn<String>(
      'last_message', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant(''));
  static const VerificationMeta _lastMessageAtMeta =
      const VerificationMeta('lastMessageAt');
  @override
  late final GeneratedColumn<int> lastMessageAt = GeneratedColumn<int>(
      'last_message_at', aliasedName, false,
      type: DriftSqlType.int, requiredDuringInsert: true);
  static const VerificationMeta _unreadCountMeta =
      const VerificationMeta('unreadCount');
  @override
  late final GeneratedColumn<int> unreadCount = GeneratedColumn<int>(
      'unread_count', aliasedName, false,
      type: DriftSqlType.int,
      requiredDuringInsert: false,
      defaultValue: const Constant(0));
  static const VerificationMeta _participantsJsonMeta =
      const VerificationMeta('participantsJson');
  @override
  late final GeneratedColumn<String> participantsJson = GeneratedColumn<String>(
      'participants_json', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant('[]'));
  static const VerificationMeta _createdAtMeta =
      const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<int> createdAt = GeneratedColumn<int>(
      'created_at', aliasedName, false,
      type: DriftSqlType.int, requiredDuringInsert: true);
  @override
  List<GeneratedColumn> get $columns => [
        id,
        title,
        lastMessage,
        lastMessageAt,
        unreadCount,
        participantsJson,
        createdAt
      ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'chats';
  @override
  VerificationContext validateIntegrity(Insertable<DbChat> instance,
      {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('title')) {
      context.handle(
          _titleMeta, title.isAcceptableOrUnknown(data['title']!, _titleMeta));
    } else if (isInserting) {
      context.missing(_titleMeta);
    }
    if (data.containsKey('last_message')) {
      context.handle(
          _lastMessageMeta,
          lastMessage.isAcceptableOrUnknown(
              data['last_message']!, _lastMessageMeta));
    }
    if (data.containsKey('last_message_at')) {
      context.handle(
          _lastMessageAtMeta,
          lastMessageAt.isAcceptableOrUnknown(
              data['last_message_at']!, _lastMessageAtMeta));
    } else if (isInserting) {
      context.missing(_lastMessageAtMeta);
    }
    if (data.containsKey('unread_count')) {
      context.handle(
          _unreadCountMeta,
          unreadCount.isAcceptableOrUnknown(
              data['unread_count']!, _unreadCountMeta));
    }
    if (data.containsKey('participants_json')) {
      context.handle(
          _participantsJsonMeta,
          participantsJson.isAcceptableOrUnknown(
              data['participants_json']!, _participantsJsonMeta));
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta,
          createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  DbChat map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return DbChat(
      id: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}id'])!,
      title: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}title'])!,
      lastMessage: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}last_message'])!,
      lastMessageAt: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}last_message_at'])!,
      unreadCount: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}unread_count'])!,
      participantsJson: attachedDatabase.typeMapping.read(
          DriftSqlType.string, data['${effectivePrefix}participants_json'])!,
      createdAt: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}created_at'])!,
    );
  }

  @override
  $ChatsTable createAlias(String alias) {
    return $ChatsTable(attachedDatabase, alias);
  }
}

class DbChat extends DataClass implements Insertable<DbChat> {
  final int id;
  final String title;
  final String lastMessage;
  final int lastMessageAt;
  final int unreadCount;
  final String participantsJson;
  final int createdAt;
  const DbChat(
      {required this.id,
      required this.title,
      required this.lastMessage,
      required this.lastMessageAt,
      required this.unreadCount,
      required this.participantsJson,
      required this.createdAt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['title'] = Variable<String>(title);
    map['last_message'] = Variable<String>(lastMessage);
    map['last_message_at'] = Variable<int>(lastMessageAt);
    map['unread_count'] = Variable<int>(unreadCount);
    map['participants_json'] = Variable<String>(participantsJson);
    map['created_at'] = Variable<int>(createdAt);
    return map;
  }

  ChatsCompanion toCompanion(bool nullToAbsent) {
    return ChatsCompanion(
      id: Value(id),
      title: Value(title),
      lastMessage: Value(lastMessage),
      lastMessageAt: Value(lastMessageAt),
      unreadCount: Value(unreadCount),
      participantsJson: Value(participantsJson),
      createdAt: Value(createdAt),
    );
  }

  factory DbChat.fromJson(Map<String, dynamic> json,
      {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return DbChat(
      id: serializer.fromJson<int>(json['id']),
      title: serializer.fromJson<String>(json['title']),
      lastMessage: serializer.fromJson<String>(json['lastMessage']),
      lastMessageAt: serializer.fromJson<int>(json['lastMessageAt']),
      unreadCount: serializer.fromJson<int>(json['unreadCount']),
      participantsJson: serializer.fromJson<String>(json['participantsJson']),
      createdAt: serializer.fromJson<int>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'title': serializer.toJson<String>(title),
      'lastMessage': serializer.toJson<String>(lastMessage),
      'lastMessageAt': serializer.toJson<int>(lastMessageAt),
      'unreadCount': serializer.toJson<int>(unreadCount),
      'participantsJson': serializer.toJson<String>(participantsJson),
      'createdAt': serializer.toJson<int>(createdAt),
    };
  }

  DbChat copyWith(
          {int? id,
          String? title,
          String? lastMessage,
          int? lastMessageAt,
          int? unreadCount,
          String? participantsJson,
          int? createdAt}) =>
      DbChat(
        id: id ?? this.id,
        title: title ?? this.title,
        lastMessage: lastMessage ?? this.lastMessage,
        lastMessageAt: lastMessageAt ?? this.lastMessageAt,
        unreadCount: unreadCount ?? this.unreadCount,
        participantsJson: participantsJson ?? this.participantsJson,
        createdAt: createdAt ?? this.createdAt,
      );
  DbChat copyWithCompanion(ChatsCompanion data) {
    return DbChat(
      id: data.id.present ? data.id.value : this.id,
      title: data.title.present ? data.title.value : this.title,
      lastMessage:
          data.lastMessage.present ? data.lastMessage.value : this.lastMessage,
      lastMessageAt: data.lastMessageAt.present
          ? data.lastMessageAt.value
          : this.lastMessageAt,
      unreadCount:
          data.unreadCount.present ? data.unreadCount.value : this.unreadCount,
      participantsJson: data.participantsJson.present
          ? data.participantsJson.value
          : this.participantsJson,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('DbChat(')
          ..write('id: $id, ')
          ..write('title: $title, ')
          ..write('lastMessage: $lastMessage, ')
          ..write('lastMessageAt: $lastMessageAt, ')
          ..write('unreadCount: $unreadCount, ')
          ..write('participantsJson: $participantsJson, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, title, lastMessage, lastMessageAt,
      unreadCount, participantsJson, createdAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is DbChat &&
          other.id == this.id &&
          other.title == this.title &&
          other.lastMessage == this.lastMessage &&
          other.lastMessageAt == this.lastMessageAt &&
          other.unreadCount == this.unreadCount &&
          other.participantsJson == this.participantsJson &&
          other.createdAt == this.createdAt);
}

class ChatsCompanion extends UpdateCompanion<DbChat> {
  final Value<int> id;
  final Value<String> title;
  final Value<String> lastMessage;
  final Value<int> lastMessageAt;
  final Value<int> unreadCount;
  final Value<String> participantsJson;
  final Value<int> createdAt;
  const ChatsCompanion({
    this.id = const Value.absent(),
    this.title = const Value.absent(),
    this.lastMessage = const Value.absent(),
    this.lastMessageAt = const Value.absent(),
    this.unreadCount = const Value.absent(),
    this.participantsJson = const Value.absent(),
    this.createdAt = const Value.absent(),
  });
  ChatsCompanion.insert({
    this.id = const Value.absent(),
    required String title,
    this.lastMessage = const Value.absent(),
    required int lastMessageAt,
    this.unreadCount = const Value.absent(),
    this.participantsJson = const Value.absent(),
    required int createdAt,
  })  : title = Value(title),
        lastMessageAt = Value(lastMessageAt),
        createdAt = Value(createdAt);
  static Insertable<DbChat> custom({
    Expression<int>? id,
    Expression<String>? title,
    Expression<String>? lastMessage,
    Expression<int>? lastMessageAt,
    Expression<int>? unreadCount,
    Expression<String>? participantsJson,
    Expression<int>? createdAt,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (title != null) 'title': title,
      if (lastMessage != null) 'last_message': lastMessage,
      if (lastMessageAt != null) 'last_message_at': lastMessageAt,
      if (unreadCount != null) 'unread_count': unreadCount,
      if (participantsJson != null) 'participants_json': participantsJson,
      if (createdAt != null) 'created_at': createdAt,
    });
  }

  ChatsCompanion copyWith(
      {Value<int>? id,
      Value<String>? title,
      Value<String>? lastMessage,
      Value<int>? lastMessageAt,
      Value<int>? unreadCount,
      Value<String>? participantsJson,
      Value<int>? createdAt}) {
    return ChatsCompanion(
      id: id ?? this.id,
      title: title ?? this.title,
      lastMessage: lastMessage ?? this.lastMessage,
      lastMessageAt: lastMessageAt ?? this.lastMessageAt,
      unreadCount: unreadCount ?? this.unreadCount,
      participantsJson: participantsJson ?? this.participantsJson,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (title.present) {
      map['title'] = Variable<String>(title.value);
    }
    if (lastMessage.present) {
      map['last_message'] = Variable<String>(lastMessage.value);
    }
    if (lastMessageAt.present) {
      map['last_message_at'] = Variable<int>(lastMessageAt.value);
    }
    if (unreadCount.present) {
      map['unread_count'] = Variable<int>(unreadCount.value);
    }
    if (participantsJson.present) {
      map['participants_json'] = Variable<String>(participantsJson.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<int>(createdAt.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ChatsCompanion(')
          ..write('id: $id, ')
          ..write('title: $title, ')
          ..write('lastMessage: $lastMessage, ')
          ..write('lastMessageAt: $lastMessageAt, ')
          ..write('unreadCount: $unreadCount, ')
          ..write('participantsJson: $participantsJson, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }
}

class $MessagesTable extends Messages
    with TableInfo<$MessagesTable, DbMessage> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $MessagesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
      'id', aliasedName, false,
      hasAutoIncrement: true,
      type: DriftSqlType.int,
      requiredDuringInsert: false,
      defaultConstraints:
          GeneratedColumn.constraintIsAlways('PRIMARY KEY AUTOINCREMENT'));
  static const VerificationMeta _chatIdMeta = const VerificationMeta('chatId');
  @override
  late final GeneratedColumn<int> chatId = GeneratedColumn<int>(
      'chat_id', aliasedName, false,
      type: DriftSqlType.int, requiredDuringInsert: true);
  static const VerificationMeta _roleMeta = const VerificationMeta('role');
  @override
  late final GeneratedColumn<String> role = GeneratedColumn<String>(
      'role', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _contentMeta =
      const VerificationMeta('content');
  @override
  late final GeneratedColumn<String> content = GeneratedColumn<String>(
      'content', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _clientMessageIdMeta =
      const VerificationMeta('clientMessageId');
  @override
  late final GeneratedColumn<String> clientMessageId = GeneratedColumn<String>(
      'client_message_id', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultConstraints: GeneratedColumn.constraintIsAlways('UNIQUE'),
      defaultValue: const Constant(''));
  static const VerificationMeta _peerUsernameMeta =
      const VerificationMeta('peerUsername');
  @override
  late final GeneratedColumn<String> peerUsername = GeneratedColumn<String>(
      'peer_username', aliasedName, true,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant(''));
  static const VerificationMeta _groupIdMeta =
      const VerificationMeta('groupId');
  @override
  late final GeneratedColumn<String> groupId = GeneratedColumn<String>(
      'group_id', aliasedName, true,
      type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _deliveryStatusMeta =
      const VerificationMeta('deliveryStatus');
  @override
  late final GeneratedColumn<String> deliveryStatus = GeneratedColumn<String>(
      'delivery_status', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant('delivered'));
  static const VerificationMeta _serverMessageIdMeta =
      const VerificationMeta('serverMessageId');
  @override
  late final GeneratedColumn<String> serverMessageId = GeneratedColumn<String>(
      'server_message_id', aliasedName, true,
      type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _attemptsMeta =
      const VerificationMeta('attempts');
  @override
  late final GeneratedColumn<int> attempts = GeneratedColumn<int>(
      'attempts', aliasedName, false,
      type: DriftSqlType.int,
      requiredDuringInsert: false,
      defaultValue: const Constant(0));
  static const VerificationMeta _nextAttemptAtMeta =
      const VerificationMeta('nextAttemptAt');
  @override
  late final GeneratedColumn<int> nextAttemptAt = GeneratedColumn<int>(
      'next_attempt_at', aliasedName, true,
      type: DriftSqlType.int, requiredDuringInsert: false);
  static const VerificationMeta _localMediaPathMeta =
      const VerificationMeta('localMediaPath');
  @override
  late final GeneratedColumn<String> localMediaPath = GeneratedColumn<String>(
      'local_media_path', aliasedName, true,
      type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _irohBlobTicketMeta =
      const VerificationMeta('irohBlobTicket');
  @override
  late final GeneratedColumn<String> irohBlobTicket = GeneratedColumn<String>(
      'iroh_blob_ticket', aliasedName, true,
      type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _isSyncedToGitHubMeta =
      const VerificationMeta('isSyncedToGitHub');
  @override
  late final GeneratedColumn<bool> isSyncedToGitHub = GeneratedColumn<bool>(
      'is_synced_to_git_hub', aliasedName, false,
      type: DriftSqlType.bool,
      requiredDuringInsert: false,
      defaultConstraints: GeneratedColumn.constraintIsAlways(
          'CHECK ("is_synced_to_git_hub" IN (0, 1))'),
      defaultValue: const Constant(false));
  static const VerificationMeta _createdAtMeta =
      const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<int> createdAt = GeneratedColumn<int>(
      'created_at', aliasedName, false,
      type: DriftSqlType.int, requiredDuringInsert: true);
  @override
  List<GeneratedColumn> get $columns => [
        id,
        chatId,
        role,
        content,
        clientMessageId,
        peerUsername,
        groupId,
        deliveryStatus,
        serverMessageId,
        attempts,
        nextAttemptAt,
        localMediaPath,
        irohBlobTicket,
        isSyncedToGitHub,
        createdAt
      ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'messages';
  @override
  VerificationContext validateIntegrity(Insertable<DbMessage> instance,
      {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('chat_id')) {
      context.handle(_chatIdMeta,
          chatId.isAcceptableOrUnknown(data['chat_id']!, _chatIdMeta));
    } else if (isInserting) {
      context.missing(_chatIdMeta);
    }
    if (data.containsKey('role')) {
      context.handle(
          _roleMeta, role.isAcceptableOrUnknown(data['role']!, _roleMeta));
    } else if (isInserting) {
      context.missing(_roleMeta);
    }
    if (data.containsKey('content')) {
      context.handle(_contentMeta,
          content.isAcceptableOrUnknown(data['content']!, _contentMeta));
    } else if (isInserting) {
      context.missing(_contentMeta);
    }
    if (data.containsKey('client_message_id')) {
      context.handle(
          _clientMessageIdMeta,
          clientMessageId.isAcceptableOrUnknown(
              data['client_message_id']!, _clientMessageIdMeta));
    }
    if (data.containsKey('peer_username')) {
      context.handle(
          _peerUsernameMeta,
          peerUsername.isAcceptableOrUnknown(
              data['peer_username']!, _peerUsernameMeta));
    }
    if (data.containsKey('group_id')) {
      context.handle(_groupIdMeta,
          groupId.isAcceptableOrUnknown(data['group_id']!, _groupIdMeta));
    }
    if (data.containsKey('delivery_status')) {
      context.handle(
          _deliveryStatusMeta,
          deliveryStatus.isAcceptableOrUnknown(
              data['delivery_status']!, _deliveryStatusMeta));
    }
    if (data.containsKey('server_message_id')) {
      context.handle(
          _serverMessageIdMeta,
          serverMessageId.isAcceptableOrUnknown(
              data['server_message_id']!, _serverMessageIdMeta));
    }
    if (data.containsKey('attempts')) {
      context.handle(_attemptsMeta,
          attempts.isAcceptableOrUnknown(data['attempts']!, _attemptsMeta));
    }
    if (data.containsKey('next_attempt_at')) {
      context.handle(
          _nextAttemptAtMeta,
          nextAttemptAt.isAcceptableOrUnknown(
              data['next_attempt_at']!, _nextAttemptAtMeta));
    }
    if (data.containsKey('local_media_path')) {
      context.handle(
          _localMediaPathMeta,
          localMediaPath.isAcceptableOrUnknown(
              data['local_media_path']!, _localMediaPathMeta));
    }
    if (data.containsKey('iroh_blob_ticket')) {
      context.handle(
          _irohBlobTicketMeta,
          irohBlobTicket.isAcceptableOrUnknown(
              data['iroh_blob_ticket']!, _irohBlobTicketMeta));
    }
    if (data.containsKey('is_synced_to_git_hub')) {
      context.handle(
          _isSyncedToGitHubMeta,
          isSyncedToGitHub.isAcceptableOrUnknown(
              data['is_synced_to_git_hub']!, _isSyncedToGitHubMeta));
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta,
          createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  DbMessage map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return DbMessage(
      id: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}id'])!,
      chatId: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}chat_id'])!,
      role: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}role'])!,
      content: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}content'])!,
      clientMessageId: attachedDatabase.typeMapping.read(
          DriftSqlType.string, data['${effectivePrefix}client_message_id'])!,
      peerUsername: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}peer_username']),
      groupId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}group_id']),
      deliveryStatus: attachedDatabase.typeMapping.read(
          DriftSqlType.string, data['${effectivePrefix}delivery_status'])!,
      serverMessageId: attachedDatabase.typeMapping.read(
          DriftSqlType.string, data['${effectivePrefix}server_message_id']),
      attempts: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}attempts'])!,
      nextAttemptAt: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}next_attempt_at']),
      localMediaPath: attachedDatabase.typeMapping.read(
          DriftSqlType.string, data['${effectivePrefix}local_media_path']),
      irohBlobTicket: attachedDatabase.typeMapping.read(
          DriftSqlType.string, data['${effectivePrefix}iroh_blob_ticket']),
      isSyncedToGitHub: attachedDatabase.typeMapping.read(
          DriftSqlType.bool, data['${effectivePrefix}is_synced_to_git_hub'])!,
      createdAt: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}created_at'])!,
    );
  }

  @override
  $MessagesTable createAlias(String alias) {
    return $MessagesTable(attachedDatabase, alias);
  }
}

class DbMessage extends DataClass implements Insertable<DbMessage> {
  final int id;
  final int chatId;
  final String role;
  final String content;

  /// Client-generated id used to dedup optimistic and received messages.
  final String clientMessageId;
  final String? peerUsername;
  final String? groupId;

  /// sending | sent | delivered | failed
  final String deliveryStatus;
  final String? serverMessageId;
  final int attempts;
  final int? nextAttemptAt;
  final String? localMediaPath;
  final String? irohBlobTicket;
  final bool isSyncedToGitHub;
  final int createdAt;
  const DbMessage(
      {required this.id,
      required this.chatId,
      required this.role,
      required this.content,
      required this.clientMessageId,
      this.peerUsername,
      this.groupId,
      required this.deliveryStatus,
      this.serverMessageId,
      required this.attempts,
      this.nextAttemptAt,
      this.localMediaPath,
      this.irohBlobTicket,
      required this.isSyncedToGitHub,
      required this.createdAt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['chat_id'] = Variable<int>(chatId);
    map['role'] = Variable<String>(role);
    map['content'] = Variable<String>(content);
    map['client_message_id'] = Variable<String>(clientMessageId);
    if (!nullToAbsent || peerUsername != null) {
      map['peer_username'] = Variable<String>(peerUsername);
    }
    if (!nullToAbsent || groupId != null) {
      map['group_id'] = Variable<String>(groupId);
    }
    map['delivery_status'] = Variable<String>(deliveryStatus);
    if (!nullToAbsent || serverMessageId != null) {
      map['server_message_id'] = Variable<String>(serverMessageId);
    }
    map['attempts'] = Variable<int>(attempts);
    if (!nullToAbsent || nextAttemptAt != null) {
      map['next_attempt_at'] = Variable<int>(nextAttemptAt);
    }
    if (!nullToAbsent || localMediaPath != null) {
      map['local_media_path'] = Variable<String>(localMediaPath);
    }
    if (!nullToAbsent || irohBlobTicket != null) {
      map['iroh_blob_ticket'] = Variable<String>(irohBlobTicket);
    }
    map['is_synced_to_git_hub'] = Variable<bool>(isSyncedToGitHub);
    map['created_at'] = Variable<int>(createdAt);
    return map;
  }

  MessagesCompanion toCompanion(bool nullToAbsent) {
    return MessagesCompanion(
      id: Value(id),
      chatId: Value(chatId),
      role: Value(role),
      content: Value(content),
      clientMessageId: Value(clientMessageId),
      peerUsername: peerUsername == null && nullToAbsent
          ? const Value.absent()
          : Value(peerUsername),
      groupId: groupId == null && nullToAbsent
          ? const Value.absent()
          : Value(groupId),
      deliveryStatus: Value(deliveryStatus),
      serverMessageId: serverMessageId == null && nullToAbsent
          ? const Value.absent()
          : Value(serverMessageId),
      attempts: Value(attempts),
      nextAttemptAt: nextAttemptAt == null && nullToAbsent
          ? const Value.absent()
          : Value(nextAttemptAt),
      localMediaPath: localMediaPath == null && nullToAbsent
          ? const Value.absent()
          : Value(localMediaPath),
      irohBlobTicket: irohBlobTicket == null && nullToAbsent
          ? const Value.absent()
          : Value(irohBlobTicket),
      isSyncedToGitHub: Value(isSyncedToGitHub),
      createdAt: Value(createdAt),
    );
  }

  factory DbMessage.fromJson(Map<String, dynamic> json,
      {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return DbMessage(
      id: serializer.fromJson<int>(json['id']),
      chatId: serializer.fromJson<int>(json['chatId']),
      role: serializer.fromJson<String>(json['role']),
      content: serializer.fromJson<String>(json['content']),
      clientMessageId: serializer.fromJson<String>(json['clientMessageId']),
      peerUsername: serializer.fromJson<String?>(json['peerUsername']),
      groupId: serializer.fromJson<String?>(json['groupId']),
      deliveryStatus: serializer.fromJson<String>(json['deliveryStatus']),
      serverMessageId: serializer.fromJson<String?>(json['serverMessageId']),
      attempts: serializer.fromJson<int>(json['attempts']),
      nextAttemptAt: serializer.fromJson<int?>(json['nextAttemptAt']),
      localMediaPath: serializer.fromJson<String?>(json['localMediaPath']),
      irohBlobTicket: serializer.fromJson<String?>(json['irohBlobTicket']),
      isSyncedToGitHub: serializer.fromJson<bool>(json['isSyncedToGitHub']),
      createdAt: serializer.fromJson<int>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'chatId': serializer.toJson<int>(chatId),
      'role': serializer.toJson<String>(role),
      'content': serializer.toJson<String>(content),
      'clientMessageId': serializer.toJson<String>(clientMessageId),
      'peerUsername': serializer.toJson<String?>(peerUsername),
      'groupId': serializer.toJson<String?>(groupId),
      'deliveryStatus': serializer.toJson<String>(deliveryStatus),
      'serverMessageId': serializer.toJson<String?>(serverMessageId),
      'attempts': serializer.toJson<int>(attempts),
      'nextAttemptAt': serializer.toJson<int?>(nextAttemptAt),
      'localMediaPath': serializer.toJson<String?>(localMediaPath),
      'irohBlobTicket': serializer.toJson<String?>(irohBlobTicket),
      'isSyncedToGitHub': serializer.toJson<bool>(isSyncedToGitHub),
      'createdAt': serializer.toJson<int>(createdAt),
    };
  }

  DbMessage copyWith(
          {int? id,
          int? chatId,
          String? role,
          String? content,
          String? clientMessageId,
          Value<String?> peerUsername = const Value.absent(),
          Value<String?> groupId = const Value.absent(),
          String? deliveryStatus,
          Value<String?> serverMessageId = const Value.absent(),
          int? attempts,
          Value<int?> nextAttemptAt = const Value.absent(),
          Value<String?> localMediaPath = const Value.absent(),
          Value<String?> irohBlobTicket = const Value.absent(),
          bool? isSyncedToGitHub,
          int? createdAt}) =>
      DbMessage(
        id: id ?? this.id,
        chatId: chatId ?? this.chatId,
        role: role ?? this.role,
        content: content ?? this.content,
        clientMessageId: clientMessageId ?? this.clientMessageId,
        peerUsername:
            peerUsername.present ? peerUsername.value : this.peerUsername,
        groupId: groupId.present ? groupId.value : this.groupId,
        deliveryStatus: deliveryStatus ?? this.deliveryStatus,
        serverMessageId: serverMessageId.present
            ? serverMessageId.value
            : this.serverMessageId,
        attempts: attempts ?? this.attempts,
        nextAttemptAt:
            nextAttemptAt.present ? nextAttemptAt.value : this.nextAttemptAt,
        localMediaPath:
            localMediaPath.present ? localMediaPath.value : this.localMediaPath,
        irohBlobTicket:
            irohBlobTicket.present ? irohBlobTicket.value : this.irohBlobTicket,
        isSyncedToGitHub: isSyncedToGitHub ?? this.isSyncedToGitHub,
        createdAt: createdAt ?? this.createdAt,
      );
  DbMessage copyWithCompanion(MessagesCompanion data) {
    return DbMessage(
      id: data.id.present ? data.id.value : this.id,
      chatId: data.chatId.present ? data.chatId.value : this.chatId,
      role: data.role.present ? data.role.value : this.role,
      content: data.content.present ? data.content.value : this.content,
      clientMessageId: data.clientMessageId.present
          ? data.clientMessageId.value
          : this.clientMessageId,
      peerUsername: data.peerUsername.present
          ? data.peerUsername.value
          : this.peerUsername,
      groupId: data.groupId.present ? data.groupId.value : this.groupId,
      deliveryStatus: data.deliveryStatus.present
          ? data.deliveryStatus.value
          : this.deliveryStatus,
      serverMessageId: data.serverMessageId.present
          ? data.serverMessageId.value
          : this.serverMessageId,
      attempts: data.attempts.present ? data.attempts.value : this.attempts,
      nextAttemptAt: data.nextAttemptAt.present
          ? data.nextAttemptAt.value
          : this.nextAttemptAt,
      localMediaPath: data.localMediaPath.present
          ? data.localMediaPath.value
          : this.localMediaPath,
      irohBlobTicket: data.irohBlobTicket.present
          ? data.irohBlobTicket.value
          : this.irohBlobTicket,
      isSyncedToGitHub: data.isSyncedToGitHub.present
          ? data.isSyncedToGitHub.value
          : this.isSyncedToGitHub,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('DbMessage(')
          ..write('id: $id, ')
          ..write('chatId: $chatId, ')
          ..write('role: $role, ')
          ..write('content: $content, ')
          ..write('clientMessageId: $clientMessageId, ')
          ..write('peerUsername: $peerUsername, ')
          ..write('groupId: $groupId, ')
          ..write('deliveryStatus: $deliveryStatus, ')
          ..write('serverMessageId: $serverMessageId, ')
          ..write('attempts: $attempts, ')
          ..write('nextAttemptAt: $nextAttemptAt, ')
          ..write('localMediaPath: $localMediaPath, ')
          ..write('irohBlobTicket: $irohBlobTicket, ')
          ..write('isSyncedToGitHub: $isSyncedToGitHub, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
      id,
      chatId,
      role,
      content,
      clientMessageId,
      peerUsername,
      groupId,
      deliveryStatus,
      serverMessageId,
      attempts,
      nextAttemptAt,
      localMediaPath,
      irohBlobTicket,
      isSyncedToGitHub,
      createdAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is DbMessage &&
          other.id == this.id &&
          other.chatId == this.chatId &&
          other.role == this.role &&
          other.content == this.content &&
          other.clientMessageId == this.clientMessageId &&
          other.peerUsername == this.peerUsername &&
          other.groupId == this.groupId &&
          other.deliveryStatus == this.deliveryStatus &&
          other.serverMessageId == this.serverMessageId &&
          other.attempts == this.attempts &&
          other.nextAttemptAt == this.nextAttemptAt &&
          other.localMediaPath == this.localMediaPath &&
          other.irohBlobTicket == this.irohBlobTicket &&
          other.isSyncedToGitHub == this.isSyncedToGitHub &&
          other.createdAt == this.createdAt);
}

class MessagesCompanion extends UpdateCompanion<DbMessage> {
  final Value<int> id;
  final Value<int> chatId;
  final Value<String> role;
  final Value<String> content;
  final Value<String> clientMessageId;
  final Value<String?> peerUsername;
  final Value<String?> groupId;
  final Value<String> deliveryStatus;
  final Value<String?> serverMessageId;
  final Value<int> attempts;
  final Value<int?> nextAttemptAt;
  final Value<String?> localMediaPath;
  final Value<String?> irohBlobTicket;
  final Value<bool> isSyncedToGitHub;
  final Value<int> createdAt;
  const MessagesCompanion({
    this.id = const Value.absent(),
    this.chatId = const Value.absent(),
    this.role = const Value.absent(),
    this.content = const Value.absent(),
    this.clientMessageId = const Value.absent(),
    this.peerUsername = const Value.absent(),
    this.groupId = const Value.absent(),
    this.deliveryStatus = const Value.absent(),
    this.serverMessageId = const Value.absent(),
    this.attempts = const Value.absent(),
    this.nextAttemptAt = const Value.absent(),
    this.localMediaPath = const Value.absent(),
    this.irohBlobTicket = const Value.absent(),
    this.isSyncedToGitHub = const Value.absent(),
    this.createdAt = const Value.absent(),
  });
  MessagesCompanion.insert({
    this.id = const Value.absent(),
    required int chatId,
    required String role,
    required String content,
    this.clientMessageId = const Value.absent(),
    this.peerUsername = const Value.absent(),
    this.groupId = const Value.absent(),
    this.deliveryStatus = const Value.absent(),
    this.serverMessageId = const Value.absent(),
    this.attempts = const Value.absent(),
    this.nextAttemptAt = const Value.absent(),
    this.localMediaPath = const Value.absent(),
    this.irohBlobTicket = const Value.absent(),
    this.isSyncedToGitHub = const Value.absent(),
    required int createdAt,
  })  : chatId = Value(chatId),
        role = Value(role),
        content = Value(content),
        createdAt = Value(createdAt);
  static Insertable<DbMessage> custom({
    Expression<int>? id,
    Expression<int>? chatId,
    Expression<String>? role,
    Expression<String>? content,
    Expression<String>? clientMessageId,
    Expression<String>? peerUsername,
    Expression<String>? groupId,
    Expression<String>? deliveryStatus,
    Expression<String>? serverMessageId,
    Expression<int>? attempts,
    Expression<int>? nextAttemptAt,
    Expression<String>? localMediaPath,
    Expression<String>? irohBlobTicket,
    Expression<bool>? isSyncedToGitHub,
    Expression<int>? createdAt,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (chatId != null) 'chat_id': chatId,
      if (role != null) 'role': role,
      if (content != null) 'content': content,
      if (clientMessageId != null) 'client_message_id': clientMessageId,
      if (peerUsername != null) 'peer_username': peerUsername,
      if (groupId != null) 'group_id': groupId,
      if (deliveryStatus != null) 'delivery_status': deliveryStatus,
      if (serverMessageId != null) 'server_message_id': serverMessageId,
      if (attempts != null) 'attempts': attempts,
      if (nextAttemptAt != null) 'next_attempt_at': nextAttemptAt,
      if (localMediaPath != null) 'local_media_path': localMediaPath,
      if (irohBlobTicket != null) 'iroh_blob_ticket': irohBlobTicket,
      if (isSyncedToGitHub != null) 'is_synced_to_git_hub': isSyncedToGitHub,
      if (createdAt != null) 'created_at': createdAt,
    });
  }

  MessagesCompanion copyWith(
      {Value<int>? id,
      Value<int>? chatId,
      Value<String>? role,
      Value<String>? content,
      Value<String>? clientMessageId,
      Value<String?>? peerUsername,
      Value<String?>? groupId,
      Value<String>? deliveryStatus,
      Value<String?>? serverMessageId,
      Value<int>? attempts,
      Value<int?>? nextAttemptAt,
      Value<String?>? localMediaPath,
      Value<String?>? irohBlobTicket,
      Value<bool>? isSyncedToGitHub,
      Value<int>? createdAt}) {
    return MessagesCompanion(
      id: id ?? this.id,
      chatId: chatId ?? this.chatId,
      role: role ?? this.role,
      content: content ?? this.content,
      clientMessageId: clientMessageId ?? this.clientMessageId,
      peerUsername: peerUsername ?? this.peerUsername,
      groupId: groupId ?? this.groupId,
      deliveryStatus: deliveryStatus ?? this.deliveryStatus,
      serverMessageId: serverMessageId ?? this.serverMessageId,
      attempts: attempts ?? this.attempts,
      nextAttemptAt: nextAttemptAt ?? this.nextAttemptAt,
      localMediaPath: localMediaPath ?? this.localMediaPath,
      irohBlobTicket: irohBlobTicket ?? this.irohBlobTicket,
      isSyncedToGitHub: isSyncedToGitHub ?? this.isSyncedToGitHub,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (chatId.present) {
      map['chat_id'] = Variable<int>(chatId.value);
    }
    if (role.present) {
      map['role'] = Variable<String>(role.value);
    }
    if (content.present) {
      map['content'] = Variable<String>(content.value);
    }
    if (clientMessageId.present) {
      map['client_message_id'] = Variable<String>(clientMessageId.value);
    }
    if (peerUsername.present) {
      map['peer_username'] = Variable<String>(peerUsername.value);
    }
    if (groupId.present) {
      map['group_id'] = Variable<String>(groupId.value);
    }
    if (deliveryStatus.present) {
      map['delivery_status'] = Variable<String>(deliveryStatus.value);
    }
    if (serverMessageId.present) {
      map['server_message_id'] = Variable<String>(serverMessageId.value);
    }
    if (attempts.present) {
      map['attempts'] = Variable<int>(attempts.value);
    }
    if (nextAttemptAt.present) {
      map['next_attempt_at'] = Variable<int>(nextAttemptAt.value);
    }
    if (localMediaPath.present) {
      map['local_media_path'] = Variable<String>(localMediaPath.value);
    }
    if (irohBlobTicket.present) {
      map['iroh_blob_ticket'] = Variable<String>(irohBlobTicket.value);
    }
    if (isSyncedToGitHub.present) {
      map['is_synced_to_git_hub'] = Variable<bool>(isSyncedToGitHub.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<int>(createdAt.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('MessagesCompanion(')
          ..write('id: $id, ')
          ..write('chatId: $chatId, ')
          ..write('role: $role, ')
          ..write('content: $content, ')
          ..write('clientMessageId: $clientMessageId, ')
          ..write('peerUsername: $peerUsername, ')
          ..write('groupId: $groupId, ')
          ..write('deliveryStatus: $deliveryStatus, ')
          ..write('serverMessageId: $serverMessageId, ')
          ..write('attempts: $attempts, ')
          ..write('nextAttemptAt: $nextAttemptAt, ')
          ..write('localMediaPath: $localMediaPath, ')
          ..write('irohBlobTicket: $irohBlobTicket, ')
          ..write('isSyncedToGitHub: $isSyncedToGitHub, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }
}

class $GroupsTable extends Groups with TableInfo<$GroupsTable, DbGroup> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $GroupsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
      'id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
      'name', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _createdByMeta =
      const VerificationMeta('createdBy');
  @override
  late final GeneratedColumn<String> createdBy = GeneratedColumn<String>(
      'created_by', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _linkedGitHubRepoMeta =
      const VerificationMeta('linkedGitHubRepo');
  @override
  late final GeneratedColumn<String> linkedGitHubRepo = GeneratedColumn<String>(
      'linked_git_hub_repo', aliasedName, true,
      type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _createdAtMeta =
      const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<int> createdAt = GeneratedColumn<int>(
      'created_at', aliasedName, false,
      type: DriftSqlType.int, requiredDuringInsert: true);
  @override
  List<GeneratedColumn> get $columns =>
      [id, name, createdBy, linkedGitHubRepo, createdAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'groups';
  @override
  VerificationContext validateIntegrity(Insertable<DbGroup> instance,
      {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('name')) {
      context.handle(
          _nameMeta, name.isAcceptableOrUnknown(data['name']!, _nameMeta));
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('created_by')) {
      context.handle(_createdByMeta,
          createdBy.isAcceptableOrUnknown(data['created_by']!, _createdByMeta));
    } else if (isInserting) {
      context.missing(_createdByMeta);
    }
    if (data.containsKey('linked_git_hub_repo')) {
      context.handle(
          _linkedGitHubRepoMeta,
          linkedGitHubRepo.isAcceptableOrUnknown(
              data['linked_git_hub_repo']!, _linkedGitHubRepoMeta));
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta,
          createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  DbGroup map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return DbGroup(
      id: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      name: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}name'])!,
      createdBy: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}created_by'])!,
      linkedGitHubRepo: attachedDatabase.typeMapping.read(
          DriftSqlType.string, data['${effectivePrefix}linked_git_hub_repo']),
      createdAt: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}created_at'])!,
    );
  }

  @override
  $GroupsTable createAlias(String alias) {
    return $GroupsTable(attachedDatabase, alias);
  }
}

class DbGroup extends DataClass implements Insertable<DbGroup> {
  final String id;
  final String name;
  final String createdBy;
  final String? linkedGitHubRepo;
  final int createdAt;
  const DbGroup(
      {required this.id,
      required this.name,
      required this.createdBy,
      this.linkedGitHubRepo,
      required this.createdAt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['name'] = Variable<String>(name);
    map['created_by'] = Variable<String>(createdBy);
    if (!nullToAbsent || linkedGitHubRepo != null) {
      map['linked_git_hub_repo'] = Variable<String>(linkedGitHubRepo);
    }
    map['created_at'] = Variable<int>(createdAt);
    return map;
  }

  GroupsCompanion toCompanion(bool nullToAbsent) {
    return GroupsCompanion(
      id: Value(id),
      name: Value(name),
      createdBy: Value(createdBy),
      linkedGitHubRepo: linkedGitHubRepo == null && nullToAbsent
          ? const Value.absent()
          : Value(linkedGitHubRepo),
      createdAt: Value(createdAt),
    );
  }

  factory DbGroup.fromJson(Map<String, dynamic> json,
      {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return DbGroup(
      id: serializer.fromJson<String>(json['id']),
      name: serializer.fromJson<String>(json['name']),
      createdBy: serializer.fromJson<String>(json['createdBy']),
      linkedGitHubRepo: serializer.fromJson<String?>(json['linkedGitHubRepo']),
      createdAt: serializer.fromJson<int>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'name': serializer.toJson<String>(name),
      'createdBy': serializer.toJson<String>(createdBy),
      'linkedGitHubRepo': serializer.toJson<String?>(linkedGitHubRepo),
      'createdAt': serializer.toJson<int>(createdAt),
    };
  }

  DbGroup copyWith(
          {String? id,
          String? name,
          String? createdBy,
          Value<String?> linkedGitHubRepo = const Value.absent(),
          int? createdAt}) =>
      DbGroup(
        id: id ?? this.id,
        name: name ?? this.name,
        createdBy: createdBy ?? this.createdBy,
        linkedGitHubRepo: linkedGitHubRepo.present
            ? linkedGitHubRepo.value
            : this.linkedGitHubRepo,
        createdAt: createdAt ?? this.createdAt,
      );
  DbGroup copyWithCompanion(GroupsCompanion data) {
    return DbGroup(
      id: data.id.present ? data.id.value : this.id,
      name: data.name.present ? data.name.value : this.name,
      createdBy: data.createdBy.present ? data.createdBy.value : this.createdBy,
      linkedGitHubRepo: data.linkedGitHubRepo.present
          ? data.linkedGitHubRepo.value
          : this.linkedGitHubRepo,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('DbGroup(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('createdBy: $createdBy, ')
          ..write('linkedGitHubRepo: $linkedGitHubRepo, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(id, name, createdBy, linkedGitHubRepo, createdAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is DbGroup &&
          other.id == this.id &&
          other.name == this.name &&
          other.createdBy == this.createdBy &&
          other.linkedGitHubRepo == this.linkedGitHubRepo &&
          other.createdAt == this.createdAt);
}

class GroupsCompanion extends UpdateCompanion<DbGroup> {
  final Value<String> id;
  final Value<String> name;
  final Value<String> createdBy;
  final Value<String?> linkedGitHubRepo;
  final Value<int> createdAt;
  final Value<int> rowid;
  const GroupsCompanion({
    this.id = const Value.absent(),
    this.name = const Value.absent(),
    this.createdBy = const Value.absent(),
    this.linkedGitHubRepo = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  GroupsCompanion.insert({
    required String id,
    required String name,
    required String createdBy,
    this.linkedGitHubRepo = const Value.absent(),
    required int createdAt,
    this.rowid = const Value.absent(),
  })  : id = Value(id),
        name = Value(name),
        createdBy = Value(createdBy),
        createdAt = Value(createdAt);
  static Insertable<DbGroup> custom({
    Expression<String>? id,
    Expression<String>? name,
    Expression<String>? createdBy,
    Expression<String>? linkedGitHubRepo,
    Expression<int>? createdAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (name != null) 'name': name,
      if (createdBy != null) 'created_by': createdBy,
      if (linkedGitHubRepo != null) 'linked_git_hub_repo': linkedGitHubRepo,
      if (createdAt != null) 'created_at': createdAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  GroupsCompanion copyWith(
      {Value<String>? id,
      Value<String>? name,
      Value<String>? createdBy,
      Value<String?>? linkedGitHubRepo,
      Value<int>? createdAt,
      Value<int>? rowid}) {
    return GroupsCompanion(
      id: id ?? this.id,
      name: name ?? this.name,
      createdBy: createdBy ?? this.createdBy,
      linkedGitHubRepo: linkedGitHubRepo ?? this.linkedGitHubRepo,
      createdAt: createdAt ?? this.createdAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (createdBy.present) {
      map['created_by'] = Variable<String>(createdBy.value);
    }
    if (linkedGitHubRepo.present) {
      map['linked_git_hub_repo'] = Variable<String>(linkedGitHubRepo.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<int>(createdAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('GroupsCompanion(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('createdBy: $createdBy, ')
          ..write('linkedGitHubRepo: $linkedGitHubRepo, ')
          ..write('createdAt: $createdAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $GroupMembersTable extends GroupMembers
    with TableInfo<$GroupMembersTable, DbGroupMember> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $GroupMembersTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _groupIdMeta =
      const VerificationMeta('groupId');
  @override
  late final GeneratedColumn<String> groupId = GeneratedColumn<String>(
      'group_id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _usernameMeta =
      const VerificationMeta('username');
  @override
  late final GeneratedColumn<String> username = GeneratedColumn<String>(
      'username', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _roleMeta = const VerificationMeta('role');
  @override
  late final GeneratedColumn<String> role = GeneratedColumn<String>(
      'role', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant('member'));
  static const VerificationMeta _joinedAtMeta =
      const VerificationMeta('joinedAt');
  @override
  late final GeneratedColumn<int> joinedAt = GeneratedColumn<int>(
      'joined_at', aliasedName, false,
      type: DriftSqlType.int, requiredDuringInsert: true);
  @override
  List<GeneratedColumn> get $columns => [groupId, username, role, joinedAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'group_members';
  @override
  VerificationContext validateIntegrity(Insertable<DbGroupMember> instance,
      {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('group_id')) {
      context.handle(_groupIdMeta,
          groupId.isAcceptableOrUnknown(data['group_id']!, _groupIdMeta));
    } else if (isInserting) {
      context.missing(_groupIdMeta);
    }
    if (data.containsKey('username')) {
      context.handle(_usernameMeta,
          username.isAcceptableOrUnknown(data['username']!, _usernameMeta));
    } else if (isInserting) {
      context.missing(_usernameMeta);
    }
    if (data.containsKey('role')) {
      context.handle(
          _roleMeta, role.isAcceptableOrUnknown(data['role']!, _roleMeta));
    }
    if (data.containsKey('joined_at')) {
      context.handle(_joinedAtMeta,
          joinedAt.isAcceptableOrUnknown(data['joined_at']!, _joinedAtMeta));
    } else if (isInserting) {
      context.missing(_joinedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {groupId, username};
  @override
  DbGroupMember map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return DbGroupMember(
      groupId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}group_id'])!,
      username: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}username'])!,
      role: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}role'])!,
      joinedAt: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}joined_at'])!,
    );
  }

  @override
  $GroupMembersTable createAlias(String alias) {
    return $GroupMembersTable(attachedDatabase, alias);
  }
}

class DbGroupMember extends DataClass implements Insertable<DbGroupMember> {
  final String groupId;
  final String username;
  final String role;
  final int joinedAt;
  const DbGroupMember(
      {required this.groupId,
      required this.username,
      required this.role,
      required this.joinedAt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['group_id'] = Variable<String>(groupId);
    map['username'] = Variable<String>(username);
    map['role'] = Variable<String>(role);
    map['joined_at'] = Variable<int>(joinedAt);
    return map;
  }

  GroupMembersCompanion toCompanion(bool nullToAbsent) {
    return GroupMembersCompanion(
      groupId: Value(groupId),
      username: Value(username),
      role: Value(role),
      joinedAt: Value(joinedAt),
    );
  }

  factory DbGroupMember.fromJson(Map<String, dynamic> json,
      {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return DbGroupMember(
      groupId: serializer.fromJson<String>(json['groupId']),
      username: serializer.fromJson<String>(json['username']),
      role: serializer.fromJson<String>(json['role']),
      joinedAt: serializer.fromJson<int>(json['joinedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'groupId': serializer.toJson<String>(groupId),
      'username': serializer.toJson<String>(username),
      'role': serializer.toJson<String>(role),
      'joinedAt': serializer.toJson<int>(joinedAt),
    };
  }

  DbGroupMember copyWith(
          {String? groupId, String? username, String? role, int? joinedAt}) =>
      DbGroupMember(
        groupId: groupId ?? this.groupId,
        username: username ?? this.username,
        role: role ?? this.role,
        joinedAt: joinedAt ?? this.joinedAt,
      );
  DbGroupMember copyWithCompanion(GroupMembersCompanion data) {
    return DbGroupMember(
      groupId: data.groupId.present ? data.groupId.value : this.groupId,
      username: data.username.present ? data.username.value : this.username,
      role: data.role.present ? data.role.value : this.role,
      joinedAt: data.joinedAt.present ? data.joinedAt.value : this.joinedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('DbGroupMember(')
          ..write('groupId: $groupId, ')
          ..write('username: $username, ')
          ..write('role: $role, ')
          ..write('joinedAt: $joinedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(groupId, username, role, joinedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is DbGroupMember &&
          other.groupId == this.groupId &&
          other.username == this.username &&
          other.role == this.role &&
          other.joinedAt == this.joinedAt);
}

class GroupMembersCompanion extends UpdateCompanion<DbGroupMember> {
  final Value<String> groupId;
  final Value<String> username;
  final Value<String> role;
  final Value<int> joinedAt;
  final Value<int> rowid;
  const GroupMembersCompanion({
    this.groupId = const Value.absent(),
    this.username = const Value.absent(),
    this.role = const Value.absent(),
    this.joinedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  GroupMembersCompanion.insert({
    required String groupId,
    required String username,
    this.role = const Value.absent(),
    required int joinedAt,
    this.rowid = const Value.absent(),
  })  : groupId = Value(groupId),
        username = Value(username),
        joinedAt = Value(joinedAt);
  static Insertable<DbGroupMember> custom({
    Expression<String>? groupId,
    Expression<String>? username,
    Expression<String>? role,
    Expression<int>? joinedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (groupId != null) 'group_id': groupId,
      if (username != null) 'username': username,
      if (role != null) 'role': role,
      if (joinedAt != null) 'joined_at': joinedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  GroupMembersCompanion copyWith(
      {Value<String>? groupId,
      Value<String>? username,
      Value<String>? role,
      Value<int>? joinedAt,
      Value<int>? rowid}) {
    return GroupMembersCompanion(
      groupId: groupId ?? this.groupId,
      username: username ?? this.username,
      role: role ?? this.role,
      joinedAt: joinedAt ?? this.joinedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (groupId.present) {
      map['group_id'] = Variable<String>(groupId.value);
    }
    if (username.present) {
      map['username'] = Variable<String>(username.value);
    }
    if (role.present) {
      map['role'] = Variable<String>(role.value);
    }
    if (joinedAt.present) {
      map['joined_at'] = Variable<int>(joinedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('GroupMembersCompanion(')
          ..write('groupId: $groupId, ')
          ..write('username: $username, ')
          ..write('role: $role, ')
          ..write('joinedAt: $joinedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $ExplorePostsTable extends ExplorePosts
    with TableInfo<$ExplorePostsTable, DbExplorePost> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ExplorePostsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
      'id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _authorUsernameMeta =
      const VerificationMeta('authorUsername');
  @override
  late final GeneratedColumn<String> authorUsername = GeneratedColumn<String>(
      'author_username', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _contentMeta =
      const VerificationMeta('content');
  @override
  late final GeneratedColumn<String> content = GeneratedColumn<String>(
      'content', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _imageUrlMeta =
      const VerificationMeta('imageUrl');
  @override
  late final GeneratedColumn<String> imageUrl = GeneratedColumn<String>(
      'image_url', aliasedName, true,
      type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _gifUrlMeta = const VerificationMeta('gifUrl');
  @override
  late final GeneratedColumn<String> gifUrl = GeneratedColumn<String>(
      'gif_url', aliasedName, true,
      type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _linkMetaJsonMeta =
      const VerificationMeta('linkMetaJson');
  @override
  late final GeneratedColumn<String> linkMetaJson = GeneratedColumn<String>(
      'link_meta_json', aliasedName, true,
      type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _createdAtMeta =
      const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<int> createdAt = GeneratedColumn<int>(
      'created_at', aliasedName, false,
      type: DriftSqlType.int, requiredDuringInsert: true);
  @override
  List<GeneratedColumn> get $columns =>
      [id, authorUsername, content, imageUrl, gifUrl, linkMetaJson, createdAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'explore_posts';
  @override
  VerificationContext validateIntegrity(Insertable<DbExplorePost> instance,
      {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('author_username')) {
      context.handle(
          _authorUsernameMeta,
          authorUsername.isAcceptableOrUnknown(
              data['author_username']!, _authorUsernameMeta));
    } else if (isInserting) {
      context.missing(_authorUsernameMeta);
    }
    if (data.containsKey('content')) {
      context.handle(_contentMeta,
          content.isAcceptableOrUnknown(data['content']!, _contentMeta));
    } else if (isInserting) {
      context.missing(_contentMeta);
    }
    if (data.containsKey('image_url')) {
      context.handle(_imageUrlMeta,
          imageUrl.isAcceptableOrUnknown(data['image_url']!, _imageUrlMeta));
    }
    if (data.containsKey('gif_url')) {
      context.handle(_gifUrlMeta,
          gifUrl.isAcceptableOrUnknown(data['gif_url']!, _gifUrlMeta));
    }
    if (data.containsKey('link_meta_json')) {
      context.handle(
          _linkMetaJsonMeta,
          linkMetaJson.isAcceptableOrUnknown(
              data['link_meta_json']!, _linkMetaJsonMeta));
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta,
          createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  DbExplorePost map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return DbExplorePost(
      id: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      authorUsername: attachedDatabase.typeMapping.read(
          DriftSqlType.string, data['${effectivePrefix}author_username'])!,
      content: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}content'])!,
      imageUrl: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}image_url']),
      gifUrl: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}gif_url']),
      linkMetaJson: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}link_meta_json']),
      createdAt: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}created_at'])!,
    );
  }

  @override
  $ExplorePostsTable createAlias(String alias) {
    return $ExplorePostsTable(attachedDatabase, alias);
  }
}

class DbExplorePost extends DataClass implements Insertable<DbExplorePost> {
  final String id;
  final String authorUsername;
  final String content;
  final String? imageUrl;
  final String? gifUrl;
  final String? linkMetaJson;
  final int createdAt;
  const DbExplorePost(
      {required this.id,
      required this.authorUsername,
      required this.content,
      this.imageUrl,
      this.gifUrl,
      this.linkMetaJson,
      required this.createdAt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['author_username'] = Variable<String>(authorUsername);
    map['content'] = Variable<String>(content);
    if (!nullToAbsent || imageUrl != null) {
      map['image_url'] = Variable<String>(imageUrl);
    }
    if (!nullToAbsent || gifUrl != null) {
      map['gif_url'] = Variable<String>(gifUrl);
    }
    if (!nullToAbsent || linkMetaJson != null) {
      map['link_meta_json'] = Variable<String>(linkMetaJson);
    }
    map['created_at'] = Variable<int>(createdAt);
    return map;
  }

  ExplorePostsCompanion toCompanion(bool nullToAbsent) {
    return ExplorePostsCompanion(
      id: Value(id),
      authorUsername: Value(authorUsername),
      content: Value(content),
      imageUrl: imageUrl == null && nullToAbsent
          ? const Value.absent()
          : Value(imageUrl),
      gifUrl:
          gifUrl == null && nullToAbsent ? const Value.absent() : Value(gifUrl),
      linkMetaJson: linkMetaJson == null && nullToAbsent
          ? const Value.absent()
          : Value(linkMetaJson),
      createdAt: Value(createdAt),
    );
  }

  factory DbExplorePost.fromJson(Map<String, dynamic> json,
      {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return DbExplorePost(
      id: serializer.fromJson<String>(json['id']),
      authorUsername: serializer.fromJson<String>(json['authorUsername']),
      content: serializer.fromJson<String>(json['content']),
      imageUrl: serializer.fromJson<String?>(json['imageUrl']),
      gifUrl: serializer.fromJson<String?>(json['gifUrl']),
      linkMetaJson: serializer.fromJson<String?>(json['linkMetaJson']),
      createdAt: serializer.fromJson<int>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'authorUsername': serializer.toJson<String>(authorUsername),
      'content': serializer.toJson<String>(content),
      'imageUrl': serializer.toJson<String?>(imageUrl),
      'gifUrl': serializer.toJson<String?>(gifUrl),
      'linkMetaJson': serializer.toJson<String?>(linkMetaJson),
      'createdAt': serializer.toJson<int>(createdAt),
    };
  }

  DbExplorePost copyWith(
          {String? id,
          String? authorUsername,
          String? content,
          Value<String?> imageUrl = const Value.absent(),
          Value<String?> gifUrl = const Value.absent(),
          Value<String?> linkMetaJson = const Value.absent(),
          int? createdAt}) =>
      DbExplorePost(
        id: id ?? this.id,
        authorUsername: authorUsername ?? this.authorUsername,
        content: content ?? this.content,
        imageUrl: imageUrl.present ? imageUrl.value : this.imageUrl,
        gifUrl: gifUrl.present ? gifUrl.value : this.gifUrl,
        linkMetaJson:
            linkMetaJson.present ? linkMetaJson.value : this.linkMetaJson,
        createdAt: createdAt ?? this.createdAt,
      );
  DbExplorePost copyWithCompanion(ExplorePostsCompanion data) {
    return DbExplorePost(
      id: data.id.present ? data.id.value : this.id,
      authorUsername: data.authorUsername.present
          ? data.authorUsername.value
          : this.authorUsername,
      content: data.content.present ? data.content.value : this.content,
      imageUrl: data.imageUrl.present ? data.imageUrl.value : this.imageUrl,
      gifUrl: data.gifUrl.present ? data.gifUrl.value : this.gifUrl,
      linkMetaJson: data.linkMetaJson.present
          ? data.linkMetaJson.value
          : this.linkMetaJson,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('DbExplorePost(')
          ..write('id: $id, ')
          ..write('authorUsername: $authorUsername, ')
          ..write('content: $content, ')
          ..write('imageUrl: $imageUrl, ')
          ..write('gifUrl: $gifUrl, ')
          ..write('linkMetaJson: $linkMetaJson, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
      id, authorUsername, content, imageUrl, gifUrl, linkMetaJson, createdAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is DbExplorePost &&
          other.id == this.id &&
          other.authorUsername == this.authorUsername &&
          other.content == this.content &&
          other.imageUrl == this.imageUrl &&
          other.gifUrl == this.gifUrl &&
          other.linkMetaJson == this.linkMetaJson &&
          other.createdAt == this.createdAt);
}

class ExplorePostsCompanion extends UpdateCompanion<DbExplorePost> {
  final Value<String> id;
  final Value<String> authorUsername;
  final Value<String> content;
  final Value<String?> imageUrl;
  final Value<String?> gifUrl;
  final Value<String?> linkMetaJson;
  final Value<int> createdAt;
  final Value<int> rowid;
  const ExplorePostsCompanion({
    this.id = const Value.absent(),
    this.authorUsername = const Value.absent(),
    this.content = const Value.absent(),
    this.imageUrl = const Value.absent(),
    this.gifUrl = const Value.absent(),
    this.linkMetaJson = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ExplorePostsCompanion.insert({
    required String id,
    required String authorUsername,
    required String content,
    this.imageUrl = const Value.absent(),
    this.gifUrl = const Value.absent(),
    this.linkMetaJson = const Value.absent(),
    required int createdAt,
    this.rowid = const Value.absent(),
  })  : id = Value(id),
        authorUsername = Value(authorUsername),
        content = Value(content),
        createdAt = Value(createdAt);
  static Insertable<DbExplorePost> custom({
    Expression<String>? id,
    Expression<String>? authorUsername,
    Expression<String>? content,
    Expression<String>? imageUrl,
    Expression<String>? gifUrl,
    Expression<String>? linkMetaJson,
    Expression<int>? createdAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (authorUsername != null) 'author_username': authorUsername,
      if (content != null) 'content': content,
      if (imageUrl != null) 'image_url': imageUrl,
      if (gifUrl != null) 'gif_url': gifUrl,
      if (linkMetaJson != null) 'link_meta_json': linkMetaJson,
      if (createdAt != null) 'created_at': createdAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ExplorePostsCompanion copyWith(
      {Value<String>? id,
      Value<String>? authorUsername,
      Value<String>? content,
      Value<String?>? imageUrl,
      Value<String?>? gifUrl,
      Value<String?>? linkMetaJson,
      Value<int>? createdAt,
      Value<int>? rowid}) {
    return ExplorePostsCompanion(
      id: id ?? this.id,
      authorUsername: authorUsername ?? this.authorUsername,
      content: content ?? this.content,
      imageUrl: imageUrl ?? this.imageUrl,
      gifUrl: gifUrl ?? this.gifUrl,
      linkMetaJson: linkMetaJson ?? this.linkMetaJson,
      createdAt: createdAt ?? this.createdAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (authorUsername.present) {
      map['author_username'] = Variable<String>(authorUsername.value);
    }
    if (content.present) {
      map['content'] = Variable<String>(content.value);
    }
    if (imageUrl.present) {
      map['image_url'] = Variable<String>(imageUrl.value);
    }
    if (gifUrl.present) {
      map['gif_url'] = Variable<String>(gifUrl.value);
    }
    if (linkMetaJson.present) {
      map['link_meta_json'] = Variable<String>(linkMetaJson.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<int>(createdAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ExplorePostsCompanion(')
          ..write('id: $id, ')
          ..write('authorUsername: $authorUsername, ')
          ..write('content: $content, ')
          ..write('imageUrl: $imageUrl, ')
          ..write('gifUrl: $gifUrl, ')
          ..write('linkMetaJson: $linkMetaJson, ')
          ..write('createdAt: $createdAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $ExploreCommentsTable extends ExploreComments
    with TableInfo<$ExploreCommentsTable, DbExploreComment> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ExploreCommentsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
      'id', aliasedName, false,
      hasAutoIncrement: true,
      type: DriftSqlType.int,
      requiredDuringInsert: false,
      defaultConstraints:
          GeneratedColumn.constraintIsAlways('PRIMARY KEY AUTOINCREMENT'));
  static const VerificationMeta _postIdMeta = const VerificationMeta('postId');
  @override
  late final GeneratedColumn<String> postId = GeneratedColumn<String>(
      'post_id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _authorUsernameMeta =
      const VerificationMeta('authorUsername');
  @override
  late final GeneratedColumn<String> authorUsername = GeneratedColumn<String>(
      'author_username', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _contentMeta =
      const VerificationMeta('content');
  @override
  late final GeneratedColumn<String> content = GeneratedColumn<String>(
      'content', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _createdAtMeta =
      const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<int> createdAt = GeneratedColumn<int>(
      'created_at', aliasedName, false,
      type: DriftSqlType.int, requiredDuringInsert: true);
  @override
  List<GeneratedColumn> get $columns =>
      [id, postId, authorUsername, content, createdAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'explore_comments';
  @override
  VerificationContext validateIntegrity(Insertable<DbExploreComment> instance,
      {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('post_id')) {
      context.handle(_postIdMeta,
          postId.isAcceptableOrUnknown(data['post_id']!, _postIdMeta));
    } else if (isInserting) {
      context.missing(_postIdMeta);
    }
    if (data.containsKey('author_username')) {
      context.handle(
          _authorUsernameMeta,
          authorUsername.isAcceptableOrUnknown(
              data['author_username']!, _authorUsernameMeta));
    } else if (isInserting) {
      context.missing(_authorUsernameMeta);
    }
    if (data.containsKey('content')) {
      context.handle(_contentMeta,
          content.isAcceptableOrUnknown(data['content']!, _contentMeta));
    } else if (isInserting) {
      context.missing(_contentMeta);
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta,
          createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  DbExploreComment map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return DbExploreComment(
      id: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}id'])!,
      postId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}post_id'])!,
      authorUsername: attachedDatabase.typeMapping.read(
          DriftSqlType.string, data['${effectivePrefix}author_username'])!,
      content: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}content'])!,
      createdAt: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}created_at'])!,
    );
  }

  @override
  $ExploreCommentsTable createAlias(String alias) {
    return $ExploreCommentsTable(attachedDatabase, alias);
  }
}

class DbExploreComment extends DataClass
    implements Insertable<DbExploreComment> {
  final int id;
  final String postId;
  final String authorUsername;
  final String content;
  final int createdAt;
  const DbExploreComment(
      {required this.id,
      required this.postId,
      required this.authorUsername,
      required this.content,
      required this.createdAt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['post_id'] = Variable<String>(postId);
    map['author_username'] = Variable<String>(authorUsername);
    map['content'] = Variable<String>(content);
    map['created_at'] = Variable<int>(createdAt);
    return map;
  }

  ExploreCommentsCompanion toCompanion(bool nullToAbsent) {
    return ExploreCommentsCompanion(
      id: Value(id),
      postId: Value(postId),
      authorUsername: Value(authorUsername),
      content: Value(content),
      createdAt: Value(createdAt),
    );
  }

  factory DbExploreComment.fromJson(Map<String, dynamic> json,
      {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return DbExploreComment(
      id: serializer.fromJson<int>(json['id']),
      postId: serializer.fromJson<String>(json['postId']),
      authorUsername: serializer.fromJson<String>(json['authorUsername']),
      content: serializer.fromJson<String>(json['content']),
      createdAt: serializer.fromJson<int>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'postId': serializer.toJson<String>(postId),
      'authorUsername': serializer.toJson<String>(authorUsername),
      'content': serializer.toJson<String>(content),
      'createdAt': serializer.toJson<int>(createdAt),
    };
  }

  DbExploreComment copyWith(
          {int? id,
          String? postId,
          String? authorUsername,
          String? content,
          int? createdAt}) =>
      DbExploreComment(
        id: id ?? this.id,
        postId: postId ?? this.postId,
        authorUsername: authorUsername ?? this.authorUsername,
        content: content ?? this.content,
        createdAt: createdAt ?? this.createdAt,
      );
  DbExploreComment copyWithCompanion(ExploreCommentsCompanion data) {
    return DbExploreComment(
      id: data.id.present ? data.id.value : this.id,
      postId: data.postId.present ? data.postId.value : this.postId,
      authorUsername: data.authorUsername.present
          ? data.authorUsername.value
          : this.authorUsername,
      content: data.content.present ? data.content.value : this.content,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('DbExploreComment(')
          ..write('id: $id, ')
          ..write('postId: $postId, ')
          ..write('authorUsername: $authorUsername, ')
          ..write('content: $content, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(id, postId, authorUsername, content, createdAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is DbExploreComment &&
          other.id == this.id &&
          other.postId == this.postId &&
          other.authorUsername == this.authorUsername &&
          other.content == this.content &&
          other.createdAt == this.createdAt);
}

class ExploreCommentsCompanion extends UpdateCompanion<DbExploreComment> {
  final Value<int> id;
  final Value<String> postId;
  final Value<String> authorUsername;
  final Value<String> content;
  final Value<int> createdAt;
  const ExploreCommentsCompanion({
    this.id = const Value.absent(),
    this.postId = const Value.absent(),
    this.authorUsername = const Value.absent(),
    this.content = const Value.absent(),
    this.createdAt = const Value.absent(),
  });
  ExploreCommentsCompanion.insert({
    this.id = const Value.absent(),
    required String postId,
    required String authorUsername,
    required String content,
    required int createdAt,
  })  : postId = Value(postId),
        authorUsername = Value(authorUsername),
        content = Value(content),
        createdAt = Value(createdAt);
  static Insertable<DbExploreComment> custom({
    Expression<int>? id,
    Expression<String>? postId,
    Expression<String>? authorUsername,
    Expression<String>? content,
    Expression<int>? createdAt,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (postId != null) 'post_id': postId,
      if (authorUsername != null) 'author_username': authorUsername,
      if (content != null) 'content': content,
      if (createdAt != null) 'created_at': createdAt,
    });
  }

  ExploreCommentsCompanion copyWith(
      {Value<int>? id,
      Value<String>? postId,
      Value<String>? authorUsername,
      Value<String>? content,
      Value<int>? createdAt}) {
    return ExploreCommentsCompanion(
      id: id ?? this.id,
      postId: postId ?? this.postId,
      authorUsername: authorUsername ?? this.authorUsername,
      content: content ?? this.content,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (postId.present) {
      map['post_id'] = Variable<String>(postId.value);
    }
    if (authorUsername.present) {
      map['author_username'] = Variable<String>(authorUsername.value);
    }
    if (content.present) {
      map['content'] = Variable<String>(content.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<int>(createdAt.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ExploreCommentsCompanion(')
          ..write('id: $id, ')
          ..write('postId: $postId, ')
          ..write('authorUsername: $authorUsername, ')
          ..write('content: $content, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }
}

class $ExploreLikesTable extends ExploreLikes
    with TableInfo<$ExploreLikesTable, DbExploreLike> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ExploreLikesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _postIdMeta = const VerificationMeta('postId');
  @override
  late final GeneratedColumn<String> postId = GeneratedColumn<String>(
      'post_id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _usernameMeta =
      const VerificationMeta('username');
  @override
  late final GeneratedColumn<String> username = GeneratedColumn<String>(
      'username', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  @override
  List<GeneratedColumn> get $columns => [postId, username];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'explore_likes';
  @override
  VerificationContext validateIntegrity(Insertable<DbExploreLike> instance,
      {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('post_id')) {
      context.handle(_postIdMeta,
          postId.isAcceptableOrUnknown(data['post_id']!, _postIdMeta));
    } else if (isInserting) {
      context.missing(_postIdMeta);
    }
    if (data.containsKey('username')) {
      context.handle(_usernameMeta,
          username.isAcceptableOrUnknown(data['username']!, _usernameMeta));
    } else if (isInserting) {
      context.missing(_usernameMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {postId, username};
  @override
  DbExploreLike map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return DbExploreLike(
      postId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}post_id'])!,
      username: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}username'])!,
    );
  }

  @override
  $ExploreLikesTable createAlias(String alias) {
    return $ExploreLikesTable(attachedDatabase, alias);
  }
}

class DbExploreLike extends DataClass implements Insertable<DbExploreLike> {
  final String postId;
  final String username;
  const DbExploreLike({required this.postId, required this.username});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['post_id'] = Variable<String>(postId);
    map['username'] = Variable<String>(username);
    return map;
  }

  ExploreLikesCompanion toCompanion(bool nullToAbsent) {
    return ExploreLikesCompanion(
      postId: Value(postId),
      username: Value(username),
    );
  }

  factory DbExploreLike.fromJson(Map<String, dynamic> json,
      {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return DbExploreLike(
      postId: serializer.fromJson<String>(json['postId']),
      username: serializer.fromJson<String>(json['username']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'postId': serializer.toJson<String>(postId),
      'username': serializer.toJson<String>(username),
    };
  }

  DbExploreLike copyWith({String? postId, String? username}) => DbExploreLike(
        postId: postId ?? this.postId,
        username: username ?? this.username,
      );
  DbExploreLike copyWithCompanion(ExploreLikesCompanion data) {
    return DbExploreLike(
      postId: data.postId.present ? data.postId.value : this.postId,
      username: data.username.present ? data.username.value : this.username,
    );
  }

  @override
  String toString() {
    return (StringBuffer('DbExploreLike(')
          ..write('postId: $postId, ')
          ..write('username: $username')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(postId, username);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is DbExploreLike &&
          other.postId == this.postId &&
          other.username == this.username);
}

class ExploreLikesCompanion extends UpdateCompanion<DbExploreLike> {
  final Value<String> postId;
  final Value<String> username;
  final Value<int> rowid;
  const ExploreLikesCompanion({
    this.postId = const Value.absent(),
    this.username = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ExploreLikesCompanion.insert({
    required String postId,
    required String username,
    this.rowid = const Value.absent(),
  })  : postId = Value(postId),
        username = Value(username);
  static Insertable<DbExploreLike> custom({
    Expression<String>? postId,
    Expression<String>? username,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (postId != null) 'post_id': postId,
      if (username != null) 'username': username,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ExploreLikesCompanion copyWith(
      {Value<String>? postId, Value<String>? username, Value<int>? rowid}) {
    return ExploreLikesCompanion(
      postId: postId ?? this.postId,
      username: username ?? this.username,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (postId.present) {
      map['post_id'] = Variable<String>(postId.value);
    }
    if (username.present) {
      map['username'] = Variable<String>(username.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ExploreLikesCompanion(')
          ..write('postId: $postId, ')
          ..write('username: $username, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $MentionsTable extends Mentions
    with TableInfo<$MentionsTable, DbMention> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $MentionsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
      'id', aliasedName, false,
      hasAutoIncrement: true,
      type: DriftSqlType.int,
      requiredDuringInsert: false,
      defaultConstraints:
          GeneratedColumn.constraintIsAlways('PRIMARY KEY AUTOINCREMENT'));
  static const VerificationMeta _postIdMeta = const VerificationMeta('postId');
  @override
  late final GeneratedColumn<String> postId = GeneratedColumn<String>(
      'post_id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _mentionedUsernameMeta =
      const VerificationMeta('mentionedUsername');
  @override
  late final GeneratedColumn<String> mentionedUsername =
      GeneratedColumn<String>('mentioned_username', aliasedName, false,
          type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _authorUsernameMeta =
      const VerificationMeta('authorUsername');
  @override
  late final GeneratedColumn<String> authorUsername = GeneratedColumn<String>(
      'author_username', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _isReadMeta = const VerificationMeta('isRead');
  @override
  late final GeneratedColumn<bool> isRead = GeneratedColumn<bool>(
      'is_read', aliasedName, false,
      type: DriftSqlType.bool,
      requiredDuringInsert: false,
      defaultConstraints:
          GeneratedColumn.constraintIsAlways('CHECK ("is_read" IN (0, 1))'),
      defaultValue: const Constant(false));
  static const VerificationMeta _createdAtMeta =
      const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<int> createdAt = GeneratedColumn<int>(
      'created_at', aliasedName, false,
      type: DriftSqlType.int, requiredDuringInsert: true);
  @override
  List<GeneratedColumn> get $columns =>
      [id, postId, mentionedUsername, authorUsername, isRead, createdAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'mentions';
  @override
  VerificationContext validateIntegrity(Insertable<DbMention> instance,
      {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('post_id')) {
      context.handle(_postIdMeta,
          postId.isAcceptableOrUnknown(data['post_id']!, _postIdMeta));
    } else if (isInserting) {
      context.missing(_postIdMeta);
    }
    if (data.containsKey('mentioned_username')) {
      context.handle(
          _mentionedUsernameMeta,
          mentionedUsername.isAcceptableOrUnknown(
              data['mentioned_username']!, _mentionedUsernameMeta));
    } else if (isInserting) {
      context.missing(_mentionedUsernameMeta);
    }
    if (data.containsKey('author_username')) {
      context.handle(
          _authorUsernameMeta,
          authorUsername.isAcceptableOrUnknown(
              data['author_username']!, _authorUsernameMeta));
    } else if (isInserting) {
      context.missing(_authorUsernameMeta);
    }
    if (data.containsKey('is_read')) {
      context.handle(_isReadMeta,
          isRead.isAcceptableOrUnknown(data['is_read']!, _isReadMeta));
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta,
          createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  DbMention map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return DbMention(
      id: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}id'])!,
      postId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}post_id'])!,
      mentionedUsername: attachedDatabase.typeMapping.read(
          DriftSqlType.string, data['${effectivePrefix}mentioned_username'])!,
      authorUsername: attachedDatabase.typeMapping.read(
          DriftSqlType.string, data['${effectivePrefix}author_username'])!,
      isRead: attachedDatabase.typeMapping
          .read(DriftSqlType.bool, data['${effectivePrefix}is_read'])!,
      createdAt: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}created_at'])!,
    );
  }

  @override
  $MentionsTable createAlias(String alias) {
    return $MentionsTable(attachedDatabase, alias);
  }
}

class DbMention extends DataClass implements Insertable<DbMention> {
  final int id;
  final String postId;
  final String mentionedUsername;
  final String authorUsername;
  final bool isRead;
  final int createdAt;
  const DbMention(
      {required this.id,
      required this.postId,
      required this.mentionedUsername,
      required this.authorUsername,
      required this.isRead,
      required this.createdAt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['post_id'] = Variable<String>(postId);
    map['mentioned_username'] = Variable<String>(mentionedUsername);
    map['author_username'] = Variable<String>(authorUsername);
    map['is_read'] = Variable<bool>(isRead);
    map['created_at'] = Variable<int>(createdAt);
    return map;
  }

  MentionsCompanion toCompanion(bool nullToAbsent) {
    return MentionsCompanion(
      id: Value(id),
      postId: Value(postId),
      mentionedUsername: Value(mentionedUsername),
      authorUsername: Value(authorUsername),
      isRead: Value(isRead),
      createdAt: Value(createdAt),
    );
  }

  factory DbMention.fromJson(Map<String, dynamic> json,
      {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return DbMention(
      id: serializer.fromJson<int>(json['id']),
      postId: serializer.fromJson<String>(json['postId']),
      mentionedUsername: serializer.fromJson<String>(json['mentionedUsername']),
      authorUsername: serializer.fromJson<String>(json['authorUsername']),
      isRead: serializer.fromJson<bool>(json['isRead']),
      createdAt: serializer.fromJson<int>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'postId': serializer.toJson<String>(postId),
      'mentionedUsername': serializer.toJson<String>(mentionedUsername),
      'authorUsername': serializer.toJson<String>(authorUsername),
      'isRead': serializer.toJson<bool>(isRead),
      'createdAt': serializer.toJson<int>(createdAt),
    };
  }

  DbMention copyWith(
          {int? id,
          String? postId,
          String? mentionedUsername,
          String? authorUsername,
          bool? isRead,
          int? createdAt}) =>
      DbMention(
        id: id ?? this.id,
        postId: postId ?? this.postId,
        mentionedUsername: mentionedUsername ?? this.mentionedUsername,
        authorUsername: authorUsername ?? this.authorUsername,
        isRead: isRead ?? this.isRead,
        createdAt: createdAt ?? this.createdAt,
      );
  DbMention copyWithCompanion(MentionsCompanion data) {
    return DbMention(
      id: data.id.present ? data.id.value : this.id,
      postId: data.postId.present ? data.postId.value : this.postId,
      mentionedUsername: data.mentionedUsername.present
          ? data.mentionedUsername.value
          : this.mentionedUsername,
      authorUsername: data.authorUsername.present
          ? data.authorUsername.value
          : this.authorUsername,
      isRead: data.isRead.present ? data.isRead.value : this.isRead,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('DbMention(')
          ..write('id: $id, ')
          ..write('postId: $postId, ')
          ..write('mentionedUsername: $mentionedUsername, ')
          ..write('authorUsername: $authorUsername, ')
          ..write('isRead: $isRead, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
      id, postId, mentionedUsername, authorUsername, isRead, createdAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is DbMention &&
          other.id == this.id &&
          other.postId == this.postId &&
          other.mentionedUsername == this.mentionedUsername &&
          other.authorUsername == this.authorUsername &&
          other.isRead == this.isRead &&
          other.createdAt == this.createdAt);
}

class MentionsCompanion extends UpdateCompanion<DbMention> {
  final Value<int> id;
  final Value<String> postId;
  final Value<String> mentionedUsername;
  final Value<String> authorUsername;
  final Value<bool> isRead;
  final Value<int> createdAt;
  const MentionsCompanion({
    this.id = const Value.absent(),
    this.postId = const Value.absent(),
    this.mentionedUsername = const Value.absent(),
    this.authorUsername = const Value.absent(),
    this.isRead = const Value.absent(),
    this.createdAt = const Value.absent(),
  });
  MentionsCompanion.insert({
    this.id = const Value.absent(),
    required String postId,
    required String mentionedUsername,
    required String authorUsername,
    this.isRead = const Value.absent(),
    required int createdAt,
  })  : postId = Value(postId),
        mentionedUsername = Value(mentionedUsername),
        authorUsername = Value(authorUsername),
        createdAt = Value(createdAt);
  static Insertable<DbMention> custom({
    Expression<int>? id,
    Expression<String>? postId,
    Expression<String>? mentionedUsername,
    Expression<String>? authorUsername,
    Expression<bool>? isRead,
    Expression<int>? createdAt,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (postId != null) 'post_id': postId,
      if (mentionedUsername != null) 'mentioned_username': mentionedUsername,
      if (authorUsername != null) 'author_username': authorUsername,
      if (isRead != null) 'is_read': isRead,
      if (createdAt != null) 'created_at': createdAt,
    });
  }

  MentionsCompanion copyWith(
      {Value<int>? id,
      Value<String>? postId,
      Value<String>? mentionedUsername,
      Value<String>? authorUsername,
      Value<bool>? isRead,
      Value<int>? createdAt}) {
    return MentionsCompanion(
      id: id ?? this.id,
      postId: postId ?? this.postId,
      mentionedUsername: mentionedUsername ?? this.mentionedUsername,
      authorUsername: authorUsername ?? this.authorUsername,
      isRead: isRead ?? this.isRead,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (postId.present) {
      map['post_id'] = Variable<String>(postId.value);
    }
    if (mentionedUsername.present) {
      map['mentioned_username'] = Variable<String>(mentionedUsername.value);
    }
    if (authorUsername.present) {
      map['author_username'] = Variable<String>(authorUsername.value);
    }
    if (isRead.present) {
      map['is_read'] = Variable<bool>(isRead.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<int>(createdAt.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('MentionsCompanion(')
          ..write('id: $id, ')
          ..write('postId: $postId, ')
          ..write('mentionedUsername: $mentionedUsername, ')
          ..write('authorUsername: $authorUsername, ')
          ..write('isRead: $isRead, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }
}

class $PendingMediaQueueTable extends PendingMediaQueue
    with TableInfo<$PendingMediaQueueTable, DbPendingMedia> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $PendingMediaQueueTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
      'id', aliasedName, false,
      hasAutoIncrement: true,
      type: DriftSqlType.int,
      requiredDuringInsert: false,
      defaultConstraints:
          GeneratedColumn.constraintIsAlways('PRIMARY KEY AUTOINCREMENT'));
  static const VerificationMeta _keyMeta = const VerificationMeta('key');
  @override
  late final GeneratedColumn<String> key = GeneratedColumn<String>(
      'key', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _peerIdMeta = const VerificationMeta('peerId');
  @override
  late final GeneratedColumn<String> peerId = GeneratedColumn<String>(
      'peer_id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _localPathMeta =
      const VerificationMeta('localPath');
  @override
  late final GeneratedColumn<String> localPath = GeneratedColumn<String>(
      'local_path', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _statusMeta = const VerificationMeta('status');
  @override
  late final GeneratedColumn<String> status = GeneratedColumn<String>(
      'status', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _createdAtMeta =
      const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<int> createdAt = GeneratedColumn<int>(
      'created_at', aliasedName, false,
      type: DriftSqlType.int, requiredDuringInsert: true);
  @override
  List<GeneratedColumn> get $columns =>
      [id, key, peerId, localPath, status, createdAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'pending_media_queue';
  @override
  VerificationContext validateIntegrity(Insertable<DbPendingMedia> instance,
      {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('key')) {
      context.handle(
          _keyMeta, key.isAcceptableOrUnknown(data['key']!, _keyMeta));
    } else if (isInserting) {
      context.missing(_keyMeta);
    }
    if (data.containsKey('peer_id')) {
      context.handle(_peerIdMeta,
          peerId.isAcceptableOrUnknown(data['peer_id']!, _peerIdMeta));
    } else if (isInserting) {
      context.missing(_peerIdMeta);
    }
    if (data.containsKey('local_path')) {
      context.handle(_localPathMeta,
          localPath.isAcceptableOrUnknown(data['local_path']!, _localPathMeta));
    } else if (isInserting) {
      context.missing(_localPathMeta);
    }
    if (data.containsKey('status')) {
      context.handle(_statusMeta,
          status.isAcceptableOrUnknown(data['status']!, _statusMeta));
    } else if (isInserting) {
      context.missing(_statusMeta);
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta,
          createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  DbPendingMedia map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return DbPendingMedia(
      id: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}id'])!,
      key: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}key'])!,
      peerId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}peer_id'])!,
      localPath: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}local_path'])!,
      status: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}status'])!,
      createdAt: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}created_at'])!,
    );
  }

  @override
  $PendingMediaQueueTable createAlias(String alias) {
    return $PendingMediaQueueTable(attachedDatabase, alias);
  }
}

class DbPendingMedia extends DataClass implements Insertable<DbPendingMedia> {
  final int id;
  final String key;
  final String peerId;
  final String localPath;
  final String status;
  final int createdAt;
  const DbPendingMedia(
      {required this.id,
      required this.key,
      required this.peerId,
      required this.localPath,
      required this.status,
      required this.createdAt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['key'] = Variable<String>(key);
    map['peer_id'] = Variable<String>(peerId);
    map['local_path'] = Variable<String>(localPath);
    map['status'] = Variable<String>(status);
    map['created_at'] = Variable<int>(createdAt);
    return map;
  }

  PendingMediaQueueCompanion toCompanion(bool nullToAbsent) {
    return PendingMediaQueueCompanion(
      id: Value(id),
      key: Value(key),
      peerId: Value(peerId),
      localPath: Value(localPath),
      status: Value(status),
      createdAt: Value(createdAt),
    );
  }

  factory DbPendingMedia.fromJson(Map<String, dynamic> json,
      {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return DbPendingMedia(
      id: serializer.fromJson<int>(json['id']),
      key: serializer.fromJson<String>(json['key']),
      peerId: serializer.fromJson<String>(json['peerId']),
      localPath: serializer.fromJson<String>(json['localPath']),
      status: serializer.fromJson<String>(json['status']),
      createdAt: serializer.fromJson<int>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'key': serializer.toJson<String>(key),
      'peerId': serializer.toJson<String>(peerId),
      'localPath': serializer.toJson<String>(localPath),
      'status': serializer.toJson<String>(status),
      'createdAt': serializer.toJson<int>(createdAt),
    };
  }

  DbPendingMedia copyWith(
          {int? id,
          String? key,
          String? peerId,
          String? localPath,
          String? status,
          int? createdAt}) =>
      DbPendingMedia(
        id: id ?? this.id,
        key: key ?? this.key,
        peerId: peerId ?? this.peerId,
        localPath: localPath ?? this.localPath,
        status: status ?? this.status,
        createdAt: createdAt ?? this.createdAt,
      );
  DbPendingMedia copyWithCompanion(PendingMediaQueueCompanion data) {
    return DbPendingMedia(
      id: data.id.present ? data.id.value : this.id,
      key: data.key.present ? data.key.value : this.key,
      peerId: data.peerId.present ? data.peerId.value : this.peerId,
      localPath: data.localPath.present ? data.localPath.value : this.localPath,
      status: data.status.present ? data.status.value : this.status,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('DbPendingMedia(')
          ..write('id: $id, ')
          ..write('key: $key, ')
          ..write('peerId: $peerId, ')
          ..write('localPath: $localPath, ')
          ..write('status: $status, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(id, key, peerId, localPath, status, createdAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is DbPendingMedia &&
          other.id == this.id &&
          other.key == this.key &&
          other.peerId == this.peerId &&
          other.localPath == this.localPath &&
          other.status == this.status &&
          other.createdAt == this.createdAt);
}

class PendingMediaQueueCompanion extends UpdateCompanion<DbPendingMedia> {
  final Value<int> id;
  final Value<String> key;
  final Value<String> peerId;
  final Value<String> localPath;
  final Value<String> status;
  final Value<int> createdAt;
  const PendingMediaQueueCompanion({
    this.id = const Value.absent(),
    this.key = const Value.absent(),
    this.peerId = const Value.absent(),
    this.localPath = const Value.absent(),
    this.status = const Value.absent(),
    this.createdAt = const Value.absent(),
  });
  PendingMediaQueueCompanion.insert({
    this.id = const Value.absent(),
    required String key,
    required String peerId,
    required String localPath,
    required String status,
    required int createdAt,
  })  : key = Value(key),
        peerId = Value(peerId),
        localPath = Value(localPath),
        status = Value(status),
        createdAt = Value(createdAt);
  static Insertable<DbPendingMedia> custom({
    Expression<int>? id,
    Expression<String>? key,
    Expression<String>? peerId,
    Expression<String>? localPath,
    Expression<String>? status,
    Expression<int>? createdAt,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (key != null) 'key': key,
      if (peerId != null) 'peer_id': peerId,
      if (localPath != null) 'local_path': localPath,
      if (status != null) 'status': status,
      if (createdAt != null) 'created_at': createdAt,
    });
  }

  PendingMediaQueueCompanion copyWith(
      {Value<int>? id,
      Value<String>? key,
      Value<String>? peerId,
      Value<String>? localPath,
      Value<String>? status,
      Value<int>? createdAt}) {
    return PendingMediaQueueCompanion(
      id: id ?? this.id,
      key: key ?? this.key,
      peerId: peerId ?? this.peerId,
      localPath: localPath ?? this.localPath,
      status: status ?? this.status,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (key.present) {
      map['key'] = Variable<String>(key.value);
    }
    if (peerId.present) {
      map['peer_id'] = Variable<String>(peerId.value);
    }
    if (localPath.present) {
      map['local_path'] = Variable<String>(localPath.value);
    }
    if (status.present) {
      map['status'] = Variable<String>(status.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<int>(createdAt.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('PendingMediaQueueCompanion(')
          ..write('id: $id, ')
          ..write('key: $key, ')
          ..write('peerId: $peerId, ')
          ..write('localPath: $localPath, ')
          ..write('status: $status, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }
}

abstract class _$AppDatabase extends GeneratedDatabase {
  _$AppDatabase(QueryExecutor e) : super(e);
  $AppDatabaseManager get managers => $AppDatabaseManager(this);
  late final $UsersTable users = $UsersTable(this);
  late final $OfflineInboxTable offlineInbox = $OfflineInboxTable(this);
  late final $ChatsTable chats = $ChatsTable(this);
  late final $MessagesTable messages = $MessagesTable(this);
  late final $GroupsTable groups = $GroupsTable(this);
  late final $GroupMembersTable groupMembers = $GroupMembersTable(this);
  late final $ExplorePostsTable explorePosts = $ExplorePostsTable(this);
  late final $ExploreCommentsTable exploreComments =
      $ExploreCommentsTable(this);
  late final $ExploreLikesTable exploreLikes = $ExploreLikesTable(this);
  late final $MentionsTable mentions = $MentionsTable(this);
  late final $PendingMediaQueueTable pendingMediaQueue =
      $PendingMediaQueueTable(this);
  late final Index offlineInboxServerId = Index('offline_inbox_server_id',
      'CREATE UNIQUE INDEX offline_inbox_server_id ON offline_inbox (server_id)');
  late final Index offlineInboxRecipientCreated = Index(
      'offline_inbox_recipient_created',
      'CREATE INDEX offline_inbox_recipient_created ON offline_inbox (recipient_username, created_at)');
  late final Index messagesPeerCreated = Index('messages_peer_created',
      'CREATE INDEX messages_peer_created ON messages (peer_username, created_at)');
  late final Index messagesGroupCreated = Index('messages_group_created',
      'CREATE INDEX messages_group_created ON messages (group_id, created_at)');
  late final Index messagesPending = Index('messages_pending',
      'CREATE INDEX messages_pending ON messages (delivery_status, next_attempt_at)');
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [
        users,
        offlineInbox,
        chats,
        messages,
        groups,
        groupMembers,
        explorePosts,
        exploreComments,
        exploreLikes,
        mentions,
        pendingMediaQueue,
        offlineInboxServerId,
        offlineInboxRecipientCreated,
        messagesPeerCreated,
        messagesGroupCreated,
        messagesPending
      ];
}

typedef $$UsersTableCreateCompanionBuilder = UsersCompanion Function({
  Value<int> githubId,
  required String username,
  Value<String> avatarUrl,
  Value<String> irohNodeId,
  Value<String> publicKey,
  Value<String> mlkem768PublicKeyB64,
  Value<int?> lastSeen,
  required int createdAt,
});
typedef $$UsersTableUpdateCompanionBuilder = UsersCompanion Function({
  Value<int> githubId,
  Value<String> username,
  Value<String> avatarUrl,
  Value<String> irohNodeId,
  Value<String> publicKey,
  Value<String> mlkem768PublicKeyB64,
  Value<int?> lastSeen,
  Value<int> createdAt,
});

class $$UsersTableFilterComposer extends Composer<_$AppDatabase, $UsersTable> {
  $$UsersTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get githubId => $composableBuilder(
      column: $table.githubId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get username => $composableBuilder(
      column: $table.username, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get avatarUrl => $composableBuilder(
      column: $table.avatarUrl, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get irohNodeId => $composableBuilder(
      column: $table.irohNodeId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get publicKey => $composableBuilder(
      column: $table.publicKey, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get mlkem768PublicKeyB64 => $composableBuilder(
      column: $table.mlkem768PublicKeyB64,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get lastSeen => $composableBuilder(
      column: $table.lastSeen, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnFilters(column));
}

class $$UsersTableOrderingComposer
    extends Composer<_$AppDatabase, $UsersTable> {
  $$UsersTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get githubId => $composableBuilder(
      column: $table.githubId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get username => $composableBuilder(
      column: $table.username, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get avatarUrl => $composableBuilder(
      column: $table.avatarUrl, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get irohNodeId => $composableBuilder(
      column: $table.irohNodeId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get publicKey => $composableBuilder(
      column: $table.publicKey, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get mlkem768PublicKeyB64 => $composableBuilder(
      column: $table.mlkem768PublicKeyB64,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get lastSeen => $composableBuilder(
      column: $table.lastSeen, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnOrderings(column));
}

class $$UsersTableAnnotationComposer
    extends Composer<_$AppDatabase, $UsersTable> {
  $$UsersTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get githubId =>
      $composableBuilder(column: $table.githubId, builder: (column) => column);

  GeneratedColumn<String> get username =>
      $composableBuilder(column: $table.username, builder: (column) => column);

  GeneratedColumn<String> get avatarUrl =>
      $composableBuilder(column: $table.avatarUrl, builder: (column) => column);

  GeneratedColumn<String> get irohNodeId => $composableBuilder(
      column: $table.irohNodeId, builder: (column) => column);

  GeneratedColumn<String> get publicKey =>
      $composableBuilder(column: $table.publicKey, builder: (column) => column);

  GeneratedColumn<String> get mlkem768PublicKeyB64 => $composableBuilder(
      column: $table.mlkem768PublicKeyB64, builder: (column) => column);

  GeneratedColumn<int> get lastSeen =>
      $composableBuilder(column: $table.lastSeen, builder: (column) => column);

  GeneratedColumn<int> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);
}

class $$UsersTableTableManager extends RootTableManager<
    _$AppDatabase,
    $UsersTable,
    DbUser,
    $$UsersTableFilterComposer,
    $$UsersTableOrderingComposer,
    $$UsersTableAnnotationComposer,
    $$UsersTableCreateCompanionBuilder,
    $$UsersTableUpdateCompanionBuilder,
    (DbUser, BaseReferences<_$AppDatabase, $UsersTable, DbUser>),
    DbUser,
    PrefetchHooks Function()> {
  $$UsersTableTableManager(_$AppDatabase db, $UsersTable table)
      : super(TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$UsersTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$UsersTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$UsersTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            Value<int> githubId = const Value.absent(),
            Value<String> username = const Value.absent(),
            Value<String> avatarUrl = const Value.absent(),
            Value<String> irohNodeId = const Value.absent(),
            Value<String> publicKey = const Value.absent(),
            Value<String> mlkem768PublicKeyB64 = const Value.absent(),
            Value<int?> lastSeen = const Value.absent(),
            Value<int> createdAt = const Value.absent(),
          }) =>
              UsersCompanion(
            githubId: githubId,
            username: username,
            avatarUrl: avatarUrl,
            irohNodeId: irohNodeId,
            publicKey: publicKey,
            mlkem768PublicKeyB64: mlkem768PublicKeyB64,
            lastSeen: lastSeen,
            createdAt: createdAt,
          ),
          createCompanionCallback: ({
            Value<int> githubId = const Value.absent(),
            required String username,
            Value<String> avatarUrl = const Value.absent(),
            Value<String> irohNodeId = const Value.absent(),
            Value<String> publicKey = const Value.absent(),
            Value<String> mlkem768PublicKeyB64 = const Value.absent(),
            Value<int?> lastSeen = const Value.absent(),
            required int createdAt,
          }) =>
              UsersCompanion.insert(
            githubId: githubId,
            username: username,
            avatarUrl: avatarUrl,
            irohNodeId: irohNodeId,
            publicKey: publicKey,
            mlkem768PublicKeyB64: mlkem768PublicKeyB64,
            lastSeen: lastSeen,
            createdAt: createdAt,
          ),
          withReferenceMapper: (p0) => p0
              .map((e) => (
                    e.readTable<$UsersTable, DbUser>(table),
                    BaseReferences<_$AppDatabase, $UsersTable, DbUser>(
                        db, table, e)
                  ))
              .toList(),
          prefetchHooksCallback: null,
        ));
}

typedef $$UsersTableProcessedTableManager = ProcessedTableManager<
    _$AppDatabase,
    $UsersTable,
    DbUser,
    $$UsersTableFilterComposer,
    $$UsersTableOrderingComposer,
    $$UsersTableAnnotationComposer,
    $$UsersTableCreateCompanionBuilder,
    $$UsersTableUpdateCompanionBuilder,
    (DbUser, BaseReferences<_$AppDatabase, $UsersTable, DbUser>),
    DbUser,
    PrefetchHooks Function()>;
typedef $$OfflineInboxTableCreateCompanionBuilder = OfflineInboxCompanion
    Function({
  Value<int> id,
  Value<String> serverId,
  required String recipientUsername,
  required String senderUsername,
  Value<String?> groupId,
  required String encryptedPayload,
  Value<String> nonce,
  required int createdAt,
});
typedef $$OfflineInboxTableUpdateCompanionBuilder = OfflineInboxCompanion
    Function({
  Value<int> id,
  Value<String> serverId,
  Value<String> recipientUsername,
  Value<String> senderUsername,
  Value<String?> groupId,
  Value<String> encryptedPayload,
  Value<String> nonce,
  Value<int> createdAt,
});

class $$OfflineInboxTableFilterComposer
    extends Composer<_$AppDatabase, $OfflineInboxTable> {
  $$OfflineInboxTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get serverId => $composableBuilder(
      column: $table.serverId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get recipientUsername => $composableBuilder(
      column: $table.recipientUsername,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get senderUsername => $composableBuilder(
      column: $table.senderUsername,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get groupId => $composableBuilder(
      column: $table.groupId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get encryptedPayload => $composableBuilder(
      column: $table.encryptedPayload,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get nonce => $composableBuilder(
      column: $table.nonce, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnFilters(column));
}

class $$OfflineInboxTableOrderingComposer
    extends Composer<_$AppDatabase, $OfflineInboxTable> {
  $$OfflineInboxTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get serverId => $composableBuilder(
      column: $table.serverId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get recipientUsername => $composableBuilder(
      column: $table.recipientUsername,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get senderUsername => $composableBuilder(
      column: $table.senderUsername,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get groupId => $composableBuilder(
      column: $table.groupId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get encryptedPayload => $composableBuilder(
      column: $table.encryptedPayload,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get nonce => $composableBuilder(
      column: $table.nonce, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnOrderings(column));
}

class $$OfflineInboxTableAnnotationComposer
    extends Composer<_$AppDatabase, $OfflineInboxTable> {
  $$OfflineInboxTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get serverId =>
      $composableBuilder(column: $table.serverId, builder: (column) => column);

  GeneratedColumn<String> get recipientUsername => $composableBuilder(
      column: $table.recipientUsername, builder: (column) => column);

  GeneratedColumn<String> get senderUsername => $composableBuilder(
      column: $table.senderUsername, builder: (column) => column);

  GeneratedColumn<String> get groupId =>
      $composableBuilder(column: $table.groupId, builder: (column) => column);

  GeneratedColumn<String> get encryptedPayload => $composableBuilder(
      column: $table.encryptedPayload, builder: (column) => column);

  GeneratedColumn<String> get nonce =>
      $composableBuilder(column: $table.nonce, builder: (column) => column);

  GeneratedColumn<int> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);
}

class $$OfflineInboxTableTableManager extends RootTableManager<
    _$AppDatabase,
    $OfflineInboxTable,
    DbOfflineInbox,
    $$OfflineInboxTableFilterComposer,
    $$OfflineInboxTableOrderingComposer,
    $$OfflineInboxTableAnnotationComposer,
    $$OfflineInboxTableCreateCompanionBuilder,
    $$OfflineInboxTableUpdateCompanionBuilder,
    (
      DbOfflineInbox,
      BaseReferences<_$AppDatabase, $OfflineInboxTable, DbOfflineInbox>
    ),
    DbOfflineInbox,
    PrefetchHooks Function()> {
  $$OfflineInboxTableTableManager(_$AppDatabase db, $OfflineInboxTable table)
      : super(TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$OfflineInboxTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$OfflineInboxTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$OfflineInboxTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            Value<int> id = const Value.absent(),
            Value<String> serverId = const Value.absent(),
            Value<String> recipientUsername = const Value.absent(),
            Value<String> senderUsername = const Value.absent(),
            Value<String?> groupId = const Value.absent(),
            Value<String> encryptedPayload = const Value.absent(),
            Value<String> nonce = const Value.absent(),
            Value<int> createdAt = const Value.absent(),
          }) =>
              OfflineInboxCompanion(
            id: id,
            serverId: serverId,
            recipientUsername: recipientUsername,
            senderUsername: senderUsername,
            groupId: groupId,
            encryptedPayload: encryptedPayload,
            nonce: nonce,
            createdAt: createdAt,
          ),
          createCompanionCallback: ({
            Value<int> id = const Value.absent(),
            Value<String> serverId = const Value.absent(),
            required String recipientUsername,
            required String senderUsername,
            Value<String?> groupId = const Value.absent(),
            required String encryptedPayload,
            Value<String> nonce = const Value.absent(),
            required int createdAt,
          }) =>
              OfflineInboxCompanion.insert(
            id: id,
            serverId: serverId,
            recipientUsername: recipientUsername,
            senderUsername: senderUsername,
            groupId: groupId,
            encryptedPayload: encryptedPayload,
            nonce: nonce,
            createdAt: createdAt,
          ),
          withReferenceMapper: (p0) => p0
              .map((e) => (
                    e.readTable<$OfflineInboxTable, DbOfflineInbox>(table),
                    BaseReferences<_$AppDatabase, $OfflineInboxTable,
                        DbOfflineInbox>(db, table, e)
                  ))
              .toList(),
          prefetchHooksCallback: null,
        ));
}

typedef $$OfflineInboxTableProcessedTableManager = ProcessedTableManager<
    _$AppDatabase,
    $OfflineInboxTable,
    DbOfflineInbox,
    $$OfflineInboxTableFilterComposer,
    $$OfflineInboxTableOrderingComposer,
    $$OfflineInboxTableAnnotationComposer,
    $$OfflineInboxTableCreateCompanionBuilder,
    $$OfflineInboxTableUpdateCompanionBuilder,
    (
      DbOfflineInbox,
      BaseReferences<_$AppDatabase, $OfflineInboxTable, DbOfflineInbox>
    ),
    DbOfflineInbox,
    PrefetchHooks Function()>;
typedef $$ChatsTableCreateCompanionBuilder = ChatsCompanion Function({
  Value<int> id,
  required String title,
  Value<String> lastMessage,
  required int lastMessageAt,
  Value<int> unreadCount,
  Value<String> participantsJson,
  required int createdAt,
});
typedef $$ChatsTableUpdateCompanionBuilder = ChatsCompanion Function({
  Value<int> id,
  Value<String> title,
  Value<String> lastMessage,
  Value<int> lastMessageAt,
  Value<int> unreadCount,
  Value<String> participantsJson,
  Value<int> createdAt,
});

class $$ChatsTableFilterComposer extends Composer<_$AppDatabase, $ChatsTable> {
  $$ChatsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get title => $composableBuilder(
      column: $table.title, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get lastMessage => $composableBuilder(
      column: $table.lastMessage, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get lastMessageAt => $composableBuilder(
      column: $table.lastMessageAt, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get unreadCount => $composableBuilder(
      column: $table.unreadCount, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get participantsJson => $composableBuilder(
      column: $table.participantsJson,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnFilters(column));
}

class $$ChatsTableOrderingComposer
    extends Composer<_$AppDatabase, $ChatsTable> {
  $$ChatsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get title => $composableBuilder(
      column: $table.title, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get lastMessage => $composableBuilder(
      column: $table.lastMessage, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get lastMessageAt => $composableBuilder(
      column: $table.lastMessageAt,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get unreadCount => $composableBuilder(
      column: $table.unreadCount, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get participantsJson => $composableBuilder(
      column: $table.participantsJson,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnOrderings(column));
}

class $$ChatsTableAnnotationComposer
    extends Composer<_$AppDatabase, $ChatsTable> {
  $$ChatsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get title =>
      $composableBuilder(column: $table.title, builder: (column) => column);

  GeneratedColumn<String> get lastMessage => $composableBuilder(
      column: $table.lastMessage, builder: (column) => column);

  GeneratedColumn<int> get lastMessageAt => $composableBuilder(
      column: $table.lastMessageAt, builder: (column) => column);

  GeneratedColumn<int> get unreadCount => $composableBuilder(
      column: $table.unreadCount, builder: (column) => column);

  GeneratedColumn<String> get participantsJson => $composableBuilder(
      column: $table.participantsJson, builder: (column) => column);

  GeneratedColumn<int> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);
}

class $$ChatsTableTableManager extends RootTableManager<
    _$AppDatabase,
    $ChatsTable,
    DbChat,
    $$ChatsTableFilterComposer,
    $$ChatsTableOrderingComposer,
    $$ChatsTableAnnotationComposer,
    $$ChatsTableCreateCompanionBuilder,
    $$ChatsTableUpdateCompanionBuilder,
    (DbChat, BaseReferences<_$AppDatabase, $ChatsTable, DbChat>),
    DbChat,
    PrefetchHooks Function()> {
  $$ChatsTableTableManager(_$AppDatabase db, $ChatsTable table)
      : super(TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$ChatsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$ChatsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$ChatsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            Value<int> id = const Value.absent(),
            Value<String> title = const Value.absent(),
            Value<String> lastMessage = const Value.absent(),
            Value<int> lastMessageAt = const Value.absent(),
            Value<int> unreadCount = const Value.absent(),
            Value<String> participantsJson = const Value.absent(),
            Value<int> createdAt = const Value.absent(),
          }) =>
              ChatsCompanion(
            id: id,
            title: title,
            lastMessage: lastMessage,
            lastMessageAt: lastMessageAt,
            unreadCount: unreadCount,
            participantsJson: participantsJson,
            createdAt: createdAt,
          ),
          createCompanionCallback: ({
            Value<int> id = const Value.absent(),
            required String title,
            Value<String> lastMessage = const Value.absent(),
            required int lastMessageAt,
            Value<int> unreadCount = const Value.absent(),
            Value<String> participantsJson = const Value.absent(),
            required int createdAt,
          }) =>
              ChatsCompanion.insert(
            id: id,
            title: title,
            lastMessage: lastMessage,
            lastMessageAt: lastMessageAt,
            unreadCount: unreadCount,
            participantsJson: participantsJson,
            createdAt: createdAt,
          ),
          withReferenceMapper: (p0) => p0
              .map((e) => (
                    e.readTable<$ChatsTable, DbChat>(table),
                    BaseReferences<_$AppDatabase, $ChatsTable, DbChat>(
                        db, table, e)
                  ))
              .toList(),
          prefetchHooksCallback: null,
        ));
}

typedef $$ChatsTableProcessedTableManager = ProcessedTableManager<
    _$AppDatabase,
    $ChatsTable,
    DbChat,
    $$ChatsTableFilterComposer,
    $$ChatsTableOrderingComposer,
    $$ChatsTableAnnotationComposer,
    $$ChatsTableCreateCompanionBuilder,
    $$ChatsTableUpdateCompanionBuilder,
    (DbChat, BaseReferences<_$AppDatabase, $ChatsTable, DbChat>),
    DbChat,
    PrefetchHooks Function()>;
typedef $$MessagesTableCreateCompanionBuilder = MessagesCompanion Function({
  Value<int> id,
  required int chatId,
  required String role,
  required String content,
  Value<String> clientMessageId,
  Value<String?> peerUsername,
  Value<String?> groupId,
  Value<String> deliveryStatus,
  Value<String?> serverMessageId,
  Value<int> attempts,
  Value<int?> nextAttemptAt,
  Value<String?> localMediaPath,
  Value<String?> irohBlobTicket,
  Value<bool> isSyncedToGitHub,
  required int createdAt,
});
typedef $$MessagesTableUpdateCompanionBuilder = MessagesCompanion Function({
  Value<int> id,
  Value<int> chatId,
  Value<String> role,
  Value<String> content,
  Value<String> clientMessageId,
  Value<String?> peerUsername,
  Value<String?> groupId,
  Value<String> deliveryStatus,
  Value<String?> serverMessageId,
  Value<int> attempts,
  Value<int?> nextAttemptAt,
  Value<String?> localMediaPath,
  Value<String?> irohBlobTicket,
  Value<bool> isSyncedToGitHub,
  Value<int> createdAt,
});

class $$MessagesTableFilterComposer
    extends Composer<_$AppDatabase, $MessagesTable> {
  $$MessagesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get chatId => $composableBuilder(
      column: $table.chatId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get role => $composableBuilder(
      column: $table.role, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get content => $composableBuilder(
      column: $table.content, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get clientMessageId => $composableBuilder(
      column: $table.clientMessageId,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get peerUsername => $composableBuilder(
      column: $table.peerUsername, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get groupId => $composableBuilder(
      column: $table.groupId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get deliveryStatus => $composableBuilder(
      column: $table.deliveryStatus,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get serverMessageId => $composableBuilder(
      column: $table.serverMessageId,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get attempts => $composableBuilder(
      column: $table.attempts, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get nextAttemptAt => $composableBuilder(
      column: $table.nextAttemptAt, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get localMediaPath => $composableBuilder(
      column: $table.localMediaPath,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get irohBlobTicket => $composableBuilder(
      column: $table.irohBlobTicket,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<bool> get isSyncedToGitHub => $composableBuilder(
      column: $table.isSyncedToGitHub,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnFilters(column));
}

class $$MessagesTableOrderingComposer
    extends Composer<_$AppDatabase, $MessagesTable> {
  $$MessagesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get chatId => $composableBuilder(
      column: $table.chatId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get role => $composableBuilder(
      column: $table.role, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get content => $composableBuilder(
      column: $table.content, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get clientMessageId => $composableBuilder(
      column: $table.clientMessageId,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get peerUsername => $composableBuilder(
      column: $table.peerUsername,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get groupId => $composableBuilder(
      column: $table.groupId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get deliveryStatus => $composableBuilder(
      column: $table.deliveryStatus,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get serverMessageId => $composableBuilder(
      column: $table.serverMessageId,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get attempts => $composableBuilder(
      column: $table.attempts, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get nextAttemptAt => $composableBuilder(
      column: $table.nextAttemptAt,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get localMediaPath => $composableBuilder(
      column: $table.localMediaPath,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get irohBlobTicket => $composableBuilder(
      column: $table.irohBlobTicket,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<bool> get isSyncedToGitHub => $composableBuilder(
      column: $table.isSyncedToGitHub,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnOrderings(column));
}

class $$MessagesTableAnnotationComposer
    extends Composer<_$AppDatabase, $MessagesTable> {
  $$MessagesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<int> get chatId =>
      $composableBuilder(column: $table.chatId, builder: (column) => column);

  GeneratedColumn<String> get role =>
      $composableBuilder(column: $table.role, builder: (column) => column);

  GeneratedColumn<String> get content =>
      $composableBuilder(column: $table.content, builder: (column) => column);

  GeneratedColumn<String> get clientMessageId => $composableBuilder(
      column: $table.clientMessageId, builder: (column) => column);

  GeneratedColumn<String> get peerUsername => $composableBuilder(
      column: $table.peerUsername, builder: (column) => column);

  GeneratedColumn<String> get groupId =>
      $composableBuilder(column: $table.groupId, builder: (column) => column);

  GeneratedColumn<String> get deliveryStatus => $composableBuilder(
      column: $table.deliveryStatus, builder: (column) => column);

  GeneratedColumn<String> get serverMessageId => $composableBuilder(
      column: $table.serverMessageId, builder: (column) => column);

  GeneratedColumn<int> get attempts =>
      $composableBuilder(column: $table.attempts, builder: (column) => column);

  GeneratedColumn<int> get nextAttemptAt => $composableBuilder(
      column: $table.nextAttemptAt, builder: (column) => column);

  GeneratedColumn<String> get localMediaPath => $composableBuilder(
      column: $table.localMediaPath, builder: (column) => column);

  GeneratedColumn<String> get irohBlobTicket => $composableBuilder(
      column: $table.irohBlobTicket, builder: (column) => column);

  GeneratedColumn<bool> get isSyncedToGitHub => $composableBuilder(
      column: $table.isSyncedToGitHub, builder: (column) => column);

  GeneratedColumn<int> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);
}

class $$MessagesTableTableManager extends RootTableManager<
    _$AppDatabase,
    $MessagesTable,
    DbMessage,
    $$MessagesTableFilterComposer,
    $$MessagesTableOrderingComposer,
    $$MessagesTableAnnotationComposer,
    $$MessagesTableCreateCompanionBuilder,
    $$MessagesTableUpdateCompanionBuilder,
    (DbMessage, BaseReferences<_$AppDatabase, $MessagesTable, DbMessage>),
    DbMessage,
    PrefetchHooks Function()> {
  $$MessagesTableTableManager(_$AppDatabase db, $MessagesTable table)
      : super(TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$MessagesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$MessagesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$MessagesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            Value<int> id = const Value.absent(),
            Value<int> chatId = const Value.absent(),
            Value<String> role = const Value.absent(),
            Value<String> content = const Value.absent(),
            Value<String> clientMessageId = const Value.absent(),
            Value<String?> peerUsername = const Value.absent(),
            Value<String?> groupId = const Value.absent(),
            Value<String> deliveryStatus = const Value.absent(),
            Value<String?> serverMessageId = const Value.absent(),
            Value<int> attempts = const Value.absent(),
            Value<int?> nextAttemptAt = const Value.absent(),
            Value<String?> localMediaPath = const Value.absent(),
            Value<String?> irohBlobTicket = const Value.absent(),
            Value<bool> isSyncedToGitHub = const Value.absent(),
            Value<int> createdAt = const Value.absent(),
          }) =>
              MessagesCompanion(
            id: id,
            chatId: chatId,
            role: role,
            content: content,
            clientMessageId: clientMessageId,
            peerUsername: peerUsername,
            groupId: groupId,
            deliveryStatus: deliveryStatus,
            serverMessageId: serverMessageId,
            attempts: attempts,
            nextAttemptAt: nextAttemptAt,
            localMediaPath: localMediaPath,
            irohBlobTicket: irohBlobTicket,
            isSyncedToGitHub: isSyncedToGitHub,
            createdAt: createdAt,
          ),
          createCompanionCallback: ({
            Value<int> id = const Value.absent(),
            required int chatId,
            required String role,
            required String content,
            Value<String> clientMessageId = const Value.absent(),
            Value<String?> peerUsername = const Value.absent(),
            Value<String?> groupId = const Value.absent(),
            Value<String> deliveryStatus = const Value.absent(),
            Value<String?> serverMessageId = const Value.absent(),
            Value<int> attempts = const Value.absent(),
            Value<int?> nextAttemptAt = const Value.absent(),
            Value<String?> localMediaPath = const Value.absent(),
            Value<String?> irohBlobTicket = const Value.absent(),
            Value<bool> isSyncedToGitHub = const Value.absent(),
            required int createdAt,
          }) =>
              MessagesCompanion.insert(
            id: id,
            chatId: chatId,
            role: role,
            content: content,
            clientMessageId: clientMessageId,
            peerUsername: peerUsername,
            groupId: groupId,
            deliveryStatus: deliveryStatus,
            serverMessageId: serverMessageId,
            attempts: attempts,
            nextAttemptAt: nextAttemptAt,
            localMediaPath: localMediaPath,
            irohBlobTicket: irohBlobTicket,
            isSyncedToGitHub: isSyncedToGitHub,
            createdAt: createdAt,
          ),
          withReferenceMapper: (p0) => p0
              .map((e) => (
                    e.readTable<$MessagesTable, DbMessage>(table),
                    BaseReferences<_$AppDatabase, $MessagesTable, DbMessage>(
                        db, table, e)
                  ))
              .toList(),
          prefetchHooksCallback: null,
        ));
}

typedef $$MessagesTableProcessedTableManager = ProcessedTableManager<
    _$AppDatabase,
    $MessagesTable,
    DbMessage,
    $$MessagesTableFilterComposer,
    $$MessagesTableOrderingComposer,
    $$MessagesTableAnnotationComposer,
    $$MessagesTableCreateCompanionBuilder,
    $$MessagesTableUpdateCompanionBuilder,
    (DbMessage, BaseReferences<_$AppDatabase, $MessagesTable, DbMessage>),
    DbMessage,
    PrefetchHooks Function()>;
typedef $$GroupsTableCreateCompanionBuilder = GroupsCompanion Function({
  required String id,
  required String name,
  required String createdBy,
  Value<String?> linkedGitHubRepo,
  required int createdAt,
  Value<int> rowid,
});
typedef $$GroupsTableUpdateCompanionBuilder = GroupsCompanion Function({
  Value<String> id,
  Value<String> name,
  Value<String> createdBy,
  Value<String?> linkedGitHubRepo,
  Value<int> createdAt,
  Value<int> rowid,
});

class $$GroupsTableFilterComposer
    extends Composer<_$AppDatabase, $GroupsTable> {
  $$GroupsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get name => $composableBuilder(
      column: $table.name, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get createdBy => $composableBuilder(
      column: $table.createdBy, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get linkedGitHubRepo => $composableBuilder(
      column: $table.linkedGitHubRepo,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnFilters(column));
}

class $$GroupsTableOrderingComposer
    extends Composer<_$AppDatabase, $GroupsTable> {
  $$GroupsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get name => $composableBuilder(
      column: $table.name, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get createdBy => $composableBuilder(
      column: $table.createdBy, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get linkedGitHubRepo => $composableBuilder(
      column: $table.linkedGitHubRepo,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnOrderings(column));
}

class $$GroupsTableAnnotationComposer
    extends Composer<_$AppDatabase, $GroupsTable> {
  $$GroupsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<String> get createdBy =>
      $composableBuilder(column: $table.createdBy, builder: (column) => column);

  GeneratedColumn<String> get linkedGitHubRepo => $composableBuilder(
      column: $table.linkedGitHubRepo, builder: (column) => column);

  GeneratedColumn<int> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);
}

class $$GroupsTableTableManager extends RootTableManager<
    _$AppDatabase,
    $GroupsTable,
    DbGroup,
    $$GroupsTableFilterComposer,
    $$GroupsTableOrderingComposer,
    $$GroupsTableAnnotationComposer,
    $$GroupsTableCreateCompanionBuilder,
    $$GroupsTableUpdateCompanionBuilder,
    (DbGroup, BaseReferences<_$AppDatabase, $GroupsTable, DbGroup>),
    DbGroup,
    PrefetchHooks Function()> {
  $$GroupsTableTableManager(_$AppDatabase db, $GroupsTable table)
      : super(TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$GroupsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$GroupsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$GroupsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            Value<String> id = const Value.absent(),
            Value<String> name = const Value.absent(),
            Value<String> createdBy = const Value.absent(),
            Value<String?> linkedGitHubRepo = const Value.absent(),
            Value<int> createdAt = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              GroupsCompanion(
            id: id,
            name: name,
            createdBy: createdBy,
            linkedGitHubRepo: linkedGitHubRepo,
            createdAt: createdAt,
            rowid: rowid,
          ),
          createCompanionCallback: ({
            required String id,
            required String name,
            required String createdBy,
            Value<String?> linkedGitHubRepo = const Value.absent(),
            required int createdAt,
            Value<int> rowid = const Value.absent(),
          }) =>
              GroupsCompanion.insert(
            id: id,
            name: name,
            createdBy: createdBy,
            linkedGitHubRepo: linkedGitHubRepo,
            createdAt: createdAt,
            rowid: rowid,
          ),
          withReferenceMapper: (p0) => p0
              .map((e) => (
                    e.readTable<$GroupsTable, DbGroup>(table),
                    BaseReferences<_$AppDatabase, $GroupsTable, DbGroup>(
                        db, table, e)
                  ))
              .toList(),
          prefetchHooksCallback: null,
        ));
}

typedef $$GroupsTableProcessedTableManager = ProcessedTableManager<
    _$AppDatabase,
    $GroupsTable,
    DbGroup,
    $$GroupsTableFilterComposer,
    $$GroupsTableOrderingComposer,
    $$GroupsTableAnnotationComposer,
    $$GroupsTableCreateCompanionBuilder,
    $$GroupsTableUpdateCompanionBuilder,
    (DbGroup, BaseReferences<_$AppDatabase, $GroupsTable, DbGroup>),
    DbGroup,
    PrefetchHooks Function()>;
typedef $$GroupMembersTableCreateCompanionBuilder = GroupMembersCompanion
    Function({
  required String groupId,
  required String username,
  Value<String> role,
  required int joinedAt,
  Value<int> rowid,
});
typedef $$GroupMembersTableUpdateCompanionBuilder = GroupMembersCompanion
    Function({
  Value<String> groupId,
  Value<String> username,
  Value<String> role,
  Value<int> joinedAt,
  Value<int> rowid,
});

class $$GroupMembersTableFilterComposer
    extends Composer<_$AppDatabase, $GroupMembersTable> {
  $$GroupMembersTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get groupId => $composableBuilder(
      column: $table.groupId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get username => $composableBuilder(
      column: $table.username, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get role => $composableBuilder(
      column: $table.role, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get joinedAt => $composableBuilder(
      column: $table.joinedAt, builder: (column) => ColumnFilters(column));
}

class $$GroupMembersTableOrderingComposer
    extends Composer<_$AppDatabase, $GroupMembersTable> {
  $$GroupMembersTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get groupId => $composableBuilder(
      column: $table.groupId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get username => $composableBuilder(
      column: $table.username, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get role => $composableBuilder(
      column: $table.role, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get joinedAt => $composableBuilder(
      column: $table.joinedAt, builder: (column) => ColumnOrderings(column));
}

class $$GroupMembersTableAnnotationComposer
    extends Composer<_$AppDatabase, $GroupMembersTable> {
  $$GroupMembersTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get groupId =>
      $composableBuilder(column: $table.groupId, builder: (column) => column);

  GeneratedColumn<String> get username =>
      $composableBuilder(column: $table.username, builder: (column) => column);

  GeneratedColumn<String> get role =>
      $composableBuilder(column: $table.role, builder: (column) => column);

  GeneratedColumn<int> get joinedAt =>
      $composableBuilder(column: $table.joinedAt, builder: (column) => column);
}

class $$GroupMembersTableTableManager extends RootTableManager<
    _$AppDatabase,
    $GroupMembersTable,
    DbGroupMember,
    $$GroupMembersTableFilterComposer,
    $$GroupMembersTableOrderingComposer,
    $$GroupMembersTableAnnotationComposer,
    $$GroupMembersTableCreateCompanionBuilder,
    $$GroupMembersTableUpdateCompanionBuilder,
    (
      DbGroupMember,
      BaseReferences<_$AppDatabase, $GroupMembersTable, DbGroupMember>
    ),
    DbGroupMember,
    PrefetchHooks Function()> {
  $$GroupMembersTableTableManager(_$AppDatabase db, $GroupMembersTable table)
      : super(TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$GroupMembersTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$GroupMembersTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$GroupMembersTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            Value<String> groupId = const Value.absent(),
            Value<String> username = const Value.absent(),
            Value<String> role = const Value.absent(),
            Value<int> joinedAt = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              GroupMembersCompanion(
            groupId: groupId,
            username: username,
            role: role,
            joinedAt: joinedAt,
            rowid: rowid,
          ),
          createCompanionCallback: ({
            required String groupId,
            required String username,
            Value<String> role = const Value.absent(),
            required int joinedAt,
            Value<int> rowid = const Value.absent(),
          }) =>
              GroupMembersCompanion.insert(
            groupId: groupId,
            username: username,
            role: role,
            joinedAt: joinedAt,
            rowid: rowid,
          ),
          withReferenceMapper: (p0) => p0
              .map((e) => (
                    e.readTable<$GroupMembersTable, DbGroupMember>(table),
                    BaseReferences<_$AppDatabase, $GroupMembersTable,
                        DbGroupMember>(db, table, e)
                  ))
              .toList(),
          prefetchHooksCallback: null,
        ));
}

typedef $$GroupMembersTableProcessedTableManager = ProcessedTableManager<
    _$AppDatabase,
    $GroupMembersTable,
    DbGroupMember,
    $$GroupMembersTableFilterComposer,
    $$GroupMembersTableOrderingComposer,
    $$GroupMembersTableAnnotationComposer,
    $$GroupMembersTableCreateCompanionBuilder,
    $$GroupMembersTableUpdateCompanionBuilder,
    (
      DbGroupMember,
      BaseReferences<_$AppDatabase, $GroupMembersTable, DbGroupMember>
    ),
    DbGroupMember,
    PrefetchHooks Function()>;
typedef $$ExplorePostsTableCreateCompanionBuilder = ExplorePostsCompanion
    Function({
  required String id,
  required String authorUsername,
  required String content,
  Value<String?> imageUrl,
  Value<String?> gifUrl,
  Value<String?> linkMetaJson,
  required int createdAt,
  Value<int> rowid,
});
typedef $$ExplorePostsTableUpdateCompanionBuilder = ExplorePostsCompanion
    Function({
  Value<String> id,
  Value<String> authorUsername,
  Value<String> content,
  Value<String?> imageUrl,
  Value<String?> gifUrl,
  Value<String?> linkMetaJson,
  Value<int> createdAt,
  Value<int> rowid,
});

class $$ExplorePostsTableFilterComposer
    extends Composer<_$AppDatabase, $ExplorePostsTable> {
  $$ExplorePostsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get authorUsername => $composableBuilder(
      column: $table.authorUsername,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get content => $composableBuilder(
      column: $table.content, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get imageUrl => $composableBuilder(
      column: $table.imageUrl, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get gifUrl => $composableBuilder(
      column: $table.gifUrl, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get linkMetaJson => $composableBuilder(
      column: $table.linkMetaJson, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnFilters(column));
}

class $$ExplorePostsTableOrderingComposer
    extends Composer<_$AppDatabase, $ExplorePostsTable> {
  $$ExplorePostsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get authorUsername => $composableBuilder(
      column: $table.authorUsername,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get content => $composableBuilder(
      column: $table.content, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get imageUrl => $composableBuilder(
      column: $table.imageUrl, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get gifUrl => $composableBuilder(
      column: $table.gifUrl, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get linkMetaJson => $composableBuilder(
      column: $table.linkMetaJson,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnOrderings(column));
}

class $$ExplorePostsTableAnnotationComposer
    extends Composer<_$AppDatabase, $ExplorePostsTable> {
  $$ExplorePostsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get authorUsername => $composableBuilder(
      column: $table.authorUsername, builder: (column) => column);

  GeneratedColumn<String> get content =>
      $composableBuilder(column: $table.content, builder: (column) => column);

  GeneratedColumn<String> get imageUrl =>
      $composableBuilder(column: $table.imageUrl, builder: (column) => column);

  GeneratedColumn<String> get gifUrl =>
      $composableBuilder(column: $table.gifUrl, builder: (column) => column);

  GeneratedColumn<String> get linkMetaJson => $composableBuilder(
      column: $table.linkMetaJson, builder: (column) => column);

  GeneratedColumn<int> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);
}

class $$ExplorePostsTableTableManager extends RootTableManager<
    _$AppDatabase,
    $ExplorePostsTable,
    DbExplorePost,
    $$ExplorePostsTableFilterComposer,
    $$ExplorePostsTableOrderingComposer,
    $$ExplorePostsTableAnnotationComposer,
    $$ExplorePostsTableCreateCompanionBuilder,
    $$ExplorePostsTableUpdateCompanionBuilder,
    (
      DbExplorePost,
      BaseReferences<_$AppDatabase, $ExplorePostsTable, DbExplorePost>
    ),
    DbExplorePost,
    PrefetchHooks Function()> {
  $$ExplorePostsTableTableManager(_$AppDatabase db, $ExplorePostsTable table)
      : super(TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$ExplorePostsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$ExplorePostsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$ExplorePostsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            Value<String> id = const Value.absent(),
            Value<String> authorUsername = const Value.absent(),
            Value<String> content = const Value.absent(),
            Value<String?> imageUrl = const Value.absent(),
            Value<String?> gifUrl = const Value.absent(),
            Value<String?> linkMetaJson = const Value.absent(),
            Value<int> createdAt = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              ExplorePostsCompanion(
            id: id,
            authorUsername: authorUsername,
            content: content,
            imageUrl: imageUrl,
            gifUrl: gifUrl,
            linkMetaJson: linkMetaJson,
            createdAt: createdAt,
            rowid: rowid,
          ),
          createCompanionCallback: ({
            required String id,
            required String authorUsername,
            required String content,
            Value<String?> imageUrl = const Value.absent(),
            Value<String?> gifUrl = const Value.absent(),
            Value<String?> linkMetaJson = const Value.absent(),
            required int createdAt,
            Value<int> rowid = const Value.absent(),
          }) =>
              ExplorePostsCompanion.insert(
            id: id,
            authorUsername: authorUsername,
            content: content,
            imageUrl: imageUrl,
            gifUrl: gifUrl,
            linkMetaJson: linkMetaJson,
            createdAt: createdAt,
            rowid: rowid,
          ),
          withReferenceMapper: (p0) => p0
              .map((e) => (
                    e.readTable<$ExplorePostsTable, DbExplorePost>(table),
                    BaseReferences<_$AppDatabase, $ExplorePostsTable,
                        DbExplorePost>(db, table, e)
                  ))
              .toList(),
          prefetchHooksCallback: null,
        ));
}

typedef $$ExplorePostsTableProcessedTableManager = ProcessedTableManager<
    _$AppDatabase,
    $ExplorePostsTable,
    DbExplorePost,
    $$ExplorePostsTableFilterComposer,
    $$ExplorePostsTableOrderingComposer,
    $$ExplorePostsTableAnnotationComposer,
    $$ExplorePostsTableCreateCompanionBuilder,
    $$ExplorePostsTableUpdateCompanionBuilder,
    (
      DbExplorePost,
      BaseReferences<_$AppDatabase, $ExplorePostsTable, DbExplorePost>
    ),
    DbExplorePost,
    PrefetchHooks Function()>;
typedef $$ExploreCommentsTableCreateCompanionBuilder = ExploreCommentsCompanion
    Function({
  Value<int> id,
  required String postId,
  required String authorUsername,
  required String content,
  required int createdAt,
});
typedef $$ExploreCommentsTableUpdateCompanionBuilder = ExploreCommentsCompanion
    Function({
  Value<int> id,
  Value<String> postId,
  Value<String> authorUsername,
  Value<String> content,
  Value<int> createdAt,
});

class $$ExploreCommentsTableFilterComposer
    extends Composer<_$AppDatabase, $ExploreCommentsTable> {
  $$ExploreCommentsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get postId => $composableBuilder(
      column: $table.postId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get authorUsername => $composableBuilder(
      column: $table.authorUsername,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get content => $composableBuilder(
      column: $table.content, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnFilters(column));
}

class $$ExploreCommentsTableOrderingComposer
    extends Composer<_$AppDatabase, $ExploreCommentsTable> {
  $$ExploreCommentsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get postId => $composableBuilder(
      column: $table.postId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get authorUsername => $composableBuilder(
      column: $table.authorUsername,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get content => $composableBuilder(
      column: $table.content, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnOrderings(column));
}

class $$ExploreCommentsTableAnnotationComposer
    extends Composer<_$AppDatabase, $ExploreCommentsTable> {
  $$ExploreCommentsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get postId =>
      $composableBuilder(column: $table.postId, builder: (column) => column);

  GeneratedColumn<String> get authorUsername => $composableBuilder(
      column: $table.authorUsername, builder: (column) => column);

  GeneratedColumn<String> get content =>
      $composableBuilder(column: $table.content, builder: (column) => column);

  GeneratedColumn<int> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);
}

class $$ExploreCommentsTableTableManager extends RootTableManager<
    _$AppDatabase,
    $ExploreCommentsTable,
    DbExploreComment,
    $$ExploreCommentsTableFilterComposer,
    $$ExploreCommentsTableOrderingComposer,
    $$ExploreCommentsTableAnnotationComposer,
    $$ExploreCommentsTableCreateCompanionBuilder,
    $$ExploreCommentsTableUpdateCompanionBuilder,
    (
      DbExploreComment,
      BaseReferences<_$AppDatabase, $ExploreCommentsTable, DbExploreComment>
    ),
    DbExploreComment,
    PrefetchHooks Function()> {
  $$ExploreCommentsTableTableManager(
      _$AppDatabase db, $ExploreCommentsTable table)
      : super(TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$ExploreCommentsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$ExploreCommentsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$ExploreCommentsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            Value<int> id = const Value.absent(),
            Value<String> postId = const Value.absent(),
            Value<String> authorUsername = const Value.absent(),
            Value<String> content = const Value.absent(),
            Value<int> createdAt = const Value.absent(),
          }) =>
              ExploreCommentsCompanion(
            id: id,
            postId: postId,
            authorUsername: authorUsername,
            content: content,
            createdAt: createdAt,
          ),
          createCompanionCallback: ({
            Value<int> id = const Value.absent(),
            required String postId,
            required String authorUsername,
            required String content,
            required int createdAt,
          }) =>
              ExploreCommentsCompanion.insert(
            id: id,
            postId: postId,
            authorUsername: authorUsername,
            content: content,
            createdAt: createdAt,
          ),
          withReferenceMapper: (p0) => p0
              .map((e) => (
                    e.readTable<$ExploreCommentsTable, DbExploreComment>(table),
                    BaseReferences<_$AppDatabase, $ExploreCommentsTable,
                        DbExploreComment>(db, table, e)
                  ))
              .toList(),
          prefetchHooksCallback: null,
        ));
}

typedef $$ExploreCommentsTableProcessedTableManager = ProcessedTableManager<
    _$AppDatabase,
    $ExploreCommentsTable,
    DbExploreComment,
    $$ExploreCommentsTableFilterComposer,
    $$ExploreCommentsTableOrderingComposer,
    $$ExploreCommentsTableAnnotationComposer,
    $$ExploreCommentsTableCreateCompanionBuilder,
    $$ExploreCommentsTableUpdateCompanionBuilder,
    (
      DbExploreComment,
      BaseReferences<_$AppDatabase, $ExploreCommentsTable, DbExploreComment>
    ),
    DbExploreComment,
    PrefetchHooks Function()>;
typedef $$ExploreLikesTableCreateCompanionBuilder = ExploreLikesCompanion
    Function({
  required String postId,
  required String username,
  Value<int> rowid,
});
typedef $$ExploreLikesTableUpdateCompanionBuilder = ExploreLikesCompanion
    Function({
  Value<String> postId,
  Value<String> username,
  Value<int> rowid,
});

class $$ExploreLikesTableFilterComposer
    extends Composer<_$AppDatabase, $ExploreLikesTable> {
  $$ExploreLikesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get postId => $composableBuilder(
      column: $table.postId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get username => $composableBuilder(
      column: $table.username, builder: (column) => ColumnFilters(column));
}

class $$ExploreLikesTableOrderingComposer
    extends Composer<_$AppDatabase, $ExploreLikesTable> {
  $$ExploreLikesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get postId => $composableBuilder(
      column: $table.postId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get username => $composableBuilder(
      column: $table.username, builder: (column) => ColumnOrderings(column));
}

class $$ExploreLikesTableAnnotationComposer
    extends Composer<_$AppDatabase, $ExploreLikesTable> {
  $$ExploreLikesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get postId =>
      $composableBuilder(column: $table.postId, builder: (column) => column);

  GeneratedColumn<String> get username =>
      $composableBuilder(column: $table.username, builder: (column) => column);
}

class $$ExploreLikesTableTableManager extends RootTableManager<
    _$AppDatabase,
    $ExploreLikesTable,
    DbExploreLike,
    $$ExploreLikesTableFilterComposer,
    $$ExploreLikesTableOrderingComposer,
    $$ExploreLikesTableAnnotationComposer,
    $$ExploreLikesTableCreateCompanionBuilder,
    $$ExploreLikesTableUpdateCompanionBuilder,
    (
      DbExploreLike,
      BaseReferences<_$AppDatabase, $ExploreLikesTable, DbExploreLike>
    ),
    DbExploreLike,
    PrefetchHooks Function()> {
  $$ExploreLikesTableTableManager(_$AppDatabase db, $ExploreLikesTable table)
      : super(TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$ExploreLikesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$ExploreLikesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$ExploreLikesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            Value<String> postId = const Value.absent(),
            Value<String> username = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              ExploreLikesCompanion(
            postId: postId,
            username: username,
            rowid: rowid,
          ),
          createCompanionCallback: ({
            required String postId,
            required String username,
            Value<int> rowid = const Value.absent(),
          }) =>
              ExploreLikesCompanion.insert(
            postId: postId,
            username: username,
            rowid: rowid,
          ),
          withReferenceMapper: (p0) => p0
              .map((e) => (
                    e.readTable<$ExploreLikesTable, DbExploreLike>(table),
                    BaseReferences<_$AppDatabase, $ExploreLikesTable,
                        DbExploreLike>(db, table, e)
                  ))
              .toList(),
          prefetchHooksCallback: null,
        ));
}

typedef $$ExploreLikesTableProcessedTableManager = ProcessedTableManager<
    _$AppDatabase,
    $ExploreLikesTable,
    DbExploreLike,
    $$ExploreLikesTableFilterComposer,
    $$ExploreLikesTableOrderingComposer,
    $$ExploreLikesTableAnnotationComposer,
    $$ExploreLikesTableCreateCompanionBuilder,
    $$ExploreLikesTableUpdateCompanionBuilder,
    (
      DbExploreLike,
      BaseReferences<_$AppDatabase, $ExploreLikesTable, DbExploreLike>
    ),
    DbExploreLike,
    PrefetchHooks Function()>;
typedef $$MentionsTableCreateCompanionBuilder = MentionsCompanion Function({
  Value<int> id,
  required String postId,
  required String mentionedUsername,
  required String authorUsername,
  Value<bool> isRead,
  required int createdAt,
});
typedef $$MentionsTableUpdateCompanionBuilder = MentionsCompanion Function({
  Value<int> id,
  Value<String> postId,
  Value<String> mentionedUsername,
  Value<String> authorUsername,
  Value<bool> isRead,
  Value<int> createdAt,
});

class $$MentionsTableFilterComposer
    extends Composer<_$AppDatabase, $MentionsTable> {
  $$MentionsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get postId => $composableBuilder(
      column: $table.postId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get mentionedUsername => $composableBuilder(
      column: $table.mentionedUsername,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get authorUsername => $composableBuilder(
      column: $table.authorUsername,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<bool> get isRead => $composableBuilder(
      column: $table.isRead, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnFilters(column));
}

class $$MentionsTableOrderingComposer
    extends Composer<_$AppDatabase, $MentionsTable> {
  $$MentionsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get postId => $composableBuilder(
      column: $table.postId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get mentionedUsername => $composableBuilder(
      column: $table.mentionedUsername,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get authorUsername => $composableBuilder(
      column: $table.authorUsername,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<bool> get isRead => $composableBuilder(
      column: $table.isRead, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnOrderings(column));
}

class $$MentionsTableAnnotationComposer
    extends Composer<_$AppDatabase, $MentionsTable> {
  $$MentionsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get postId =>
      $composableBuilder(column: $table.postId, builder: (column) => column);

  GeneratedColumn<String> get mentionedUsername => $composableBuilder(
      column: $table.mentionedUsername, builder: (column) => column);

  GeneratedColumn<String> get authorUsername => $composableBuilder(
      column: $table.authorUsername, builder: (column) => column);

  GeneratedColumn<bool> get isRead =>
      $composableBuilder(column: $table.isRead, builder: (column) => column);

  GeneratedColumn<int> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);
}

class $$MentionsTableTableManager extends RootTableManager<
    _$AppDatabase,
    $MentionsTable,
    DbMention,
    $$MentionsTableFilterComposer,
    $$MentionsTableOrderingComposer,
    $$MentionsTableAnnotationComposer,
    $$MentionsTableCreateCompanionBuilder,
    $$MentionsTableUpdateCompanionBuilder,
    (DbMention, BaseReferences<_$AppDatabase, $MentionsTable, DbMention>),
    DbMention,
    PrefetchHooks Function()> {
  $$MentionsTableTableManager(_$AppDatabase db, $MentionsTable table)
      : super(TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$MentionsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$MentionsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$MentionsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            Value<int> id = const Value.absent(),
            Value<String> postId = const Value.absent(),
            Value<String> mentionedUsername = const Value.absent(),
            Value<String> authorUsername = const Value.absent(),
            Value<bool> isRead = const Value.absent(),
            Value<int> createdAt = const Value.absent(),
          }) =>
              MentionsCompanion(
            id: id,
            postId: postId,
            mentionedUsername: mentionedUsername,
            authorUsername: authorUsername,
            isRead: isRead,
            createdAt: createdAt,
          ),
          createCompanionCallback: ({
            Value<int> id = const Value.absent(),
            required String postId,
            required String mentionedUsername,
            required String authorUsername,
            Value<bool> isRead = const Value.absent(),
            required int createdAt,
          }) =>
              MentionsCompanion.insert(
            id: id,
            postId: postId,
            mentionedUsername: mentionedUsername,
            authorUsername: authorUsername,
            isRead: isRead,
            createdAt: createdAt,
          ),
          withReferenceMapper: (p0) => p0
              .map((e) => (
                    e.readTable<$MentionsTable, DbMention>(table),
                    BaseReferences<_$AppDatabase, $MentionsTable, DbMention>(
                        db, table, e)
                  ))
              .toList(),
          prefetchHooksCallback: null,
        ));
}

typedef $$MentionsTableProcessedTableManager = ProcessedTableManager<
    _$AppDatabase,
    $MentionsTable,
    DbMention,
    $$MentionsTableFilterComposer,
    $$MentionsTableOrderingComposer,
    $$MentionsTableAnnotationComposer,
    $$MentionsTableCreateCompanionBuilder,
    $$MentionsTableUpdateCompanionBuilder,
    (DbMention, BaseReferences<_$AppDatabase, $MentionsTable, DbMention>),
    DbMention,
    PrefetchHooks Function()>;
typedef $$PendingMediaQueueTableCreateCompanionBuilder
    = PendingMediaQueueCompanion Function({
  Value<int> id,
  required String key,
  required String peerId,
  required String localPath,
  required String status,
  required int createdAt,
});
typedef $$PendingMediaQueueTableUpdateCompanionBuilder
    = PendingMediaQueueCompanion Function({
  Value<int> id,
  Value<String> key,
  Value<String> peerId,
  Value<String> localPath,
  Value<String> status,
  Value<int> createdAt,
});

class $$PendingMediaQueueTableFilterComposer
    extends Composer<_$AppDatabase, $PendingMediaQueueTable> {
  $$PendingMediaQueueTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get key => $composableBuilder(
      column: $table.key, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get peerId => $composableBuilder(
      column: $table.peerId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get localPath => $composableBuilder(
      column: $table.localPath, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get status => $composableBuilder(
      column: $table.status, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnFilters(column));
}

class $$PendingMediaQueueTableOrderingComposer
    extends Composer<_$AppDatabase, $PendingMediaQueueTable> {
  $$PendingMediaQueueTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get key => $composableBuilder(
      column: $table.key, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get peerId => $composableBuilder(
      column: $table.peerId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get localPath => $composableBuilder(
      column: $table.localPath, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get status => $composableBuilder(
      column: $table.status, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnOrderings(column));
}

class $$PendingMediaQueueTableAnnotationComposer
    extends Composer<_$AppDatabase, $PendingMediaQueueTable> {
  $$PendingMediaQueueTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get key =>
      $composableBuilder(column: $table.key, builder: (column) => column);

  GeneratedColumn<String> get peerId =>
      $composableBuilder(column: $table.peerId, builder: (column) => column);

  GeneratedColumn<String> get localPath =>
      $composableBuilder(column: $table.localPath, builder: (column) => column);

  GeneratedColumn<String> get status =>
      $composableBuilder(column: $table.status, builder: (column) => column);

  GeneratedColumn<int> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);
}

class $$PendingMediaQueueTableTableManager extends RootTableManager<
    _$AppDatabase,
    $PendingMediaQueueTable,
    DbPendingMedia,
    $$PendingMediaQueueTableFilterComposer,
    $$PendingMediaQueueTableOrderingComposer,
    $$PendingMediaQueueTableAnnotationComposer,
    $$PendingMediaQueueTableCreateCompanionBuilder,
    $$PendingMediaQueueTableUpdateCompanionBuilder,
    (
      DbPendingMedia,
      BaseReferences<_$AppDatabase, $PendingMediaQueueTable, DbPendingMedia>
    ),
    DbPendingMedia,
    PrefetchHooks Function()> {
  $$PendingMediaQueueTableTableManager(
      _$AppDatabase db, $PendingMediaQueueTable table)
      : super(TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$PendingMediaQueueTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$PendingMediaQueueTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$PendingMediaQueueTableAnnotationComposer(
                  $db: db, $table: table),
          updateCompanionCallback: ({
            Value<int> id = const Value.absent(),
            Value<String> key = const Value.absent(),
            Value<String> peerId = const Value.absent(),
            Value<String> localPath = const Value.absent(),
            Value<String> status = const Value.absent(),
            Value<int> createdAt = const Value.absent(),
          }) =>
              PendingMediaQueueCompanion(
            id: id,
            key: key,
            peerId: peerId,
            localPath: localPath,
            status: status,
            createdAt: createdAt,
          ),
          createCompanionCallback: ({
            Value<int> id = const Value.absent(),
            required String key,
            required String peerId,
            required String localPath,
            required String status,
            required int createdAt,
          }) =>
              PendingMediaQueueCompanion.insert(
            id: id,
            key: key,
            peerId: peerId,
            localPath: localPath,
            status: status,
            createdAt: createdAt,
          ),
          withReferenceMapper: (p0) => p0
              .map((e) => (
                    e.readTable<$PendingMediaQueueTable, DbPendingMedia>(table),
                    BaseReferences<_$AppDatabase, $PendingMediaQueueTable,
                        DbPendingMedia>(db, table, e)
                  ))
              .toList(),
          prefetchHooksCallback: null,
        ));
}

typedef $$PendingMediaQueueTableProcessedTableManager = ProcessedTableManager<
    _$AppDatabase,
    $PendingMediaQueueTable,
    DbPendingMedia,
    $$PendingMediaQueueTableFilterComposer,
    $$PendingMediaQueueTableOrderingComposer,
    $$PendingMediaQueueTableAnnotationComposer,
    $$PendingMediaQueueTableCreateCompanionBuilder,
    $$PendingMediaQueueTableUpdateCompanionBuilder,
    (
      DbPendingMedia,
      BaseReferences<_$AppDatabase, $PendingMediaQueueTable, DbPendingMedia>
    ),
    DbPendingMedia,
    PrefetchHooks Function()>;

class $AppDatabaseManager {
  final _$AppDatabase _db;
  $AppDatabaseManager(this._db);
  $$UsersTableTableManager get users =>
      $$UsersTableTableManager(_db, _db.users);
  $$OfflineInboxTableTableManager get offlineInbox =>
      $$OfflineInboxTableTableManager(_db, _db.offlineInbox);
  $$ChatsTableTableManager get chats =>
      $$ChatsTableTableManager(_db, _db.chats);
  $$MessagesTableTableManager get messages =>
      $$MessagesTableTableManager(_db, _db.messages);
  $$GroupsTableTableManager get groups =>
      $$GroupsTableTableManager(_db, _db.groups);
  $$GroupMembersTableTableManager get groupMembers =>
      $$GroupMembersTableTableManager(_db, _db.groupMembers);
  $$ExplorePostsTableTableManager get explorePosts =>
      $$ExplorePostsTableTableManager(_db, _db.explorePosts);
  $$ExploreCommentsTableTableManager get exploreComments =>
      $$ExploreCommentsTableTableManager(_db, _db.exploreComments);
  $$ExploreLikesTableTableManager get exploreLikes =>
      $$ExploreLikesTableTableManager(_db, _db.exploreLikes);
  $$MentionsTableTableManager get mentions =>
      $$MentionsTableTableManager(_db, _db.mentions);
  $$PendingMediaQueueTableTableManager get pendingMediaQueue =>
      $$PendingMediaQueueTableTableManager(_db, _db.pendingMediaQueue);
}
