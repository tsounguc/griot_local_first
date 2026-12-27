import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:griot/features/griot/data/datasources/local/griot_database.dart';
import 'package:griot/features/griot/data/repositories/sqlite_conversation_session_repository.dart';
import 'package:griot/features/griot/domain/entities/conversation_session.dart';
import 'package:griot/features/griot/domain/entities/conversation_session_cursor.dart';
import 'package:griot/features/griot/domain/entities/new_conversation_message.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  group('SqliteConversationSessionRepository', () {
    late GriotDatabase griotDatabase;
    late SqliteConversationSessionRepository repository;

    setUp(() {
      griotDatabase = GriotDatabase.inMemory();
      repository = SqliteConversationSessionRepository(griotDatabase);
    });

    tearDown(() {
      griotDatabase.close();
    });

    ConversationSession createTestSession({
      String id = 'session-A',
      String title = 'Test conversation',
      DateTime? updatedAt,
    }) {
      final now = DateTime(2026, 12, 2, 12, 0, 0, 123, 456);

      return ConversationSession(
        id: id,
        title: title,
        createdAt: now,
        updatedAt: updatedAt ?? now,
      );
    }

    // TEST 1
    test('creates and retrieves a conversation session', () async {
      final session = createTestSession();

      await repository.createSession(session);

      final retrieved = await repository.getSession(session.id);

      expect(retrieved, isNotNull);
      expect(retrieved!.id, session.id);
      expect(retrieved.title, session.title);
      expect(retrieved.createdAt, session.createdAt);
      expect(retrieved.updatedAt, session.updatedAt);
    });

    // TEST 2
    test('returns null for a nonexistent session', () async {
      final session = await repository.getSession('nonexistent');

      expect(session, isNull);
    });

    // TEST 3
    test('rejects duplicate session IDs', () async {
      final session = createTestSession();

      await repository.createSession(session);

      await expectLater(
        repository.createSession(session),
        throwsA(isA<StateError>()),
      );

      final rows = griotDatabase.database.select(
        'SELECT * FROM conversation_sessions;',
      );

      expect(rows.length, 1);
    });

    // TEST 4
    test('duplicate insertion preserves the original session', () async {
      final original = createTestSession(title: 'Original title');

      final duplicate = createTestSession(title: 'Replacement title');

      await repository.createSession(original);

      await expectLater(
        repository.createSession(duplicate),
        throwsA(isA<StateError>()),
      );

      final retrieved = await repository.getSession(original.id);

      expect(retrieved!.title, 'Original title');
    });

    // TEST 5
    test('deletes an existing conversation session', () async {
      final session = createTestSession();

      await repository.createSession(session);
      await repository.deleteSession(session.id);

      expect(await repository.getSession(session.id), isNull);
    });

    // TEST 6
    test('deleting a nonexistent session is harmless', () async {
      await expectLater(repository.deleteSession('nonexistent'), completes);
    });

    // TEST 7
    test('deleting one session preserves other sessions', () async {
      final sessionA = createTestSession(id: 'session-A');
      final sessionB = createTestSession(id: 'session-B');

      await repository.createSession(sessionA);
      await repository.createSession(sessionB);

      await repository.deleteSession(sessionA.id);

      expect(await repository.getSession(sessionA.id), isNull);

      expect(await repository.getSession(sessionB.id), isNotNull);
    });

    // TEST 8
    test('preserves titles containing special characters', () async {
      final session = createTestSession(
        title: "GRIOT's conversation: \"AI & Systems\" — café",
      );

      await repository.createSession(session);

      final retrieved = await repository.getSession(session.id);

      expect(retrieved!.title, session.title);
    });

    // TEST 9
    test('returns an empty list when no sessions exist', () async {
      final sessions = await repository.getSessions();

      expect(sessions, isEmpty);
    });

    // TEST 10
    test('returns sessions ordered by most recently updated', () async {
      final now = DateTime(2026, 12, 2, 12);

      await repository.createSession(
        createTestSession(
          id: 'session-A',
          updatedAt: now.add(const Duration(hours: 1)),
        ),
      );

      await repository.createSession(
        createTestSession(
          id: 'session-B',
          updatedAt: now.add(const Duration(hours: 3)),
        ),
      );

      await repository.createSession(
        createTestSession(
          id: 'session-C',
          updatedAt: now.add(const Duration(hours: 2)),
        ),
      );

      final sessions = await repository.getSessions();

      expect(
        sessions.map((session) => session.id),
        orderedEquals(['session-B', 'session-C', 'session-A']),
      );
    });

    // TEST 11
    test('orders identical timestamps by ascending session ID', () async {
      await repository.createSession(createTestSession(id: 'session-C'));

      await repository.createSession(createTestSession(id: 'session-A'));

      await repository.createSession(createTestSession(id: 'session-B'));

      final sessions = await repository.getSessions();

      expect(
        sessions.map((session) => session.id),
        orderedEquals(['session-A', 'session-B', 'session-C']),
      );
    });

    // TEST 12
    test('respects the requested page size', () async {
      for (final id in ['A', 'B', 'C', 'D', 'E']) {
        await repository.createSession(createTestSession(id: id));
      }

      final sessions = await repository.getSessions(limit: 2);

      expect(sessions.length, 2);

      expect(sessions.map((session) => session.id), orderedEquals(['A', 'B']));
    });

    // TEST 13
    test('retrieves the next page using a composite cursor', () async {
      final now = DateTime(2026, 12, 2, 12);

      await repository.createSession(
        createTestSession(
          id: 'A',
          updatedAt: now.add(const Duration(hours: 2)),
        ),
      );

      await repository.createSession(
        createTestSession(
          id: 'B',
          updatedAt: now.add(const Duration(hours: 1)),
        ),
      );

      await repository.createSession(
        createTestSession(
          id: 'C',
          updatedAt: now.add(const Duration(hours: 1)),
        ),
      );

      await repository.createSession(
        createTestSession(id: 'D', updatedAt: now),
      );

      final firstPage = await repository.getSessions(limit: 2);

      expect(firstPage.map((session) => session.id), orderedEquals(['A', 'B']));

      final cursor = ConversationSessionCursor(
        updatedAt: firstPage.last.updatedAt,
        id: firstPage.last.id,
      );

      final secondPage = await repository.getSessions(limit: 2, cursor: cursor);

      expect(
        secondPage.map((session) => session.id),
        orderedEquals(['C', 'D']),
      );
    });

    // TEST 14
    test('pagination does not skip or duplicate sessions', () async {
      for (final id in ['E', 'C', 'A', 'D', 'B']) {
        await repository.createSession(createTestSession(id: id));
      }

      final retrievedIds = <String>[];
      ConversationSessionCursor? cursor;

      for (var i = 0; i < 3; i++) {
        final page = await repository.getSessions(limit: 2, cursor: cursor);

        expect(page, isNotEmpty);

        retrievedIds.addAll(page.map((session) => session.id));

        cursor = ConversationSessionCursor(
          updatedAt: page.last.updatedAt,
          id: page.last.id,
        );
      }

      expect(retrievedIds, orderedEquals(['A', 'B', 'C', 'D', 'E']));

      final finalPage = await repository.getSessions(limit: 2, cursor: cursor);

      expect(finalPage, isEmpty);
    });

    // TEST 15
    test('rejects non-positive page sizes', () async {
      for (final limit in [0, -1]) {
        await expectLater(
          repository.getSessions(limit: limit),
          throwsA(isA<ArgumentError>()),
        );
      }
    });

    // TEST 16
    test('returns an unmodifiable session list', () async {
      final session = createTestSession();

      await repository.createSession(session);

      final sessions = await repository.getSessions();

      expect(() => sessions.add(session), throwsA(isA<UnsupportedError>()));
    });

    // TEST 17
    test('appends and persists the first message', () async {
      final session = createTestSession();

      await repository.createSession(session);

      final message = await repository.appendMessage(
        session.id,
        NewConversationMessage(role: 'user', content: 'Hello GRIOT'),
      );

      expect(message.id, isNotEmpty);
      expect(message.sessionId, session.id);
      expect(message.sequenceNumber, 1);
      expect(message.role, 'user');
      expect(message.content, 'Hello GRIOT');

      final rows = griotDatabase.database.select(
        'SELECT * FROM messages WHERE session_id = ?;',
        [session.id],
      );

      expect(rows.length, 1);

      final row = rows.first;

      expect(row['id'], message.id);
      expect(row['session_id'], message.sessionId);
      expect(row['sequence_number'], 1);
      expect(row['role'], message.role);
      expect(row['content'], message.content);
      expect(row['created_at'], message.createdAt.microsecondsSinceEpoch);
    });

    // TEST 18
    test('allocates increasing message sequence numbers', () async {
      final session = createTestSession();

      await repository.createSession(session);

      final first = await repository.appendMessage(
        session.id,
        NewConversationMessage(role: 'user', content: 'First message'),
      );

      final second = await repository.appendMessage(
        session.id,
        NewConversationMessage(role: 'assistant', content: 'Second message'),
      );

      final third = await repository.appendMessage(
        session.id,
        NewConversationMessage(role: 'user', content: 'Third message'),
      );

      expect(first.sequenceNumber, 1);
      expect(second.sequenceNumber, 2);
      expect(third.sequenceNumber, 3);

      expect({first.id, second.id, third.id}.length, 3);

      final rows = griotDatabase.database.select(
        '''
    SELECT sequence_number
    FROM messages
    WHERE session_id = ?
    ORDER BY sequence_number ASC;
    ''',
        [session.id],
      );

      expect(
        rows.map((row) => row['sequence_number']),
        orderedEquals([1, 2, 3]),
      );
    });

    // TEST 19
    test('maintains independent sequence numbers across sessions', () async {
      final sessionA = createTestSession(id: 'session-A');
      final sessionB = createTestSession(id: 'session-B');

      await repository.createSession(sessionA);
      await repository.createSession(sessionB);

      final messageA1 = await repository.appendMessage(
        sessionA.id,
        NewConversationMessage(role: 'user', content: 'Message A1'),
      );

      final messageB1 = await repository.appendMessage(
        sessionB.id,
        NewConversationMessage(role: 'user', content: 'Message B1'),
      );

      final messageA2 = await repository.appendMessage(
        sessionA.id,
        NewConversationMessage(role: 'assistant', content: 'Message A2'),
      );

      expect(messageA1.sequenceNumber, 1);
      expect(messageB1.sequenceNumber, 1);
      expect(messageA2.sequenceNumber, 2);

      final rowsA = griotDatabase.database.select(
        'SELECT * FROM messages WHERE session_id = ?;',
        [sessionA.id],
      );

      final rowsB = griotDatabase.database.select(
        'SELECT * FROM messages WHERE session_id = ?;',
        [sessionB.id],
      );

      expect(rowsA.length, 2);
      expect(rowsB.length, 1);
    });

    // TEST 20
    test('updates session metadata when appending a message', () async {
      final session = createTestSession(updatedAt: DateTime(2020, 1, 1));

      await repository.createSession(session);

      final message = await repository.appendMessage(
        session.id,
        NewConversationMessage(role: 'user', content: 'New message'),
      );

      final updatedSession = await repository.getSession(session.id);

      expect(updatedSession, isNotNull);

      expect(updatedSession!.updatedAt, message.createdAt);

      expect(updatedSession.updatedAt.isAfter(session.updatedAt), isTrue);

      expect(updatedSession.createdAt, session.createdAt);
      expect(updatedSession.title, session.title);
      expect(updatedSession.id, session.id);
    });

    // TEST 21
    test('rejects messages for nonexistent sessions', () async {
      await expectLater(
        repository.appendMessage(
          'nonexistent',
          NewConversationMessage(role: 'user', content: 'Orphan message'),
        ),
        throwsA(isA<StateError>()),
      );

      final rows = griotDatabase.database.select('SELECT * FROM messages;');

      expect(rows, isEmpty);

      // Verify that the failed transaction did not
      // leave the database in an unusable state.
      final session = createTestSession();

      await repository.createSession(session);

      final message = await repository.appendMessage(
        session.id,
        NewConversationMessage(role: 'user', content: 'Valid message'),
      );

      expect(message.sequenceNumber, 1);
    });

    // TEST 22
    test('rolls back message insertion when metadata update fails', () async {
      final session = createTestSession();

      await repository.createSession(session);

      griotDatabase.database.execute('''
    CREATE TRIGGER fail_session_update
    BEFORE UPDATE ON conversation_sessions
    BEGIN
      SELECT RAISE(ABORT, 'Simulated update failure');
    END;
    ''');

      await expectLater(
        repository.appendMessage(
          session.id,
          NewConversationMessage(
            role: 'user',
            content: 'This message must be rolled back',
          ),
        ),
        throwsA(isA<SqliteException>()),
      );

      final rows = griotDatabase.database.select(
        'SELECT * FROM messages WHERE session_id = ?;',
        [session.id],
      );

      expect(rows, isEmpty);

      final retrieved = await repository.getSession(session.id);

      expect(retrieved!.updatedAt, session.updatedAt);

      // Remove the simulated failure.
      griotDatabase.database.execute('DROP TRIGGER fail_session_update;');

      // Verify that subsequent writes still work.
      final message = await repository.appendMessage(
        session.id,
        NewConversationMessage(role: 'user', content: 'Successful message'),
      );

      expect(message.sequenceNumber, 1);
    });

    // TEST 23
    test('preserves all messages across multiple append requests', () async {
      final session = createTestSession();

      await repository.createSession(session);

      final messages = await Future.wait(
        List.generate(
          100,
          (index) => repository.appendMessage(
            session.id,
            NewConversationMessage(role: 'user', content: 'Message $index'),
          ),
        ),
      );

      expect(messages.length, 100);

      expect(messages.map((message) => message.id).toSet().length, 100);

      final rows = griotDatabase.database.select(
        '''
    SELECT sequence_number, content
    FROM messages
    WHERE session_id = ?
    ORDER BY sequence_number ASC;
    ''',
        [session.id],
      );

      expect(rows.length, 100);

      expect(
        rows.map((row) => row['sequence_number']),
        orderedEquals(List.generate(100, (index) => index + 1)),
      );

      expect(
        rows.map((row) => row['content']),
        unorderedEquals(List.generate(100, (index) => 'Message $index')),
      );
    });

    // TEST 24
    test(
      'preserves messages after closing and reopening the database',
      () async {
        final directory = Directory.systemTemp.createTempSync(
          'griot_persistence_test_',
        );

        final path = '${directory.path}${Platform.pathSeparator}griot.db';

        try {
          final firstDatabase = GriotDatabase.open(path);

          final session = createTestSession();

          late String messageId;

          try {
            final firstRepository = SqliteConversationSessionRepository(
              firstDatabase,
            );

            await firstRepository.createSession(session);

            final message = await firstRepository.appendMessage(
              session.id,
              NewConversationMessage(
                role: 'user',
                content: 'Persistent message',
              ),
            );

            messageId = message.id;
          } finally {
            firstDatabase.close();
          }

          final reopenedDatabase = GriotDatabase.open(path);

          try {
            final reopenedRepository = SqliteConversationSessionRepository(
              reopenedDatabase,
            );

            final retrieved = await reopenedRepository.getSession(session.id);

            expect(retrieved, isNotNull);

            final rows = reopenedDatabase.database.select(
              'SELECT * FROM messages WHERE session_id = ?;',
              [session.id],
            );

            expect(rows.length, 1);
            expect(rows.first['id'], messageId);
            expect(rows.first['content'], 'Persistent message');
            expect(rows.first['sequence_number'], 1);

            final secondMessage = await reopenedRepository.appendMessage(
              session.id,
              NewConversationMessage(
                role: 'assistant',
                content: 'I remember our conversation',
              ),
            );

            expect(secondMessage.sequenceNumber, 2);
          } finally {
            reopenedDatabase.close();
          }
        } finally {
          directory.deleteSync(recursive: true);
        }
      },
    );
  });
}
