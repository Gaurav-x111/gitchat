// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint, type=warning, deprecated_member_use, deprecated_member_use_from_same_package
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'protocol.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
T _$identity<T>(T value) => value;

/// @nodoc
mixin _$MessagePacket {
  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other.runtimeType == runtimeType && other is MessagePacket);
  }

  @override
  int get hashCode => runtimeType.hashCode;

  @override
  String toString() {
    return 'MessagePacket()';
  }
}

/// @nodoc
class $MessagePacketCopyWith<$Res> {
  $MessagePacketCopyWith(MessagePacket _, $Res Function(MessagePacket) __);
}

/// Adds pattern-matching-related methods to [MessagePacket].
extension MessagePacketPatterns on MessagePacket {
  /// A variant of `map` that fallback to returning `orElse`.
  ///
  /// It is equivalent to doing:
  /// ```dart
  /// switch (sealedClass) {
  ///   case final Subclass value:
  ///     return ...;
  ///   case _:
  ///     return orElse();
  /// }
  /// ```

  @optionalTypeArgs
  TResult maybeMap<TResult extends Object?>({
    TResult Function(MessagePacket_DirectMessage value)? directMessage,
    TResult Function(MessagePacket_GroupMessage value)? groupMessage,
    TResult Function(MessagePacket_BlobOffer value)? blobOffer,
    TResult Function(MessagePacket_DeliveryAck value)? deliveryAck,
    TResult Function(MessagePacket_TypingIndicator value)? typingIndicator,
    required TResult orElse(),
  }) {
    final _that = this;
    switch (_that) {
      case MessagePacket_DirectMessage() when directMessage != null:
        return directMessage(_that);
      case MessagePacket_GroupMessage() when groupMessage != null:
        return groupMessage(_that);
      case MessagePacket_BlobOffer() when blobOffer != null:
        return blobOffer(_that);
      case MessagePacket_DeliveryAck() when deliveryAck != null:
        return deliveryAck(_that);
      case MessagePacket_TypingIndicator() when typingIndicator != null:
        return typingIndicator(_that);
      case _:
        return orElse();
    }
  }

  /// A `switch`-like method, using callbacks.
  ///
  /// Callbacks receives the raw object, upcasted.
  /// It is equivalent to doing:
  /// ```dart
  /// switch (sealedClass) {
  ///   case final Subclass value:
  ///     return ...;
  ///   case final Subclass2 value:
  ///     return ...;
  /// }
  /// ```

  @optionalTypeArgs
  TResult map<TResult extends Object?>({
    required TResult Function(MessagePacket_DirectMessage value) directMessage,
    required TResult Function(MessagePacket_GroupMessage value) groupMessage,
    required TResult Function(MessagePacket_BlobOffer value) blobOffer,
    required TResult Function(MessagePacket_DeliveryAck value) deliveryAck,
    required TResult Function(MessagePacket_TypingIndicator value)
        typingIndicator,
  }) {
    final _that = this;
    switch (_that) {
      case MessagePacket_DirectMessage():
        return directMessage(_that);
      case MessagePacket_GroupMessage():
        return groupMessage(_that);
      case MessagePacket_BlobOffer():
        return blobOffer(_that);
      case MessagePacket_DeliveryAck():
        return deliveryAck(_that);
      case MessagePacket_TypingIndicator():
        return typingIndicator(_that);
    }
  }

  /// A variant of `map` that fallback to returning `null`.
  ///
  /// It is equivalent to doing:
  /// ```dart
  /// switch (sealedClass) {
  ///   case final Subclass value:
  ///     return ...;
  ///   case _:
  ///     return null;
  /// }
  /// ```

