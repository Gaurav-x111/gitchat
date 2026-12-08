// ignore: deprecated_member_use
import 'package:drift/web.dart';

import 'app_database.dart';

AppDatabase openAppDatabase() =>
    AppDatabase(WebDatabase('gitchat_messages', logStatements: false));
