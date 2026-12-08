// Platform detection with a web-safe fallback.
import 'platform_info_stub.dart' if (dart.library.io) 'platform_info_native.dart';

bool get isLinuxDesktop => detectLinuxDesktop();

Future<int> findFreeLoopbackPort() => reserveLoopbackPort();
