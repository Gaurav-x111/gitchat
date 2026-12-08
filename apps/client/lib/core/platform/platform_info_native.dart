import 'dart:io';

bool detectLinuxDesktop() => !Platform.isAndroid &&
    !Platform.isIOS &&
    Platform.isLinux;

Future<int> reserveLoopbackPort() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final port = server.port;
  await server.close();
  return port;
}