  @optionalTypeArgs
  TResult? mapOrNull<TResult extends Object?>({
    TResult? Function(MessagePacket_DirectMessage value)? directMessage,
    TResult? Function(MessagePacket_GroupMessage value)? groupMessage,
    TResult? Function(MessagePacket_BlobOffer value)? blobOffer,
    TResult? Function(MessagePacket_DeliveryAck value)? deliveryAck,
    TResult? Function(MessagePacket_TypingIndicator value)? typingIndicator,
  }) {
    final _that = this;
    switch (_that) {
      case MessagePacket_DirectMessage() when directMessage != null:
        return directMessage(_that);
      case MessagePacket_GroupMessage() when groupMessage != null:
        return groupMessage(_that);
      case MessagePacket_BlobOffer() when blobOffer != null:
        return blobOffer(_that);
      case MessagePacket_DeliveryAck() when deliveryAck != null:
        return deliveryAck(_that);
      case MessagePacket_TypingIndicator() when typingIndicator != null:
        return typingIndicator(_that);
      case _:
        return null;
    }
  }

  /// A variant of `when` that fallback to an `orElse` callback.
  ///
  /// It is equivalent to doing:
  /// ```dart
  /// switch (sealedClass) {
  ///   case Subclass(:final field):
  ///     return ...;
  ///   case _:
  ///     return orElse();
  /// }
  /// ```

  @optionalTypeArgs
  TResult maybeWhen<TResult extends Object?>({
    TResult Function(String id, String senderUsername, String text,
            String? codeLang, PlatformInt64 timestampMs)?
        directMessage,
    TResult Function(String id, String groupId, String senderUsername,
            String text, String? codeLang, PlatformInt64 timestampMs)?
        groupMessage,
    TResult Function(
            String id,
            String senderUsername,
            String? groupId,
            String filename,
            String mimeType,
            BigInt sizeBytes,
            String blobTicket,
            PlatformInt64 timestampMs)?
        blobOffer,
    TResult Function(String messageId)? deliveryAck,
    TResult Function(String senderUsername, bool isTyping)? typingIndicator,
    required TResult orElse(),
  }) {
    final _that = this;
    switch (_that) {
      case MessagePacket_DirectMessage() when directMessage != null:
        return directMessage(_that.id, _that.senderUsername, _that.text,
            _that.codeLang, _that.timestampMs);
      case MessagePacket_GroupMessage() when groupMessage != null:
        return groupMessage(_that.id, _that.groupId, _that.senderUsername,
            _that.text, _that.codeLang, _that.timestampMs);
      case MessagePacket_BlobOffer() when blobOffer != null:
        return blobOffer(
            _that.id,
            _that.senderUsername,
            _that.groupId,
            _that.filename,
            _that.mimeType,
            _that.sizeBytes,
            _that.blobTicket,
            _that.timestampMs);
      case MessagePacket_DeliveryAck() when deliveryAck != null:
        return deliveryAck(_that.messageId);
      case MessagePacket_TypingIndicator() when typingIndicator != null:
        return typingIndicator(_that.senderUsername, _that.isTyping);
      case _:
        return orElse();
    }
  }

  /// A `switch`-like method, using callbacks.
  ///
  /// As opposed to `map`, this offers destructuring.
  /// It is equivalent to doing:
  /// ```dart
  /// switch (sealedClass) {
  ///   case Subclass(:final field):
  ///     return ...;
  ///   case Subclass2(:final field2):
  ///     return ...;
  /// }
  /// ```

  @optionalTypeArgs
  TResult when<TResult extends Object?>({
    required TResult Function(String id, String senderUsername, String text,
            String? codeLang, PlatformInt64 timestampMs)
        directMessage,
    required TResult Function(String id, String groupId, String senderUsername,
            String text, String? codeLang, PlatformInt64 timestampMs)
        groupMessage,
    required TResult Function(
            String id,
            String senderUsername,
            String? groupId,
            String filename,
            String mimeType,
            BigInt sizeBytes,
            String blobTicket,
            PlatformInt64 timestampMs)
        blobOffer,
    required TResult Function(String messageId) deliveryAck,
    required TResult Function(String senderUsername, bool isTyping)
        typingIndicator,
  }) {
    final _that = this;
    switch (_that) {
      case MessagePacket_DirectMessage():
        return directMessage(_that.id, _that.senderUsername, _that.text,
            _that.codeLang, _that.timestampMs);
      case MessagePacket_GroupMessage():
        return groupMessage(_that.id, _that.groupId, _that.senderUsername,
            _that.text, _that.codeLang, _that.timestampMs);
      case MessagePacket_BlobOffer():
        return blobOffer(
            _that.id,
            _that.senderUsername,
            _that.groupId,
            _that.filename,
            _that.mimeType,
            _that.sizeBytes,
            _that.blobTicket,
            _that.timestampMs);
      case MessagePacket_DeliveryAck():
        return deliveryAck(_that.messageId);
      case MessagePacket_TypingIndicator():
        return typingIndicator(_that.senderUsername, _that.isTyping);
    }
  }

