import '../core/models.dart';
import '../core/rust_bridge.dart';
import '../core/storage.dart';
import 'providers.dart';

/// Batch 异步任务的排期与收取。
///
/// 设计前提：手机可能无法直连 Gemini（需代理），所以：
/// - 原生侧只负责「到点弹通知提醒」，不联网、不持有 Key；
/// - 真正的取图发生在 App 内，复用用户配置的代理；
/// - 全程不轮询，每次只发一次 GET。
class BatchCollector {
  /// 24 小时 + 2 分钟余量，避开服务端刚好卡在边界。
  static const Duration delay = Duration(hours: 24, minutes: 2);

  /// 提交成功后落库，并交给系统排一个 24h 后的提醒。
  static Future<BatchJob> enqueue({
    required BatchQueuedException queued,
    required ProviderId platform,
    required ProviderConfig cfg,
    required String prompt,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final job = BatchJob(
      jobName: queued.jobName,
      platform: platform.label,
      model: queued.model,
      prompt: prompt,
      count: queued.count,
      createdAt: now,
      dueAt: now + delay.inMilliseconds,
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

  /// App 启动 / 回到前台时调用：收本地到期的任务（走用户代理）。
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

  static Future<int> _collectOne(BatchJob job, String apiKey, ProxySettings proxy) async {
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
        // 服务端还在跑：顺延 6 小时再试，绝不进入轮询
        job.dueAt = DateTime.now().millisecondsSinceEpoch + const Duration(hours: 6).inMilliseconds;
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
        text: '${res.results.length} 张图已收回 · ${job.model}（Batch 5 折）',
      );
      return res.results.length;
    } catch (e) {
      // 网络/代理失败不该判死刑：顺延 6 小时，等用户下次开着代理再试
      final msg = e.toString();
      final isNetwork = msg.contains('Socket') ||
          msg.contains('proxy') ||
          msg.contains('timeout') ||
          msg.contains('连接') ||
          msg.contains('Connection');
      if (isNetwork) {
        job.dueAt = DateTime.now().millisecondsSinceEpoch +
            const Duration(hours: 6).inMilliseconds;
        job.error = msg;
        await AppStorage.updateBatchJob(job);
        await NativeBridge.scheduleBatchAlarm(job);
        return 0;
      }
      job.state = 'failed';
      job.error = msg;
      await AppStorage.updateBatchJob(job);
      await NativeBridge.notifyResult(ok: false, text: 'Batch 收取失败：$e');
      return 0;
    }
  }
}
