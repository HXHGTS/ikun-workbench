// 纯 Dart 校验：Batch Operation 响应解析（不依赖 Flutter）。
// 用法：dart run tool/verify_batch_response.dart
import 'dart:convert';
import 'dart:io';

import '../lib/core/batch_response.dart';

int _fail = 0;

void check(String name, bool ok, [String? detail]) {
  if (ok) {
    stdout.writeln('  ✅ $name${detail == null ? '' : ' → $detail'}');
  } else {
    _fail++;
    stdout.writeln('  ❌ $name${detail == null ? '' : ' → $detail'}');
  }
}

/// 官方 v1beta REST 实测形状（inline 结果，双嵌套，BATCH_STATE 前缀）
const String kRealRestShape = '''
{
  "name": "batches/abc123",
  "metadata": {
    "@type": "type.googleapis.com/google.ai.generativelanguage.v1main.GenerateContentBatch",
    "state": "BATCH_STATE_SUCCEEDED",
    "batchStats": {"requestCount": "2", "pendingRequestCount": "2"},
    "output": {
      "inlinedResponses": {
        "inlinedResponses": [
          {"response": {"candidates": [{"content": {"parts": [
            {"inlineData": {"mimeType": "image/png", "data": "QUJD"}}
          ]}}]}, "metadata": {"key": "k1"}},
          {"response": {"candidates": [{"content": {"parts": [
            {"text": "thinking..."},
            {"inlineData": {"mimeType": "image/webp", "data": "REVG"}}
          ]}}]}, "metadata": {"key": "k2"}}
        ]
      }
    }
  },
  "done": true,
  "response": {
    "@type": "type.googleapis.com/google.ai.generativelanguage.v1main.GenerateContentBatchOutput",
    "inlinedResponses": {
      "inlinedResponses": [
        {"response": {"candidates": [{"content": {"parts": [
          {"inlineData": {"mimeType": "image/png", "data": "QUJD"}}
        ]}}]}, "metadata": {"key": "k1"}},
        {"response": {"candidates": [{"content": {"parts": [
          {"text": "thinking..."},
          {"inlineData": {"mimeType": "image/webp", "data": "REVG"}}
        ]}}]}, "metadata": {"key": "k2"}}
      ]
    }
  }
}
''';