  /// A variant of `when` that fallback to returning `null`
  ///
  /// It is equivalent to doing:
  /// ```dart
  /// switch (sealedClass) {
  ///   case Subclass(:final field):
  ///     return ...;
  ///   case _:
  ///     return null;
  /// }
  /// ```

  @optionalTypeArgs
  TResult? whenOrNull<TResult extends Object?>({
    TResult? Function(String id, String senderUsername, String text,
            String? codeLang, PlatformInt64 timestampMs)?
        directMessage,
    TResult? Function(String id, String groupId, String senderUsername,
            String text, String? codeLang, PlatformInt64 timestampMs)?
        groupMessage,
    TResult? Function(
            String id,
            String senderUsername,
            String? groupId,
            String filename,
            String mimeType,
            BigInt sizeBytes,
            String blobTicket,
            PlatformInt64 timestampMs)?
        blobOffer,
    TResult? Function(String messageId)? deliveryAck,
    TResult? Function(String senderUsername, bool isTyping)? typingIndicator,
  }) {
    final _that = this;
    switch (_that) {
      case MessagePacket_DirectMessage() when directMessage != null:
        return directMessage(_that.id, _that.senderUsername, _that.text,
            _that.codeLang, _that.timestampMs);
      case MessagePacket_GroupMessage() when groupMessage != null:
        return groupMessage(_that.id, _that.groupId, _that.senderUsername,
            _that.text, _that.codeLang, _that.timestampMs);
      case MessagePacket_BlobOffer() when blobOffer != null:
        return blobOffer(
            _that.id,
            _that.senderUsername,
            _that.groupId,
            _that.filename,
            _that.mimeType,
            _that.sizeBytes,
            _that.blobTicket,
            _that.timestampMs);
      case MessagePacket_DeliveryAck() when deliveryAck != null:
        return deliveryAck(_that.messageId);
      case MessagePacket_TypingIndicator() when typingIndicator != null:
        return typingIndicator(_that.senderUsername, _that.isTyping);
      case _:
        return null;
    }
  }
}

/// @nodoc

class MessagePacket_DirectMessage extends MessagePacket {
  const MessagePacket_DirectMessage(
      {required this.id,
      required this.senderUsername,
      required this.text,
      this.codeLang,
      required this.timestampMs})
      : super._();

  final String id;
  final String senderUsername;
  final String text;
  final String? codeLang;
  final PlatformInt64 timestampMs;

  /// Create a copy of MessagePacket
  /// with the given fields replaced by the non-null parameter values.
  @JsonKey(includeFromJson: false, includeToJson: false)
  @pragma('vm:prefer-inline')
  $MessagePacket_DirectMessageCopyWith<MessagePacket_DirectMessage>
      get copyWith => _$MessagePacket_DirectMessageCopyWithImpl<
          MessagePacket_DirectMessage>(this, _$identity);

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other.runtimeType == runtimeType &&
            other is MessagePacket_DirectMessage &&
            (identical(other.id, id) || other.id == id) &&
            (identical(other.senderUsername, senderUsername) ||
                other.senderUsername == senderUsername) &&
            (identical(other.text, text) || other.text == text) &&
            (identical(other.codeLang, codeLang) ||
                other.codeLang == codeLang) &&
            (identical(other.timestampMs, timestampMs) ||
                other.timestampMs == timestampMs));
  }

  @override
  int get hashCode {
    return Object.hash(
        runtimeType, id, senderUsername, text, codeLang, timestampMs);
  }

  @override
  String toString() {
    return 'MessagePacket.directMessage(id: $id, senderUsername: $senderUsername, text: $text, codeLang: $codeLang, timestampMs: $timestampMs)';
  }
}

