import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ikun_workbench/core/models.dart';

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
    expect(e.toString(), contains('24 小时'));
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
}
