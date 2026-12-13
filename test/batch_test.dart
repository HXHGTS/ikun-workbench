import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ikun_workbench/core/batch_policy.dart';
import 'package:ikun_workbench/core/batch_response.dart';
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

  test('geminiMode persists and defaults to interactions', () {
    expect(WorkbenchState().geminiMode, GeminiApiMode.interactions);
    final st = WorkbenchState()..geminiMode = GeminiApiMode.batch;
    final back = WorkbenchState.fromJsonMap(
      jsonDecode(st.toJsonString()) as Map<String, dynamic>,
    );
    expect(back.geminiMode, GeminiApiMode.batch);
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

  test('Batch 只认 Gemini 官方端点（不跟随本地 baseUrl）', () {
    expect(BatchPolicy.geminiBase, 'https://generativelanguage.googleapis.com/v1beta');
    expect(kGeminiOfficialBase, BatchPolicy.geminiBase);
    // 默认配置里的 Gemini baseUrl 也必须是官方地址
    final defs = WorkbenchState.defaultProviders();
    expect(defs[ProviderId.gemini]!.baseUrl, kGeminiOfficialBase);
  });

  test('geminiKeyOf 只取 Gemini 平台 Key，与当前选中平台无关', () {
    final st = WorkbenchState()..platform = ProviderId.openrouter;
    st.platforms[ProviderId.gemini]!.key = '  AIza-gemini  ';
    st.platforms[ProviderId.openrouter]!.key = 'sk-openrouter';
    // 切到别家平台后，收图仍然拿到 Gemini 的 Key
    expect(BatchPolicy.geminiKeyOf(st.platforms), 'AIza-gemini');
    expect(BatchPolicy.geminiKeyOf(st.platforms), isNot('sk-openrouter'));

    // Gemini Key 为空时返回空串（调用方应据此不发请求）
    st.platforms[ProviderId.gemini]!.key = '   ';
    expect(BatchPolicy.geminiKeyOf(st.platforms), isEmpty);
  });

  test('凭据类错误与网络错误分档', () {
    expect(BatchPolicy.isCredentialError('HTTP 400: API key not valid. Please pass a valid API key.'), isTrue);
    expect(BatchPolicy.isCredentialError('HTTP 403: PERMISSION_DENIED'), isTrue);
    expect(BatchPolicy.isCredentialError('HTTP 400: API_KEY_INVALID'), isTrue);
    expect(BatchPolicy.isCredentialError('SocketException: Failed host lookup'), isFalse);
    expect(BatchPolicy.isCredentialError('proxy connect timeout'), isFalse);
    expect(
      BatchPolicy.isCredentialError(
        'Exception: Batch 任务结束于 JOB_STATE_FAILED：internal error',
      ),
      isFalse,
    );
  });

  test('Batch 解析：BATCH_STATE 前缀 + 双嵌套 inlinedResponses', () {
    // 官方 v1beta REST 实测形状：state 在 metadata，且是 BATCH_STATE_* 前缀
    final body = jsonDecode('''
    {"name":"batches/abc","done":true,
     "metadata":{"state":"BATCH_STATE_SUCCEEDED","output":{"inlinedResponses":{
       "inlinedResponses":[{"response":{"candidates":[{"content":{"parts":[
         {"inlineData":{"mimeType":"image/png","data":"QUJD"}}]}}]}}]}}},
     "response":{"inlinedResponses":{"inlinedResponses":[
       {"response":{"candidates":[{"content":{"parts":[
         {"inlineData":{"mimeType":"image/png","data":"QUJD"}}]}}]}}]}}}
    ''');
    final r = BatchResponseParser.parse(body);
    expect(r.state, 'JOB_STATE_SUCCEEDED');
    expect(r.isSucceeded, isTrue);
    expect(r.isTerminal, isTrue);
    // response 与 metadata.output 是同一份数据，不能重复计数
    expect(r.images.length, 1);
    expect(r.images.first.b64, 'QUJD');
  });

  test('Batch 解析：BATCH_STATE_FAILED 不再被当成“还在跑”', () {
    final r = BatchResponseParser.parse(jsonDecode(
        '{"metadata":{"state":"BATCH_STATE_FAILED"}}'));
    expect(r.isFailed, isTrue);
    expect(r.isTerminal, isTrue);
    expect(r.isSucceeded, isFalse);
  });

  test('Batch 解析：思图与非图片 part 必须排除', () {
    final r = BatchResponseParser.parse(jsonDecode('''
    {"metadata":{"state":"BATCH_STATE_SUCCEEDED"},"response":{"inlinedResponses":{
      "inlinedResponses":[{"response":{"candidates":[{"content":{"parts":[
        {"thought":true,"inlineData":{"mimeType":"image/png","data":"VEhPVUdIVF9GQUtF"}},
        {"inlineData":{"mimeType":"audio/wav","data":"AAAA"}},
        {"inlineData":{"mimeType":"image/png","data":"UkVBTA=="}}
      ]}}]}}]}}}
    '''));
    expect(r.images.length, 1);
    expect(r.images.first.b64, 'UkVBTA==');
  });

  test('Batch 解析：条目级错误被收集而不是静默丢弃', () {
    final r = BatchResponseParser.parse(jsonDecode('''
    {"metadata":{"state":"BATCH_STATE_SUCCEEDED"},"response":{"inlinedResponses":{
      "inlinedResponses":[{"error":{"code":3,"message":"safety blocked"}}]}}}
    '''));
    expect(r.images, isEmpty);
    expect(r.itemErrors.length, 1);
    expect(r.itemErrors.first, contains('safety blocked'));
  });

  test('Batch 解析：done=true 但 state 缺失时不得空手顺延', () {
    final r = BatchResponseParser.parse(jsonDecode('''
    {"name":"batches/x","done":true,"response":{"inlinedResponses":{
      "inlinedResponses":[{"response":{"candidates":[{"content":{"parts":[
        {"inlineData":{"mimeType":"image/png","data":"QUJD"}}]}}]}}]}}}
    '''));
    expect(r.isSucceeded, isTrue);
    expect(r.images.length, 1);

    // 仍在跑的任务不能被这条保险误判为成功
    final running = BatchResponseParser.parse(jsonDecode(
        '{"name":"batches/y","done":false,"metadata":{"state":"BATCH_STATE_RUNNING"}}'));
    expect(running.isSucceeded, isFalse);
  });
}