/// @nodoc
abstract mixin class $MessagePacket_DirectMessageCopyWith<$Res>
    implements $MessagePacketCopyWith<$Res> {
  factory $MessagePacket_DirectMessageCopyWith(
          MessagePacket_DirectMessage value,
          $Res Function(MessagePacket_DirectMessage) _then) =
      _$MessagePacket_DirectMessageCopyWithImpl;
  @useResult
  $Res call(
      {String id,
      String senderUsername,
      String text,
      String? codeLang,
      PlatformInt64 timestampMs});
}

/// @nodoc
class _$MessagePacket_DirectMessageCopyWithImpl<$Res>
    implements $MessagePacket_DirectMessageCopyWith<$Res> {
  _$MessagePacket_DirectMessageCopyWithImpl(this._self, this._then);

  final MessagePacket_DirectMessage _self;
  final $Res Function(MessagePacket_DirectMessage) _then;

  /// Create a copy of MessagePacket
  /// with the given fields replaced by the non-null parameter values.
  @pragma('vm:prefer-inline')
  $Res call({
    Object? id = null,
    Object? senderUsername = null,
    Object? text = null,
    Object? codeLang = freezed,
    Object? timestampMs = null,
  }) {
    return _then(MessagePacket_DirectMessage(
      id: null == id
          ? _self.id
          : id // ignore: cast_nullable_to_non_nullable
              as String,
      senderUsername: null == senderUsername
          ? _self.senderUsername
          : senderUsername // ignore: cast_nullable_to_non_nullable
              as String,
      text: null == text
          ? _self.text
          : text // ignore: cast_nullable_to_non_nullable
              as String,
      codeLang: freezed == codeLang
          ? _self.codeLang
          : codeLang // ignore: cast_nullable_to_non_nullable
              as String?,
      timestampMs: null == timestampMs
          ? _self.timestampMs
          : timestampMs // ignore: cast_nullable_to_non_nullable
              as PlatformInt64,
    ));
  }
}

/// @nodoc

class MessagePacket_GroupMessage extends MessagePacket {
  const MessagePacket_GroupMessage(
      {required this.id,
      required this.groupId,
      required this.senderUsername,
      required this.text,
      this.codeLang,
      required this.timestampMs})
      : super._();

  final String id;
  final String groupId;
  final String senderUsername;
  final String text;
  final String? codeLang;
  final PlatformInt64 timestampMs;

  /// Create a copy of MessagePacket
  /// with the given fields replaced by the non-null parameter values.
  @JsonKey(includeFromJson: false, includeToJson: false)
  @pragma('vm:prefer-inline')
  $MessagePacket_GroupMessageCopyWith<MessagePacket_GroupMessage>
      get copyWith =>
          _$MessagePacket_GroupMessageCopyWithImpl<MessagePacket_GroupMessage>(
              this, _$identity);

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other.runtimeType == runtimeType &&
            other is MessagePacket_GroupMessage &&
            (identical(other.id, id) || other.id == id) &&
            (identical(other.groupId, groupId) || other.groupId == groupId) &&
            (identical(other.senderUsername, senderUsername) ||
                other.senderUsername == senderUsername) &&
            (identical(other.text, text) || other.text == text) &&
            (identical(other.codeLang, codeLang) ||
                other.codeLang == codeLang) &&
            (identical(other.timestampMs, timestampMs) ||
                other.timestampMs == timestampMs));
  }

  @override
  int get hashCode {
    return Object.hash(
        runtimeType, id, groupId, senderUsername, text, codeLang, timestampMs);
  }

  @override
  String toString() {
    return 'MessagePacket.groupMessage(id: $id, groupId: $groupId, senderUsername: $senderUsername, text: $text, codeLang: $codeLang, timestampMs: $timestampMs)';
  }
}

