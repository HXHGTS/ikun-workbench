import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../core/models.dart';
import '../core/rust_bridge.dart';
import '../core/storage.dart';
import 'providers.dart';

/// Batch 异步任务的排期与收取。
/// 全程不轮询：提交时只记录任务与到期时间，到点后单次查询。
class BatchCollector {
  /// 24 小时 + 2 分钟余量，避开服务端刚好卡在边界。
  static const Duration delay = Duration(hours: 24, minutes: 2);

  static const String _importManifest = 'pending_batch_import.json';

  /// 提交成功后落库，并交给系统排一个 24h 后的定时任务。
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

    // 交给原生层定时唤醒（自带 24h 精度兜底；失败不影响 App 内到点收取）
    try {
      await NativeBridge.scheduleBatchAlarm(saved, apiKey: cfg.key, baseUrl: cfg.baseUrl);
    } catch (_) {}
    return saved;
  }

  /// App 启动 / 回到前台时调用：先吃原生后台下好的图，再收本地到期的任务。
  static Future<int> collectAll({required ProviderConfig Function() cfgOf}) async {
    var imported = await _importNativeDownloads();

    final due = await AppStorage.pendingBatchJobs();
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final job in due) {
      if (job.dueAt > now) continue;
      imported += await _collectOne(job, cfgOf().key);
    }
    return imported;
  }

  /// 立刻尝试收取（用户手动点「现在收」），不看 dueAt。
  static Future<int> collectOneNow(BatchJob job, String apiKey) =>
      _collectOne(job, apiKey);

  static Future<int> _collectOne(BatchJob job, String apiKey) async {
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
        proxy: ProxySettings(mode: ProxyMode.system),
        job: job,
      );
      if (res == null) {
        // 服务端还在跑：顺延 6 小时再试，绝不进入轮询
        job.dueAt = DateTime.now().millisecondsSinceEpoch + const Duration(hours: 6).inMilliseconds;
        await AppStorage.updateBatchJob(job);
        try {
          await NativeBridge.scheduleBatchAlarm(job, apiKey: apiKey, baseUrl: cfg.baseUrl);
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
      job.state = 'failed';
      job.error = e.toString();
      await AppStorage.updateBatchJob(job);
      await NativeBridge.notifyResult(ok: false, text: 'Batch 收取失败：$e');
      return 0;
    }
  }

  /// 原生后台服务把图下到 media 目录并写清单，这里导入历史记录。
  static Future<int> _importNativeDownloads() async {
    try {
      final dir = Directory(AppStorage.mediaDir);
      if (!await dir.exists()) return 0;
      final manifest = File(p.join(dir.path, _importManifest));
      if (!await manifest.exists()) return 0;

      final raw = await manifest.readAsString();
      await manifest.delete();
      final list = jsonDecode(raw);
      if (list is! List) return 0;

      var n = 0;
      for (final item in list) {
        if (item is! Map) continue;
        final path = item['file']?.toString() ?? '';
        if (path.isEmpty || !await File(path).exists()) continue;
        await AppStorage.addHistory(MediaResult(
          kind: TaskKind.image,
          platform: item['platform']?.toString() ?? 'Gemini 官方',
          model: item['model']?.toString() ?? '',
          prompt: item['prompt']?.toString() ?? '',
          filePath: path,
          mime: item['mime']?.toString() ?? 'image/png',
          costText: 'Batch 5 折',
          createdAt: (item['createdAt'] as num?)?.toInt() ??
              DateTime.now().millisecondsSinceEpoch,
        ));
        n++;
      }
      if (n > 0) {
        await NativeBridge.notifyResult(ok: true, text: '后台已收回 $n 张 Batch 图片');
      }
      return n;
    } catch (_) {
      return 0;
    }
  }
}
