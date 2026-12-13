import 'package:flutter_test/flutter_test.dart';
import 'package:griot/features/griot/data/datasources/local/griot_database.dart';
import 'package:griot/features/griot/data/repositories/sqlite_conversation_session_repository.dart';
import 'package:griot/features/griot/domain/entities/conversation_session.dart';
import 'package:griot/features/griot/domain/entities/conversation_session_cursor.dart';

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
  });
}