void main() {
  stdout.writeln('[1] state 归一化');
  check('BATCH_STATE_SUCCEEDED → JOB_STATE_SUCCEEDED',
      BatchResponseParser.normalizeState('BATCH_STATE_SUCCEEDED') ==
          'JOB_STATE_SUCCEEDED');
  check('JOB_STATE_FAILED 保持不变',
      BatchResponseParser.normalizeState('JOB_STATE_FAILED') ==
          'JOB_STATE_FAILED');
  check('空串保持空', BatchResponseParser.normalizeState('  ').isEmpty);

  stdout.writeln('[2] 真实 REST 形状（BATCH_STATE + 双嵌套 inlinedResponses）');
  final r = BatchResponseParser.parse(jsonDecode(kRealRestShape));
  check('state 被正确识别为成功', r.isSucceeded, r.state);
  check('判定为终态', r.isTerminal);
  check('抽到 2 张图（未因 response/metadata 重复计 4 张）', r.images.length == 2,
      '${r.images.length}');
  check('第 1 张 mime=image/png', r.images[0].mime == 'image/png');
  check('第 1 张 base64 正确', r.images[0].b64 == 'QUJD');
  check('第 2 张 mime=image/webp', r.images[1].mime == 'image/webp');
  check('第 2 张 base64 正确', r.images[1].b64 == 'REVG');
  check('无条目级错误', r.itemErrors.isEmpty);
  check('无文件输出', r.responsesFile == null);

  stdout.writeln('[3] 只有 metadata.output（response 缺失）时也能取到');
  final onlyMeta = jsonDecode(kRealRestShape) as Map;
  onlyMeta.remove('response');
  final r2 = BatchResponseParser.parse(onlyMeta);
  check('仍抽到 2 张图', r2.images.length == 2, '${r2.images.length}');
  check('状态仍为成功', r2.isSucceeded);

  stdout.writeln('[4] 运行中 / 失败 状态');
  final running = BatchResponseParser.parse(jsonDecode(
      '{"name":"batches/x","metadata":{"state":"BATCH_STATE_RUNNING"}}'));
  check('RUNNING 不是终态', !running.isTerminal, running.state);
  check('RUNNING 不算成功', !running.isSucceeded);
  final failed = BatchResponseParser.parse(jsonDecode(
      '{"name":"batches/x","metadata":{"state":"BATCH_STATE_FAILED"}}'));
  check('FAILED 是终态', failed.isTerminal);
  check('FAILED 被判为失败', failed.isFailed, failed.state);

  stdout.writeln('[5] 单条请求失败（item.error）不炸整体');
  final partial = BatchResponseParser.parse(jsonDecode('''
  {"metadata":{"state":"BATCH_STATE_SUCCEEDED"},
   "response":{"inlinedResponses":{"inlinedResponses":[
     {"error":{"code":3,"message":"safety blocked"},"metadata":{"key":"a"}},
     {"response":{"candidates":[{"content":{"parts":[
       {"inlineData":{"mimeType":"image/png","data":"QUJD"}}]}}]}}
   ]}}}
  '''));
  check('成功抽到 1 张', partial.images.length == 1);
  check('收集到 1 条条目错误', partial.itemErrors.length == 1,
      partial.itemErrors.join(' | '));
  check('错误信息可读', partial.itemErrors.first.contains('safety blocked'));

  stdout.writeln('[6] 文件输出形态（非 inline）');
  final fileOut = BatchResponseParser.parse(jsonDecode(
      '{"metadata":{"state":"BATCH_STATE_SUCCEEDED",'
      '"output":{"responsesFile":"files/out-1"}}}'));
  check('识别 responsesFile', fileOut.responsesFile == 'files/out-1',
      fileOut.responsesFile);
  check('无 inline 图片', fileOut.images.isEmpty);

  stdout.writeln('[7] 思图（thought=true）必须跳过');
  final thought = BatchResponseParser.parse(jsonDecode('''
  {"metadata":{"state":"BATCH_STATE_SUCCEEDED"},
   "response":{"inlinedResponses":{"inlinedResponses":[
     {"response":{"candidates":[{"content":{"parts":[
       {"thought":true,"inlineData":{"mimeType":"image/png","data":"VEhPVUdIVF9GQUtF"}},
       {"inlineData":{"mimeType":"image/png","data":"UkVBTA=="}}
     ]}}]}}
   ]}}}
  '''));
  check('只收成品图', thought.images.length == 1, '${thought.images.length}');
  check('成品图 base64 正确', thought.images.first.b64 == 'UkVBTA==');

  stdout.writeln('[8] 非图片 part 不误收');
  final notImage = BatchResponseParser.parse(jsonDecode('''
  {"metadata":{"state":"BATCH_STATE_SUCCEEDED"},
   "response":{"inlinedResponses":{"inlinedResponses":[
     {"response":{"candidates":[{"content":{"parts":[
       {"inlineData":{"mimeType":"audio/wav","data":"AAAA"}}
     ]}}]}}
   ]}}}
  '''));
  check('音频不当作图片', notImage.images.isEmpty, '${notImage.images.length}');

  stdout.writeln('[9] 空/畸形响应不崩');
  check('null 安全', BatchResponseParser.parse(null).images.isEmpty);
  check('字符串安全', BatchResponseParser.parse('oops').state.isEmpty);
  check('空 Map 安全', BatchResponseParser.parse({}).isTerminal == false);


  stdout.writeln('[10] 保险：done=true 但 state 缺失时不能空手顺延');
  final noState = BatchResponseParser.parse(jsonDecode('''
  {"name":"batches/x","done":true,
   "response":{"inlinedResponses":{"inlinedResponses":[
     {"response":{"candidates":[{"content":{"parts":[
       {"inlineData":{"mimeType":"image/png","data":"QUJD"}}]}}]}}
   ]}}}
  '''));
  check('仍判为成功（不再当成还在跑）', noState.isSucceeded, noState.state);
  check('确认识别到 1 张图', noState.images.length == 1, '${noState.images.length}');

  final noStateRunning = BatchResponseParser.parse(jsonDecode(
      '{"name":"batches/y","done":false,"metadata":{"state":"BATCH_STATE_RUNNING"}}'));
  check('仍在跑的不会被误判成功', !noStateRunning.isSucceeded);

  stdout.writeln(_fail == 0 ? '\n结果：全部通过 ✅' : '\n结果：$_fail 项失败 ❌');
  exit(_fail == 0 ? 0 : 1);
}
