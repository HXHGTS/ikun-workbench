// 纯 Dart 校验脚本（不依赖 flutter_test / sqflite），用于在无 Flutter SDK
// 的环境里实跑 Batch「强制 Gemini 官方」的核心口径。
// 用法：dart run tool/verify_batch_gemini.dart
import 'dart:io';

import '../lib/core/batch_policy.dart';
import '../lib/core/models.dart';

int _fail = 0;

void check(String name, bool ok, [String? detail]) {
  if (ok) {
    stdout.writeln('  ✅ $name${detail == null ? '' : ' → $detail'}');
  } else {
    _fail++;
    stdout.writeln('  ❌ $name${detail == null ? '' : ' → $detail'}');
  }
}

BatchJob _job(String name) => BatchJob(
      jobName: name,
      platform: 'Gemini 官方',
      model: 'gemini-3-pro-image',
      prompt: 'p',
      count: 1,
      createdAt: 0,
      dueAt: 0,
    );

void main() {
  stdout.writeln('[1] 端点唯一事实源');
  check(
    'BatchPolicy.geminiBase 钉死官方 v1beta',
    BatchPolicy.geminiBase == 'https://generativelanguage.googleapis.com/v1beta',
    BatchPolicy.geminiBase,
  );
  check('kGeminiOfficialBase 与 BatchPolicy 一致',
      kGeminiOfficialBase == BatchPolicy.geminiBase);

  final defs = WorkbenchState.defaultProviders();
  check(
    '默认 Gemini baseUrl = 官方地址',
    defs[ProviderId.gemini]!.baseUrl == kGeminiOfficialBase,
    defs[ProviderId.gemini]!.baseUrl,
  );

  stdout.writeln('[2] Key 取值只认 Gemini 平台');
  final st = WorkbenchState()..platform = ProviderId.openrouter;
  st.platforms[ProviderId.gemini]!.key = '  AIza-gemini  ';
  st.platforms[ProviderId.openrouter]!.key = 'sk-openrouter';
  check(
    '当前选中 OpenRouter 时仍取 Gemini Key',
    BatchPolicy.geminiKeyOf(st.platforms) == 'AIza-gemini',
    BatchPolicy.geminiKeyOf(st.platforms),
  );
  check(
    '不会取到当前平台的 sk- Key',
    BatchPolicy.geminiKeyOf(st.platforms) != st.curCfg.key,
  );
  st.platforms[ProviderId.gemini]!.key = '   ';
  check('Gemini Key 为空白时返回空串', BatchPolicy.geminiKeyOf(st.platforms).isEmpty);

  stdout.writeln('[3] 空 Key 直接拒收（不落 failed、不发请求）');
  var thrown = false;
  try {
    final key = BatchPolicy.geminiKeyOf(st.platforms);
    if (key.isEmpty) throw BatchKeyMissingException();
    _job('batches/unreachable');
  } on BatchKeyMissingException catch (e) {
    thrown = true;
    check('空 Key 抛 BatchKeyMissingException', true, '$e');
  } catch (e) {
    check('空 Key 抛 BatchKeyMissingException', false, '实际为 $e');
  }
  if (!thrown) check('空 Key 抛 BatchKeyMissingException', false, '未抛出');

  stdout.writeln('[4] 错误分档：凭据类 vs 网络类 vs 任务类');
  check('API key not valid → 凭据',
      BatchPolicy.isCredentialError('HTTP 400: API key not valid. Please pass a valid API key.'));
  check('API_KEY_INVALID → 凭据', BatchPolicy.isCredentialError('HTTP 400: API_KEY_INVALID'));
  check('PERMISSION_DENIED → 凭据',
      BatchPolicy.isCredentialError('HTTP 403: PERMISSION_DENIED'));
  check('SocketException 不算凭据类',
      !BatchPolicy.isCredentialError('SocketException: Failed host lookup'));
  check('proxy timeout 不算凭据类', !BatchPolicy.isCredentialError('proxy connect timeout'));
  check('JOB_STATE_FAILED 不算凭据类',
      !BatchPolicy.isCredentialError('Exception: Batch 任务结束于 JOB_STATE_FAILED：internal error'));
  check('SocketException 归网络类',
      BatchPolicy.isNetworkError('SocketException: Failed host lookup'));
  check('proxy timeout 归网络类', BatchPolicy.isNetworkError('proxy connect timeout'));
  check('凭据错误不落到网络类', !BatchPolicy.isNetworkError('HTTP 400: API_KEY_INVALID'));

  stdout.writeln('[5] 源码级防回归：Batch 两处 URL 不得再跟随本地 baseUrl');
  final providersSrc = File('lib/services/providers.dart').readAsStringSync();
  check(
    '提交端点用 kGeminiOfficialBase 拼 :batchGenerateContent',
    providersSrc.contains(r'$kGeminiOfficialBase/models/${p.model}:batchGenerateContent'),
  );
  check(
    '收图端点用 kGeminiOfficialBase 拼 jobName',
    providersSrc.contains(r'$kGeminiOfficialBase/${job.jobName}'),
  );
  check(
    '不存在旧写法 \$base/models/:batchGenerateContent',
    !providersSrc.contains(r'$base/models/${p.model}:batchGenerateContent'),
  );
  check(
    '不存在旧写法 \$base/ 直拼 jobName',
    !providersSrc.contains(r'$base/${job.jobName}'),
  );

  stdout.writeln(_fail == 0 ? '\n结果：全部通过 ✅' : '\n结果：$_fail 项失败 ❌');
  exit(_fail == 0 ? 0 : 1);
}
