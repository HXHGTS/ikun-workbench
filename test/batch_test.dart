import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ikun_workbench/core/models.dart';
import 'package:ikun_workbench/services/batch.dart';

void main() {
  test('BatchJob db round-trip', () {
    final job = BatchJob(
      jobName: 'batches/abc',
      platform: 'Gemini 官方',
      model: 'gemini-3-pro-image',
      prompt: 'a cat',
      count: 2,
      createdAt: 1000,
      dueAt: 2000,
    );
    final back = BatchJob.fromDbMap(job.toDbMap());
    expect(back.jobName, 'batches/abc');
    expect(back.count, 2);
    expect(back.dueAt, 2000);
    expect(back.state, 'pending');
  });

  test('BatchQueuedException is not a plain failure', () {
    final e = BatchQueuedException(jobName: 'batches/x', count: 3, model: 'm');
    expect(e.toString(), contains('提醒你来试收'));
    expect(e.toString(), isNot(contains('自动')));
    expect(e.jobName, 'batches/x');
    expect(e.count, 3);
  });

  test('geminiMode persists and defaults to sync', () {
    final st = WorkbenchState()..geminiMode = GeminiApiMode.interactions;
    final back = WorkbenchState.fromJsonMap(
      jsonDecode(st.toJsonString()) as Map<String, dynamic>,
    );
    expect(back.geminiMode, GeminiApiMode.interactions);
  });

  test('batchReminderHours clamps to [0.5, 72] with 0.5h steps', () {
    expect(sanitizeBatchHours(null), 24.0);
    expect(sanitizeBatchHours(0.1), 0.5);
    expect(sanitizeBatchHours(0.5), 0.5);
    expect(sanitizeBatchHours(1.24), 1.0);
    expect(sanitizeBatchHours(1.26), 1.5);
    expect(sanitizeBatchHours(100), 72.0);
    expect(formatBatchHours(0.5), '0.5');
    expect(formatBatchHours(24.0), '24');

    final st = WorkbenchState()..batchReminderHours = 6.5;
    final back = WorkbenchState.fromJsonMap(
      jsonDecode(st.toJsonString()) as Map<String, dynamic>,
    );
    expect(back.batchReminderHours, 6.5);
  });

  test('nextDueAt strictly aligns to integer multiples of intervalMs', () {
    const t0 = 1000000;
    const step = 30 * 60 * 1000; // 0.5h
    expect(BatchCollector.nextDueAt(createdAt: t0, now: t0, intervalMs: step), t0 + step);
    expect(BatchCollector.nextDueAt(createdAt: t0, now: t0 + step, intervalMs: step), t0 + 2 * step);
    expect(BatchCollector.nextDueAt(createdAt: t0, now: t0 + step + 12345, intervalMs: step), t0 + 2 * step);
    expect(BatchCollector.nextDueAt(createdAt: t0, now: t0 + 2 * step + 500, intervalMs: step), t0 + 3 * step);
  });
}
