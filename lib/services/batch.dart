import '../core/models.dart';
import '../core/rust_bridge.dart';
import '../core/storage.dart';
import 'providers.dart';

/// Batch 异步任务的排期与收取。
///
/// 设计前提：手机可能无法直连 Gemini（需代理），所以：
/// - 原生侧只负责按「设定间隔的整数倍」到点弹幽默提醒，绝不联网、不写「自动收图」；
/// - 真正的取图发生在 App 内，复用用户配置的代理；
/// - 全程不轮询，每次只发一次 GET。
class BatchCollector {
  static const int minIntervalMs = 30 * 60 * 1000; // 0.5h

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
  static Future<int> collectAll({
    required ProviderConfig Function() cfgOf,
    required ProxySettings proxy,
  }) async {
    final due = await AppStorage.pendingBatchJobs();
    final now = DateTime.now().millisecondsSinceEpoch;
    var imported = 0;
    for (final job in due) {
      if (job.dueAt > now) continue;
      imported += await _collectOne(job, cfgOf().key, proxy);
    }
    return imported;
  }

  /// 立刻尝试收取（用户手动点「现在收」），不看 dueAt。
  static Future<int> collectOneNow(BatchJob job, String apiKey, ProxySettings proxy) =>
      _collectOne(job, apiKey, proxy);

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

  static Future<int> _collectOneUnlocked(BatchJob job, String apiKey, ProxySettings proxy) async {
    final cfg = ProviderConfig(
      key: apiKey,
      baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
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
        final now = DateTime.now().millisecondsSinceEpoch;
        job.dueAt = nextDueAt(
          createdAt: job.createdAt,
          now: now,
          intervalMs: job.intervalMs,
        );
        await AppStorage.updateBatchJob(job);
        try {
          await NativeBridge.scheduleBatchAlarm(job);
        } catch (_) {}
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
      // 网络/代理失败不判死刑：顺延到下一个整数倍提醒点，等用户开好代理再试
      final msg = e.toString();
      final isNetwork = msg.contains('Socket') ||
          msg.contains('proxy') ||
          msg.contains('timeout') ||
          msg.contains('连接') ||
          msg.contains('Connection');
      if (isNetwork) {
        final now = DateTime.now().millisecondsSinceEpoch;
        job.dueAt = nextDueAt(
          createdAt: job.createdAt,
          now: now,
          intervalMs: job.intervalMs,
        );
        job.error = msg;
        await AppStorage.updateBatchJob(job);
        try {
          await NativeBridge.scheduleBatchAlarm(job);
        } catch (_) {}
        return 0;
      }
      job.state = 'failed';
      job.error = msg;
      await AppStorage.updateBatchJob(job);
      await NativeBridge.cancelBatchAlarm(job.jobName);
      await NativeBridge.notifyResult(ok: false, text: 'Batch 收取失败：$e');
      return 0;
    }
  }
}
