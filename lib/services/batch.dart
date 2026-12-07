import '../core/batch_policy.dart';
import '../core/models.dart';
import '../core/rust_bridge.dart';
import '../core/storage.dart';
import 'providers.dart';

export '../core/batch_policy.dart' show BatchKeyMissingException, BatchPolicy;

/// Batch 异步任务的排期与收取。
///
/// 设计前提：手机可能无法直连 Gemini（需代理），所以：
/// - 原生侧只负责按「设定间隔的整数倍」到点弹幽默提醒，绝不联网、不写「自动收图」；
/// - 真正的取图发生在 App 内，复用用户配置的代理；
/// - 全程不轮询，每次只发一次 GET。
///
/// 口径铁律（唯一事实源见 [BatchPolicy]）：
/// - Batch 只走 Gemini 官方接口，提交与收图**一律**用 [BatchPolicy.geminiBase]；
/// - API Key **一律**取 [BatchPolicy.geminiKeyOf]，切平台后点收图不会用错 Key。
class BatchCollector {
  static const int minIntervalMs = 30 * 60 * 1000; // 0.5h

  /// Batch 提交与收图共用的官方根地址（转发自 [BatchPolicy]，保留旧调用点兼容）。
  static const String geminiBase = BatchPolicy.geminiBase;

  /// 唯一的 Key 取值入口（转发自 [BatchPolicy]）。
  static String geminiKeyOf(Map<ProviderId, ProviderConfig> platforms) =>
      BatchPolicy.geminiKeyOf(platforms);

  /// 凭据类错误判定（转发自 [BatchPolicy]）。
  static bool isCredentialError(String msg) => BatchPolicy.isCredentialError(msg);

  /// 根据用户设置的小时数（0.5 ~ 72）换算毫秒间隔。
  static int intervalMsFromHours(double hours) =>
      (sanitizeBatchHours(hours) * 3600 * 1000).round();

  /// 计算下一个「整数倍」提醒时间戳：createdAt + k * intervalMs > now（k >= 1）。
  static int nextDueAt({
    required int createdAt,
    required int now,
    required int intervalMs,
  }) {
    final step = intervalMs < minIntervalMs ? minIntervalMs : intervalMs;
    if (now < createdAt + step) return createdAt + step;
    final k = ((now - createdAt) ~/ step) + 1;
    return createdAt + k * step;
  }

