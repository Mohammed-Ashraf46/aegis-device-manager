/// Drift database for local metadata: vault index, outbox and audit cache.
library;

import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

part 'local_db.g.dart';

class VaultFiles extends Table {
  TextColumn get id => text()();
  TextColumn get displayName => text()();
  IntColumn get sizeBytes => integer()();
  TextColumn get checksum => text()();
  DateTimeColumn get importedAt => dateTime()();
  TextColumn get relativePath => text()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Permitted requests/actions queued while offline. Each entry carries an
/// idempotency key so a retry after reconnect can never double-apply.
class OutboxEntries extends Table {
  TextColumn get id => text()();
  TextColumn get kind => text()();
  TextColumn get payload => text()();
  TextColumn get idempotencyKey => text().unique()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get expiresAt => dateTime()();
  IntColumn get attempts => integer().withDefault(const Constant(0))();
  TextColumn get lastError => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class AuditCache extends Table {
  TextColumn get id => text()();
  TextColumn get deviceId => text().nullable()();
  TextColumn get action => text()();
  TextColumn get outcome => text()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

@DriftDatabase(tables: [VaultFiles, OutboxEntries, AuditCache])
class LocalDatabase extends _$LocalDatabase {
  LocalDatabase(super.executor);

  LocalDatabase.memory() : super(NativeDatabase.memory());

  @override
  int get schemaVersion => 1;

  static LocalDatabase open() {
    return LocalDatabase(LazyDatabase(() async {
      final dir = await getApplicationSupportDirectory();
      final file = File(p.join(dir.path, 'aegis_local.sqlite'));
      return NativeDatabase.createInBackground(file);
    }));
  }
}
