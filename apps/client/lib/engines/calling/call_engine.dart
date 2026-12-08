/// Abstract interface for the calling engine.
/// Phase 3: P2P Durable Object implementation with WebRTC mesh.
/// Future phases may swap to Cloudflare Realtime SFU.
library;

abstract class CallEngine {
  /// Join a call room.
  /// [roomId] - unique identifier for the call room
  /// [video] - whether to enable video
  /// [jwtToken] - signed JWT for server-side auth on /ws/call/:roomId
  Future<void> joinRoom(String roomId, {bool video = true, String? jwtToken});

  /// Leave the current call room.
  Future<void> leaveRoom();

  /// Add a participant to the call by GitHub username.
  Future<void> addParticipant(String githubUsername);

  /// Toggle microphone mute state.
  Future<void> toggleMic();

  /// Toggle camera on/off.
  Future<void> toggleCamera();

  /// Stream of remote participants in the call.
  Stream<List<RemoteParticipant>> get participantsStream;
  
  /// Local stream for preview
  Stream<LocalStreamState> get localStreamStream;
  
  /// Call state changes (connecting, connected, disconnected, error)
  Stream<CallState> get callStateStream;
}

class RemoteParticipant {
  final String id;
  final String username;
  final String? avatarUrl;
  final bool hasVideo;
  final bool hasAudio;
  final bool isMuted;
  final bool isVideoEnabled;
  
  RemoteParticipant({
    required this.id,
    required this.username,
    this.avatarUrl,
    this.hasVideo = false,
    this.hasAudio = false,
    this.isMuted = false,
    this.isVideoEnabled = false,
  });
}

class LocalStreamState {
  final bool hasVideo;
  final bool hasAudio;
  final bool isMuted;
  final bool isVideoEnabled;
  final dynamic mediaStream; // flutter_webrtc MediaStream
  
  LocalStreamState({
    required this.hasVideo,
    required this.hasAudio,
    required this.isMuted,
    required this.isVideoEnabled,
    required this.mediaStream,
  });
}

enum CallState {
  idle,
  connecting,
  connected,
  disconnected,
  error,
}