  /// 提交成功后落库，并交给系统排一个「设定时间后」的闹钟提醒。
  static Future<BatchJob> enqueue({
    required BatchQueuedException queued,
    required ProviderId platform,
    required ProviderConfig cfg,
    required String prompt,
    required double reminderHours,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final stepMs = intervalMsFromHours(reminderHours);
    final job = BatchJob(
      jobName: queued.jobName,
      platform: platform.label,
      model: queued.model,
      prompt: prompt,
      count: queued.count,
      createdAt: now,
      intervalMs: stepMs,
      dueAt: now + stepMs,
    );
    final id = await AppStorage.addBatchJob(job);
    final saved = BatchJob(
      id: id,
      jobName: job.jobName,
      platform: job.platform,
      model: job.model,
      prompt: job.prompt,
      count: job.count,
      createdAt: job.createdAt,
      intervalMs: job.intervalMs,
      dueAt: job.dueAt,
      state: job.state,
      error: job.error,
    );

    // 只排提醒，不传 Key/URL：取图必须回 App 内走代理
    try {
      await NativeBridge.scheduleBatchAlarm(saved);
    } catch (_) {}
    return saved;
  }

  /// App 启动 / 回到前台时调用：收本地已到期的任务（走用户代理）。
  ///
  /// 只认 Gemini 官方 Key；Key 缺失时整体跳过，不发半截请求、不误判 failed。
  static Future<int> collectAll({
    required Map<ProviderId, ProviderConfig> platforms,
    required ProxySettings proxy,
  }) async {
    final key = BatchPolicy.geminiKeyOf(platforms);
    if (key.isEmpty) return 0; // 没 Key 就不发请求，任务保持 pending 等提醒
    final due = await AppStorage.pendingBatchJobs();
    final now = DateTime.now().millisecondsSinceEpoch;
    var imported = 0;
    for (final job in due) {
      if (job.dueAt > now) continue;
      imported += await _collectOne(job, key, proxy);
    }
    return imported;
  }

  /// 立刻尝试收取（用户手动点「立即收图」），不看 dueAt；一律用 Gemini 官方 Key。
  static Future<int> collectOneNow(
    BatchJob job,
    Map<ProviderId, ProviderConfig> platforms,
    ProxySettings proxy,
  ) {
    final key = BatchPolicy.geminiKeyOf(platforms);
    if (key.isEmpty) throw BatchKeyMissingException();
    return _collectOne(job, key, proxy);
  }

  /// 同一 jobName 正在收取时的去重标记：
  /// 防止「回前台自动收」与「提交历史里点立即收图」并发，导致同一批图重复入库。
  static final Set<String> _inFlightJobs = <String>{};

  static Future<int> _collectOne(BatchJob job, String apiKey, ProxySettings proxy) async {
    if (!_inFlightJobs.add(job.jobName)) return 0;
    try {
      return await _collectOneUnlocked(job, apiKey, proxy);
    } finally {
      _inFlightJobs.remove(job.jobName);
    }
  }

  /// 把任务的提醒顺延到下一个整数倍并重新排闹钟。
  static Future<void> _reschedule(BatchJob job) async {
    job.dueAt = nextDueAt(
      createdAt: job.createdAt,
      now: DateTime.now().millisecondsSinceEpoch,
      intervalMs: job.intervalMs,
    );
    await AppStorage.updateBatchJob(job);
    try {
      await NativeBridge.scheduleBatchAlarm(job);
    } catch (_) {}
  }

  static Future<int> _collectOneUnlocked(
      BatchJob job, String apiKey, ProxySettings proxy) async {
    final cfg = ProviderConfig(
      key: apiKey,
      baseUrl: BatchPolicy.geminiBase,
      imgModel: job.model,
      vidModel: '',
      chatModel: '',
    );
    try {
      final res = await ProviderService.fetchBatchResultOnce(
        cfg: cfg,
        proxy: proxy,
        job: job,
      );
      if (res == null) {
        // 服务端还在跑：顺延到下一个整数倍提醒点（绝不轮询）
        await _reschedule(job);
        return 0;
      }
      if (res.results.isEmpty) {
        job.state = 'failed';
        job.error = '任务完成但没有返回图片';
        await AppStorage.updateBatchJob(job);
        await NativeBridge.cancelBatchAlarm(job.jobName);
        await NativeBridge.notifyResult(ok: false, text: '${job.model} Batch 未返回图片');
        return 0;
      }
      for (final rec in res.results) {
        await AppStorage.addHistory(rec);
      }
      job.state = 'done';
      await AppStorage.updateBatchJob(job);
      await NativeBridge.cancelBatchAlarm(job.jobName);
      await NativeBridge.notifyResult(
        ok: true,
        text: '${res.results.length} 张图已到手 · ${job.model}（Batch 5 折）',
      );
      return res.results.length;
    } catch (e) {
      final msg = e.toString();
      // ① 凭据类：Key 与官方端点不匹配。**不落 failed**（否则 pendingBatchJobs
      //    再也捞不到它，等于静默判死），只记错误并顺延提醒：存好 Key 下一轮自动收。
      if (BatchPolicy.isCredentialError(msg)) {
        job.error = 'Gemini 官方 Key 无效或无权限：$msg';
        await _reschedule(job);
        await NativeBridge.notifyResult(ok: false, text: 'Batch 收取失败（Key 问题）：$msg');
        return 0;
      }
      // ② 网络/代理失败也不判死刑：顺延到下一个整数倍提醒点，等用户开好代理再试
      if (BatchPolicy.isNetworkError(msg)) {
        job.error = msg;
        await _reschedule(job);
        return 0;
      }
      // ③ 其余（任务本身失败/过期等）：落 failed 并撤掉提醒
      job.state = 'failed';
      job.error = msg;
      await AppStorage.updateBatchJob(job);
      await NativeBridge.cancelBatchAlarm(job.jobName);
      await NativeBridge.notifyResult(ok: false, text: 'Batch 收取失败：$e');
      return 0;
    }
  }
}
