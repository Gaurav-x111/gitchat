import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3_flutter_libs/sqlite3_flutter_libs.dart';

import 'app_database.dart';

AppDatabase openAppDatabase() {
  final executor = LazyDatabase(() async {
    await applyWorkaroundToOpenSqlite3OnOldAndroidVersions();
    final dir = await getApplicationSupportDirectory();
    final file = File(p.join(dir.path, 'gitchat_messages.sqlite'));
    return NativeDatabase.createInBackground(file);
  });
  return AppDatabase(executor);
}
