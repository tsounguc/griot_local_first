import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:griot/features/griot/data/datasources/local/griot_database.dart';

void main() {
  group('GriotDatabase', () {
    late GriotDatabase griotDatabase;
    late Database database;

    setUp(() {
      griotDatabase = GriotDatabase.inMemory();
      database = griotDatabase.database;
    });

    tearDown(() {
      griotDatabase.close();
    });

    void insertSession(String id) {
      database.execute(
        '''
        INSERT INTO conversation_sessions (
          id, title, created_at, updated_at
        ) VALUES (?, ?, ?, ?);
        ''',
        [id, 'Test conversation', 1000, 1000],
      );
    }

    void insertMessage({
      required String id,
      required String sessionId,
      required int sequenceNumber,
    }) {
      database.execute(
        '''
        INSERT INTO messages (
          id,
          session_id,
          sequence_number,
          role,
          content,
          created_at
        ) VALUES (?, ?, ?, ?, ?, ?);
        ''',
        [id, sessionId, sequenceNumber, 'user', 'Test message', 1000],
      );
    }

    // TEST 1
    test('creates required database tables', () {
      final tables = database.select('''
        SELECT name
        FROM sqlite_master
        WHERE type = 'table';
      ''');

      final names = tables.map((row) => row['name']);

      expect(names, containsAll(['conversation_sessions', 'messages']));
    });

    // TEST 2
    test('initializes the correct schema version', () {
      final result = database.select('PRAGMA user_version;');

      expect(result.first['user_version'], GriotDatabase.schemaVersion);
    });

    // TEST 3
    test('enables foreign key enforcement', () {
      final result = database.select('PRAGMA foreign_keys;');

      expect(result.first['foreign_keys'], 1);
    });

    // TEST 4
    test('rejects messages without an existing session', () {
      expect(
        () => insertMessage(
          id: 'message-1',
          sessionId: 'nonexistent-session',
          sequenceNumber: 1,
        ),
        throwsA(isA<SqliteException>()),
      );

      expect(database.select('SELECT * FROM messages;'), isEmpty);
    });

    // TEST 5
    test('deleting a session cascades to its messages', () {
      insertSession('session-A');
      insertSession('session-B');

      insertMessage(id: 'message-1', sessionId: 'session-A', sequenceNumber: 1);

      insertMessage(id: 'message-2', sessionId: 'session-A', sequenceNumber: 2);

      insertMessage(id: 'message-3', sessionId: 'session-B', sequenceNumber: 1);

      database.execute('DELETE FROM conversation_sessions WHERE id = ?;', [
        'session-A',
      ]);

      final messages = database.select('SELECT * FROM messages;');

      expect(messages.length, 1);
      expect(messages.first['id'], 'message-3');
      expect(messages.first['session_id'], 'session-B');
    });

    // TEST 6
    test('rejects duplicate sequences within a session', () {
      insertSession('session-A');

      insertMessage(id: 'message-1', sessionId: 'session-A', sequenceNumber: 1);

      expect(
        () => insertMessage(
          id: 'message-2',
          sessionId: 'session-A',
          sequenceNumber: 1,
        ),
        throwsA(isA<SqliteException>()),
      );

      expect(database.select('SELECT * FROM messages;').length, 1);
    });

    // TEST 7
    test('allows identical sequences in different sessions', () {
      insertSession('session-A');
      insertSession('session-B');

      insertMessage(id: 'message-1', sessionId: 'session-A', sequenceNumber: 1);

      insertMessage(id: 'message-2', sessionId: 'session-B', sequenceNumber: 1);

      expect(database.select('SELECT * FROM messages;').length, 2);
    });

    // TEST 8
    test('rejects non-positive sequence numbers', () {
      insertSession('session-A');

      for (final sequence in [0, -1]) {
        expect(
          () => insertMessage(
            id: 'message-$sequence',
            sessionId: 'session-A',
            sequenceNumber: sequence,
          ),
          throwsA(isA<SqliteException>()),
        );
      }

      expect(database.select('SELECT * FROM messages;'), isEmpty);
    });

    // TEST 9
    test('creates the session ordering index', () {
      final indexes = database.select(
        "PRAGMA index_list('conversation_sessions');",
      );

      expect(
        indexes.map((row) => row['name']),
        contains('idx_sessions_updated_at_id'),
      );

      final columns = database.select(
        "PRAGMA index_info('idx_sessions_updated_at_id');",
      );

      expect(
        columns.map((row) => row['name']),
        orderedEquals(['updated_at', 'id']),
      );
    });
  });

  group('GriotDatabase file persistence', () {
    late Directory tempDirectory;
    late String databasePath;

    setUp(() {
      tempDirectory = Directory.systemTemp.createTempSync(
        'griot_database_test_',
      );

      databasePath = '${tempDirectory.path}/griot.db';
    });

    tearDown(() {
      tempDirectory.deleteSync(recursive: true);
    });

    // TEST 10
    test('preserves data after closing and reopening', () {
      final first = GriotDatabase.open(databasePath);

      try {
        first.database.execute(
          '''
          INSERT INTO conversation_sessions (
            id, title, created_at, updated_at
          ) VALUES (?, ?, ?, ?);
          ''',
          ['session-A', 'Persistent conversation', 1000, 1000],
        );

        first.database.execute(
          '''
          INSERT INTO messages (
            id,
            session_id,
            sequence_number,
            role,
            content,
            created_at
          ) VALUES (?, ?, ?, ?, ?, ?);
          ''',
          ['message-1', 'session-A', 1, 'user', 'Persistent message', 1000],
        );
      } finally {
        first.close();
      }

      final reopened = GriotDatabase.open(databasePath);

      try {
        final sessions = reopened.database.select(
          'SELECT * FROM conversation_sessions;',
        );

        final messages = reopened.database.select('SELECT * FROM messages;');

        expect(sessions.length, 1);
        expect(sessions.first['id'], 'session-A');
        expect(sessions.first['title'], 'Persistent conversation');

        expect(messages.length, 1);
        expect(messages.first['id'], 'message-1');
        expect(messages.first['session_id'], 'session-A');
        expect(messages.first['content'], 'Persistent message');

        expect(
          reopened.database
              .select('PRAGMA user_version;')
              .first['user_version'],
          GriotDatabase.schemaVersion,
        );

        expect(
          reopened.database
              .select('PRAGMA foreign_keys;')
              .first['foreign_keys'],
          1,
        );
      } finally {
        reopened.close();
      }
    });

    // TEST 11
    test('rejects unsupported schema versions', () {
      final rawDatabase = sqlite3.open(databasePath);

      try {
        rawDatabase.execute('PRAGMA user_version = 999;');
      } finally {
        rawDatabase.close();
      }

      expect(
        () => GriotDatabase.open(databasePath),
        throwsA(isA<StateError>()),
      );
    });
  });
}