/// @nodoc
abstract mixin class $MessagePacket_GroupMessageCopyWith<$Res>
    implements $MessagePacketCopyWith<$Res> {
  factory $MessagePacket_GroupMessageCopyWith(MessagePacket_GroupMessage value,
          $Res Function(MessagePacket_GroupMessage) _then) =
      _$MessagePacket_GroupMessageCopyWithImpl;
  @useResult
  $Res call(
      {String id,
      String groupId,
      String senderUsername,
      String text,
      String? codeLang,
      PlatformInt64 timestampMs});
}

/// @nodoc
class _$MessagePacket_GroupMessageCopyWithImpl<$Res>
    implements $MessagePacket_GroupMessageCopyWith<$Res> {
  _$MessagePacket_GroupMessageCopyWithImpl(this._self, this._then);

  final MessagePacket_GroupMessage _self;
  final $Res Function(MessagePacket_GroupMessage) _then;

  /// Create a copy of MessagePacket
  /// with the given fields replaced by the non-null parameter values.
  @pragma('vm:prefer-inline')
  $Res call({
    Object? id = null,
    Object? groupId = null,
    Object? senderUsername = null,
    Object? text = null,
    Object? codeLang = freezed,
    Object? timestampMs = null,
  }) {
    return _then(MessagePacket_GroupMessage(
      id: null == id
          ? _self.id
          : id // ignore: cast_nullable_to_non_nullable
              as String,
      groupId: null == groupId
          ? _self.groupId
          : groupId // ignore: cast_nullable_to_non_nullable
              as String,
      senderUsername: null == senderUsername
          ? _self.senderUsername
          : senderUsername // ignore: cast_nullable_to_non_nullable
              as String,
      text: null == text
          ? _self.text
          : text // ignore: cast_nullable_to_non_nullable
              as String,
      codeLang: freezed == codeLang
          ? _self.codeLang
          : codeLang // ignore: cast_nullable_to_non_nullable
              as String?,
      timestampMs: null == timestampMs
          ? _self.timestampMs
          : timestampMs // ignore: cast_nullable_to_non_nullable
              as PlatformInt64,
    ));
  }
}

/// @nodoc

class MessagePacket_BlobOffer extends MessagePacket {
  const MessagePacket_BlobOffer(
      {required this.id,
      required this.senderUsername,
      this.groupId,
      required this.filename,
      required this.mimeType,
      required this.sizeBytes,
      required this.blobTicket,
      required this.timestampMs})
      : super._();

  final String id;
  final String senderUsername;
  final String? groupId;
  final String filename;
  final String mimeType;
  final BigInt sizeBytes;
  final String blobTicket;
  final PlatformInt64 timestampMs;

  /// Create a copy of MessagePacket
  /// with the given fields replaced by the non-null parameter values.
  @JsonKey(includeFromJson: false, includeToJson: false)
  @pragma('vm:prefer-inline')
  $MessagePacket_BlobOfferCopyWith<MessagePacket_BlobOffer> get copyWith =>
      _$MessagePacket_BlobOfferCopyWithImpl<MessagePacket_BlobOffer>(
          this, _$identity);

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other.runtimeType == runtimeType &&
            other is MessagePacket_BlobOffer &&
            (identical(other.id, id) || other.id == id) &&
            (identical(other.senderUsername, senderUsername) ||
                other.senderUsername == senderUsername) &&
            (identical(other.groupId, groupId) || other.groupId == groupId) &&
            (identical(other.filename, filename) ||
                other.filename == filename) &&
            (identical(other.mimeType, mimeType) ||
                other.mimeType == mimeType) &&
            (identical(other.sizeBytes, sizeBytes) ||
                other.sizeBytes == sizeBytes) &&
            (identical(other.blobTicket, blobTicket) ||
                other.blobTicket == blobTicket) &&
            (identical(other.timestampMs, timestampMs) ||
                other.timestampMs == timestampMs));
  }

  @override
  int get hashCode {
    return Object.hash(runtimeType, id, senderUsername, groupId, filename,
        mimeType, sizeBytes, blobTicket, timestampMs);
  }

  @override
  String toString() {
    return 'MessagePacket.blobOffer(id: $id, senderUsername: $senderUsername, groupId: $groupId, filename: $filename, mimeType: $mimeType, sizeBytes: $sizeBytes, blobTicket: $blobTicket, timestampMs: $timestampMs)';
  }
}

