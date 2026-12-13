import 'package:griot/features/griot/data/datasources/local/griot_database.dart';
import 'package:griot/features/griot/domain/entities/conversation_message.dart';
import 'package:griot/features/griot/domain/entities/conversation_session.dart';
import 'package:griot/features/griot/domain/entities/conversation_session_cursor.dart';
import 'package:griot/features/griot/domain/entities/new_conversation_message.dart';
import 'package:griot/features/griot/domain/repositories/conversation_session_repository.dart';
import 'package:sqlite3/sqlite3.dart';

class SqliteConversationSessionRepository
    implements ConversationSessionRepository {
  SqliteConversationSessionRepository(this._griotDatabase);

  final GriotDatabase _griotDatabase;

  Database get _database => _griotDatabase.database;

  @override
  Future<void> createSession(ConversationSession session) async {
    try {
      _database.execute(
        '''
          INSERT INTO conversation_sessions (
            id,
            title,
            created_at,
            updated_at
          )
          VALUES (?, ?, ?, ?);
          ''',
        [
          session.id,
          session.title,
          session.createdAt.microsecondsSinceEpoch,
          session.updatedAt.microsecondsSinceEpoch,
        ],
      );
    } on SqliteException catch (error) {
      // SQLITE_CONSTRAINT_PRIMARYKEY = 1555
      if (error.extendedResultCode == 1555) {
        throw StateError('Session ${session.id} already exists');
      }

      rethrow;
    }
  }

  @override
  Future<ConversationSession?> getSession(String id) async {
    final rows = _database.select(
      '''
      SELECT id, title, created_at, updated_at
      FROM conversation_sessions
      WHERE id = ?
      ''',
      [id],
    );

    if (rows.isEmpty) {
      return null;
    }
    return _mapSession(rows.first);
  }

  @override
  Future<void> deleteSession(String id) async {
    _database.execute(
      '''
      DELETE FROM conversation_sessions
      WHERE id = ?
      ''',
      [id],
    );
  }

  @override
  Future<List<ConversationSession>> getSessions({
    int limit = 20,
    ConversationSessionCursor? cursor,
  }) async {
    // 1. Validate the requested page size.
    if (limit <= 0) {
      throw ArgumentError.value(
        limit,
        'limit',
        'Limit must be greater than zero',
      );
    }

    // 2. Retrieve the requested page.
    final ResultSet rows;

    if (cursor == null) {
      rows = _database.select(
        '''
        SELECT id, title, created_at, updated_at
        FROM conversation_sessions
        ORDER BY updated_at DESC, id ASC
        LIMIT ?;
        ''',
        [limit],
      );
    } else {
      final cursorTimestamp = cursor.updatedAt.microsecondsSinceEpoch;

      rows = _database.select(
        '''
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
        [cursorTimestamp, cursorTimestamp, cursorTimestamp, cursor.id, limit],
      );
    }

    // 3. Map database rows to domain entities.
    return List<ConversationSession>.unmodifiable(rows.map(_mapSession));
  }

  @override
  Future<ConversationMessage> appendMessage(
    String sessionId,
    NewConversationMessage message,
  ) {
    // TODO: implement appendMessage
    throw UnimplementedError();
  }

  @override
  Future<List<ConversationMessage>> getMessages(
    String sessionId, {
    int limit = 20,
    int? beforeSequenceNumber,
  }) {
    // TODO: implement getMessages
    throw UnimplementedError();
  }

  ConversationSession _mapSession(Row row) {
    return ConversationSession(
      id: row['id'] as String,
      title: row['title'] as String,
      createdAt: DateTime.fromMicrosecondsSinceEpoch(row['created_at'] as int),
      updatedAt: DateTime.fromMicrosecondsSinceEpoch(row['updated_at'] as int),
    );
  }
}
