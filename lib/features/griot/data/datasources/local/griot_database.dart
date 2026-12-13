import 'package:sqlite3/sqlite3.dart';

class GriotDatabase {
  GriotDatabase._(this.database);

  final Database database;

  static const int schemaVersion = 1;

  factory GriotDatabase.open(String path) {
    final database = sqlite3.open(path);

    try {
      _initialize(database);
      return GriotDatabase._(database);
    } catch (_) {
      database.close();
      rethrow;
    }
  }

  factory GriotDatabase.inMemory() {
    return GriotDatabase.open(':memory:');
  }

  static void _initialize(Database database) {
    database.execute('PRAGMA foreign_keys = ON;');

    database.execute("BEGIN IMMEDIATE TRANSACTION;");

    try {
      final currentVersion =
          database.select('PRAGMA user_version;').first['user_version'] as int;

      if (currentVersion == 0) {
        _createSchema(database);

        database.execute('PRAGMA user_version = $schemaVersion');
      } else if (currentVersion != schemaVersion) {
        throw StateError(
          'Unsupported database schema version: '
          '$currentVersion',
        );
      }
      database.execute('COMMIT;');
    } catch (_) {
      database.execute('ROLLBACK;');
      rethrow;
    }
  }

  static void _createSchema(Database database) {
    database.execute('''
      CREATE TABLE conversation_sessions (
        id TEXT NOT NULL PRIMARY KEY,
        title TEXT NOT NULL,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL
      );
    ''');

    database.execute('''
      CREATE TABLE messages (
        id TEXT NOT NULL PRIMARY KEY,
        session_id TEXT NOT NULL,
        sequence_number INTEGER NOT NULL
          CHECK (sequence_number > 0),
        role TEXT NOT NULL,
        content TEXT NOT NULL,
        created_at INTEGER NOT NULL,
        
        UNIQUE (session_id, sequence_number),
        
        FOREIGN KEY (session_id)
          REFERENCES conversation_sessions(id)
          ON DELETE CASCADE
      );
    ''');

    database.execute('''
      CREATE INDEX idx_sessions_updated_at_id
      ON conversation_sessions(updated_at DESC, id ASC);
    ''');
  }

  void close() {
    database.close();
  }
}