/// @nodoc
abstract mixin class $MessagePacket_BlobOfferCopyWith<$Res>
    implements $MessagePacketCopyWith<$Res> {
  factory $MessagePacket_BlobOfferCopyWith(MessagePacket_BlobOffer value,
          $Res Function(MessagePacket_BlobOffer) _then) =
      _$MessagePacket_BlobOfferCopyWithImpl;
  @useResult
  $Res call(
      {String id,
      String senderUsername,
      String? groupId,
      String filename,
      String mimeType,
      BigInt sizeBytes,
      String blobTicket,
      PlatformInt64 timestampMs});
}

/// @nodoc
class _$MessagePacket_BlobOfferCopyWithImpl<$Res>
    implements $MessagePacket_BlobOfferCopyWith<$Res> {
  _$MessagePacket_BlobOfferCopyWithImpl(this._self, this._then);

  final MessagePacket_BlobOffer _self;
  final $Res Function(MessagePacket_BlobOffer) _then;

  /// Create a copy of MessagePacket
  /// with the given fields replaced by the non-null parameter values.
  @pragma('vm:prefer-inline')
  $Res call({
    Object? id = null,
    Object? senderUsername = null,
    Object? groupId = freezed,
    Object? filename = null,
    Object? mimeType = null,
    Object? sizeBytes = null,
    Object? blobTicket = null,
    Object? timestampMs = null,
  }) {
    return _then(MessagePacket_BlobOffer(
      id: null == id
          ? _self.id
          : id // ignore: cast_nullable_to_non_nullable
              as String,
      senderUsername: null == senderUsername
          ? _self.senderUsername
          : senderUsername // ignore: cast_nullable_to_non_nullable
              as String,
      groupId: freezed == groupId
          ? _self.groupId
          : groupId // ignore: cast_nullable_to_non_nullable
              as String?,
      filename: null == filename
          ? _self.filename
          : filename // ignore: cast_nullable_to_non_nullable
              as String,
      mimeType: null == mimeType
          ? _self.mimeType
          : mimeType // ignore: cast_nullable_to_non_nullable
              as String,
      sizeBytes: null == sizeBytes
          ? _self.sizeBytes
          : sizeBytes // ignore: cast_nullable_to_non_nullable
              as BigInt,
      blobTicket: null == blobTicket
          ? _self.blobTicket
          : blobTicket // ignore: cast_nullable_to_non_nullable
              as String,
      timestampMs: null == timestampMs
          ? _self.timestampMs
          : timestampMs // ignore: cast_nullable_to_non_nullable
              as PlatformInt64,
    ));
  }
}

/// @nodoc

class MessagePacket_DeliveryAck extends MessagePacket {
  const MessagePacket_DeliveryAck({required this.messageId}) : super._();

  final String messageId;

  /// Create a copy of MessagePacket
  /// with the given fields replaced by the non-null parameter values.
  @JsonKey(includeFromJson: false, includeToJson: false)
  @pragma('vm:prefer-inline')
  $MessagePacket_DeliveryAckCopyWith<MessagePacket_DeliveryAck> get copyWith =>
      _$MessagePacket_DeliveryAckCopyWithImpl<MessagePacket_DeliveryAck>(
          this, _$identity);

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other.runtimeType == runtimeType &&
            other is MessagePacket_DeliveryAck &&
            (identical(other.messageId, messageId) ||
                other.messageId == messageId));
  }

  @override
  int get hashCode {
    return Object.hash(runtimeType, messageId);
  }

  @override
  String toString() {
    return 'MessagePacket.deliveryAck(messageId: $messageId)';
  }
}

