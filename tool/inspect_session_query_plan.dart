// ignore_for_file: avoid_print
import 'package:griot/features/griot/data/datasources/local/griot_database.dart';

void main() {
  final griotDatabase = GriotDatabase.inMemory();
  final database = griotDatabase.database;

  try {
    final version = database
        .select('SELECT sqlite_version() AS version;')
        .first['version'];

    print('SQLite version: $version');

    // Populate the database with sample sessions.
    final baseTimestamp = DateTime(2026, 12, 1).microsecondsSinceEpoch;

    database.execute('BEGIN TRANSACTION;');

    final statement = database.prepare('''
      INSERT INTO conversation_sessions (
        id,
        title,
        created_at,
        updated_at
      )
      VALUES (?, ?, ?, ?);
    ''');

    try {
      for (var i = 0; i < 10000; i++) {
        final timestamp = baseTimestamp + (i ~/ 5) * 1000000;

        statement.execute([
          'session-${i.toString().padLeft(6, '0')}',
          'Conversation $i',
          timestamp,
          timestamp,
        ]);
      }
    } finally {
      statement.close();
    }

    database.execute('COMMIT;');

    database.execute('ANALYZE;');

    final cursorTimestamp = baseTimestamp + 200 * 1000000;

    const cursorId = 'session-001002';
    const limit = 20;

    // Experiment 1: First page.
    final firstPagePlan = database.select(
      '''
      EXPLAIN QUERY PLAN
      SELECT id, title, created_at, updated_at
      FROM conversation_sessions
      ORDER BY updated_at DESC, id ASC
      LIMIT ?;
      ''',
      [limit],
    );

    print('\n--- FIRST PAGE ---');

    for (final row in firstPagePlan) {
      print(row['detail']);
    }

    // Experiment 2: Subsequent page.
    final nextPagePlan = database.select(
      '''
      EXPLAIN QUERY PLAN
      SELECT id, title, created_at, updated_at
      FROM conversation_sessions
      WHERE updated_at < ?
         OR (updated_at = ? AND id > ?)
      ORDER BY updated_at DESC, id ASC
      LIMIT ?;
      ''',
      [cursorTimestamp, cursorTimestamp, cursorId, limit],
    );

    print('\n--- SUBSEQUENT PAGE ---');

    for (final row in nextPagePlan) {
      print(row['detail']);
    }

    // Experiment 3: Subsequent page with an explicit
    // timestamp range constraint.
    final optimizedPagePlan = database.select(
      '''
      EXPLAIN QUERY PLAN
      SELECT id, title, created_at, updated_at
      FROM conversation_sessions
      WHERE updated_at <= ?
        AND (
          updated_at < ?
          OR (updated_at = ? AND id > ?)
        )
      ORDER BY updated_at DESC, id ASC
      LIMIT ?;
      ''',
      [cursorTimestamp, cursorTimestamp, cursorTimestamp, cursorId, limit],
    );

    print('\n--- OPTIMIZED SUBSEQUENT PAGE ---');

    for (final row in optimizedPagePlan) {
      print(row['detail']);
    }
  } finally {
    griotDatabase.close();
  }
}
