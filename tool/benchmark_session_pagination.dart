// ignore_for_file: avoid_print

import 'package:griot/features/griot/data/datasources/local/griot_database.dart';

const pageSize = 20;
const warmupIterations = 10;
const measuredIterations = 100;

const originalQuery = '''
  SELECT id, title, created_at, updated_at
  FROM conversation_sessions
  WHERE updated_at < ?
    OR (updated_at = ? AND id > ?)
  ORDER BY updated_at DESC, id ASC
  LIMIT ?;
''';

const optimizedQuery = '''
  SELECT id, title, created_at, updated_at
  FROM conversation_sessions
  WHERE updated_at <= ?
    AND (
      updated_at < ?
      OR (updated_at = ? AND id > ?)
    )
  ORDER BY updated_at DESC, id ASC
  LIMIT ?;
''';

void main() {
  const databaseSizes = [10000, 100000, 1000000];
  const cursorDepths = [0.10, 0.50, 0.90, 0.99];

  for (final size in databaseSizes) {
    final griotDatabase = GriotDatabase.inMemory();
    final database = griotDatabase.database;

    try {
      print('\n====================================');
      print('DATABASE SIZE: $size sessions');
      print('====================================');

      populateDatabase(griotDatabase, size);

      final originalStatement = database.prepare(originalQuery);
      final optimizedStatement = database.prepare(optimizedQuery);

      try {
        for (final depth in cursorDepths) {
          final offset = (size * depth).floor();

          // Locate the experimental cursor outside
          // the measured execution.
          final cursor = database
              .select(
                '''
                SELECT id, updated_at
                FROM conversation_sessions
                ORDER BY updated_at DESC, id ASC
                LIMIT 1 OFFSET ?;
                ''',
                [offset],
              )
              .first;

          final cursorTimestamp = cursor['updated_at'] as int;
          final cursorId = cursor['id'] as String;

          final originalArguments = [
            cursorTimestamp,
            cursorTimestamp,
            cursorId,
            pageSize,
          ];

          final optimizedArguments = [
            cursorTimestamp,
            cursorTimestamp,
            cursorTimestamp,
            cursorId,
            pageSize,
          ];

          final originalResults = originalStatement.select(originalArguments);

          final optimizedResults = optimizedStatement.select(
            optimizedArguments,
          );

          // Verify equivalent results.
          if (originalResults.length != optimizedResults.length) {
            throw StateError('Different result counts');
          }

          for (var i = 0; i < originalResults.length; i++) {
            for (final column in ['id', 'title', 'created_at', 'updated_at']) {
              if (originalResults[i][column] != optimizedResults[i][column]) {
                throw StateError('Query results differ');
              }
            }
          }

          // Warm up both queries.
          for (var i = 0; i < warmupIterations; i++) {
            originalStatement.select(originalArguments);
            optimizedStatement.select(optimizedArguments);
          }

          final originalTimes = <int>[];
          final optimizedTimes = <int>[];

          void measureOriginal() {
            final stopwatch = Stopwatch()..start();
            originalStatement.select(originalArguments);
            stopwatch.stop();
            originalTimes.add(stopwatch.elapsedTicks);
          }

          void measureOptimized() {
            final stopwatch = Stopwatch()..start();
            optimizedStatement.select(optimizedArguments);
            stopwatch.stop();
            optimizedTimes.add(stopwatch.elapsedTicks);
          }

          // Alternate execution order to reduce bias.
          for (var i = 0; i < measuredIterations; i++) {
            if (i.isEven) {
              measureOriginal();
              measureOptimized();
            } else {
              measureOptimized();
              measureOriginal();
            }
          }

          final originalMedian = medianMicroseconds(originalTimes);
          final optimizedMedian = medianMicroseconds(optimizedTimes);

          print('\nCursor depth: ${(depth * 100).toInt()}%');
          print('Results identical: YES');
          print('Original: ${originalMedian.toStringAsFixed(2)} us');
          print('Optimized: ${optimizedMedian.toStringAsFixed(2)} us');

          if (optimizedMedian > 0) {
            print(
              'Speedup: '
              '${(originalMedian / optimizedMedian).toStringAsFixed(2)}x',
            );
          }
        }
      } finally {
        originalStatement.close();
        optimizedStatement.close();
      }
    } finally {
      database.close();
    }
  }
}

void populateDatabase(GriotDatabase griotDatabase, int count) {
  final database = griotDatabase.database;

  final baseTimestamp = DateTime.utc(2026, 12, 1).microsecondsSinceEpoch;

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
    database.execute('BEGIN TRANSACTION;');

    try {
      for (var i = 0; i < count; i++) {
        final timestamp = baseTimestamp + (i ~/ 5) * 1000000;

        statement.execute([
          'session-${i.toString().padLeft(8, '0')}',
          'Conversation $i',
          timestamp,
          timestamp,
        ]);
      }

      database.execute('COMMIT;');
    } catch (_) {
      database.execute('ROLLBACK;');
      rethrow;
    }
  } finally {
    statement.close();
  }
}

double medianMicroseconds(List<int> ticks) {
  final sorted = [...ticks]..sort();
  final middle = sorted.length ~/ 2;

  final medianTicks = sorted.length.isOdd
      ? sorted[middle].toDouble()
      : (sorted[middle - 1] + sorted[middle]) / 2;

  return medianTicks * 1000000 / Stopwatch().frequency;
}
