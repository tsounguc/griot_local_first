import 'package:griot/features/griot/data/datasources/local/griot_database.dart';
import 'package:griot/features/griot/domain/entities/conversation_message.dart';
import 'package:griot/features/griot/domain/entities/conversation_session.dart';
import 'package:griot/features/griot/domain/entities/conversation_session_cursor.dart';
import 'package:griot/features/griot/domain/entities/new_conversation_message.dart';
import 'package:griot/features/griot/domain/repositories/conversation_session_repository.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:uuid/uuid.dart';

class SqliteConversationSessionRepository
    implements ConversationSessionRepository {
  SqliteConversationSessionRepository(this._griotDatabase);

  final GriotDatabase _griotDatabase;

  Database get _database => _griotDatabase.database;

  final Uuid _uuid = const Uuid();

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
  ) async {
    _database.execute('BEGIN IMMEDIATE TRANSACTION;');
    try {
      // 1. Validate the parent conversation.
      final sessions = _database.select(
        '''
        SELECT id
        FROM conversation_sessions
        WHERE id = ?;
        ''',
        [sessionId],
      );

      if (sessions.isEmpty) {
        throw StateError('Session $sessionId does not exist');
      }

      // 2. Allocate the next sequence number.
      final sequenceResult = _database.select(
        '''
        SELECT COALESCE(MAX(sequence_number), 0) + 1
            AS next_sequence_number
        FROM messages
        WHERE session_id = ?;
        ''',
        [sessionId],
      );

      final nextSequenceNumber =
          sequenceResult.first['next_sequence_number'] as int;

      final now = DateTime.now();
      final timestamp = now.microsecondsSinceEpoch;

      // 3. Construct the record message
      final recordedMessage = ConversationMessage(
        id: _uuid.v4(),
        sessionId: sessionId,
        role: message.role,
        content: message.content,
        createdAt: now,
        sequenceNumber: nextSequenceNumber,
      );

      // 4. Persist the message.
      _database.execute(
        '''
        INSERT INTO messages (
          id,
          session_id,
          sequence_number,
          role,
          content,
          created_at
        )
        VALUES (?, ?, ?, ?, ?, ?);
        ''',
        [
          recordedMessage.id,
          recordedMessage.sessionId,
          recordedMessage.sequenceNumber,
          recordedMessage.role,
          recordedMessage.content,
          timestamp,
        ],
      );

      // 5. Update the conversation metadata.
      _database.execute(
        '''
        UPDATE conversation_sessions
        SET updated_at = ?
        WHERE id = ?;
        ''',
        [timestamp, sessionId],
      );

      // 6. Commit both modifications.
      _database.execute('COMMIT;');

      return recordedMessage;
    } catch (_) {
      _database.execute('ROLLBACK;');
      rethrow;
    }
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