/// @nodoc
abstract mixin class $MessagePacket_DeliveryAckCopyWith<$Res>
    implements $MessagePacketCopyWith<$Res> {
  factory $MessagePacket_DeliveryAckCopyWith(MessagePacket_DeliveryAck value,
          $Res Function(MessagePacket_DeliveryAck) _then) =
      _$MessagePacket_DeliveryAckCopyWithImpl;
  @useResult
  $Res call({String messageId});
}

/// @nodoc
class _$MessagePacket_DeliveryAckCopyWithImpl<$Res>
    implements $MessagePacket_DeliveryAckCopyWith<$Res> {
  _$MessagePacket_DeliveryAckCopyWithImpl(this._self, this._then);

  final MessagePacket_DeliveryAck _self;
  final $Res Function(MessagePacket_DeliveryAck) _then;

  /// Create a copy of MessagePacket
  /// with the given fields replaced by the non-null parameter values.
  @pragma('vm:prefer-inline')
  $Res call({
    Object? messageId = null,
  }) {
    return _then(MessagePacket_DeliveryAck(
      messageId: null == messageId
          ? _self.messageId
          : messageId // ignore: cast_nullable_to_non_nullable
              as String,
    ));
  }
}

/// @nodoc

class MessagePacket_TypingIndicator extends MessagePacket {
  const MessagePacket_TypingIndicator(
      {required this.senderUsername, required this.isTyping})
      : super._();

  final String senderUsername;
  final bool isTyping;

  /// Create a copy of MessagePacket
  /// with the given fields replaced by the non-null parameter values.
  @JsonKey(includeFromJson: false, includeToJson: false)
  @pragma('vm:prefer-inline')
  $MessagePacket_TypingIndicatorCopyWith<MessagePacket_TypingIndicator>
      get copyWith => _$MessagePacket_TypingIndicatorCopyWithImpl<
          MessagePacket_TypingIndicator>(this, _$identity);

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other.runtimeType == runtimeType &&
            other is MessagePacket_TypingIndicator &&
            (identical(other.senderUsername, senderUsername) ||
                other.senderUsername == senderUsername) &&
            (identical(other.isTyping, isTyping) ||
                other.isTyping == isTyping));
  }

  @override
  int get hashCode {
    return Object.hash(runtimeType, senderUsername, isTyping);
  }

  @override
  String toString() {
    return 'MessagePacket.typingIndicator(senderUsername: $senderUsername, isTyping: $isTyping)';
  }
}

/// @nodoc
abstract mixin class $MessagePacket_TypingIndicatorCopyWith<$Res>
    implements $MessagePacketCopyWith<$Res> {
  factory $MessagePacket_TypingIndicatorCopyWith(
          MessagePacket_TypingIndicator value,
          $Res Function(MessagePacket_TypingIndicator) _then) =
      _$MessagePacket_TypingIndicatorCopyWithImpl;
  @useResult
  $Res call({String senderUsername, bool isTyping});
}

/// @nodoc
class _$MessagePacket_TypingIndicatorCopyWithImpl<$Res>
    implements $MessagePacket_TypingIndicatorCopyWith<$Res> {
  _$MessagePacket_TypingIndicatorCopyWithImpl(this._self, this._then);

  final MessagePacket_TypingIndicator _self;
  final $Res Function(MessagePacket_TypingIndicator) _then;

  /// Create a copy of MessagePacket
  /// with the given fields replaced by the non-null parameter values.
  @pragma('vm:prefer-inline')
  $Res call({
    Object? senderUsername = null,
    Object? isTyping = null,
  }) {
    return _then(MessagePacket_TypingIndicator(
      senderUsername: null == senderUsername
          ? _self.senderUsername
          : senderUsername // ignore: cast_nullable_to_non_nullable
              as String,
      isTyping: null == isTyping
          ? _self.isTyping
          : isTyping // ignore: cast_nullable_to_non_nullable
              as bool,
    ));
  }
}

// dart format on
