import 'dart:async';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';
import '../core/gemini_tools.dart';
import '../core/grounding_sources.dart';
import '../core/models.dart';
import '../core/rust_bridge.dart';
import '../core/storage.dart';
import '../services/batch.dart';
import '../services/providers.dart';
import 'glass_widgets.dart';
import 'history_drawer.dart';
import 'media_viewer.dart';
import 'settings_dialog.dart';

class WorkbenchPage extends StatefulWidget {
  final WorkbenchState initialState;
  const WorkbenchPage({super.key, required this.initialState});

  @override
  State<WorkbenchPage> createState() => _WorkbenchPageState();
}

class _WorkbenchPageState extends State<WorkbenchPage> with WidgetsBindingObserver {
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  final _histKey = GlobalKey<HistoryDrawerState>();
  late WorkbenchState state;

  final _keyCtrl = TextEditingController();
  final _baseCtrl = TextEditingController();
  final _imgModelCtrl = TextEditingController();
  final _vidModelCtrl = TextEditingController();
  final _chatModelCtrl = TextEditingController();
  final _promptCtrl = TextEditingController();
  final _customWCtrl = TextEditingController();
  final _customHCtrl = TextEditingController();
  final _customResCtrl = TextEditingController();
  final _customDurCtrl = TextEditingController();

  bool _hideKey = true;
  bool _fetchingModels = false;
  bool _optimizing = false;
  bool _busy = false;
  bool _abortFlag = false;
  double? _vidProgress;
  String _statusText = '';
  bool _statusErr = false;
  String _balanceText = '💰 填写 Key 后可查余额';
  final Map<ProviderId, ({String text, int ts})> _balCache = {};

  /// 本次生成得到的接地来源（用于按官方要求展示署名链接）。
  GroundingResult _grounding = const GroundingResult();

  final List<String> _refPaths = [];
  final List<MediaResult> _results = [];
  String? _prevPromptForUndo;
  List<BatchJob> _pendingJobs = [];
  bool _batchJobBusy = false;

  @override
  void initState() {
    super.initState();
    state = widget.initialState;
    _syncCtrlsFromState();
    _refreshBalance(force: false);
    _refreshPendingJobs();
    WidgetsBinding.instance.addPostFrameCallback((_) => _collectDueJobs());
    WidgetsBinding.instance.addObserver(this);
  }

  Future<void> _refreshPendingJobs() async {
    final jobs = await AppStorage.pendingBatchJobs();
    if (mounted) setState(() => _pendingJobs = jobs);
  }

  /// 回到前台或启动时：收原生后台下好的图 + 收取已到期的任务（不轮询）。
  Future<void> _collectDueJobs() async {
    try {
      final n = await BatchCollector.collectAll(
        platforms: state.platforms,
        proxy: state.proxy,
      );
      await _refreshPendingJobs();
      if (n > 0 && mounted) {
        _toast('📥 已收回 $n 张 Batch 图片');
        final hist = await AppStorage.listHistory();
        if (mounted && hist.isNotEmpty) {
          setState(() => _results.clear());
        }
      }
    } catch (_) {}
  }

  /// Batch 首次使用前的权限弹窗：通知 + 电池白名单（否则 24h 定时会被 Doze 压住）。
  Future<void> _ensureBatchPermissions() async {
    final okNotif = await NativeBridge.hasNotifPermission();
    final exempt = await NativeBridge.isBatteryExempt();
    if (okNotif && exempt) return;
    if (!mounted) return;
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF22264F),
        title: const Text('Batch 需要后台权限', style: TextStyle(color: Colors.white)),
        content: Text(
          'Batch 任务会在 ${formatBatchHours(state.batchReminderHours)} 小时后响铃提醒你打开 App 试试收图（没收到会在整数倍时间再喊你）：\n\n'
          '1. 通知权限 —— 到点弹幽默提醒\n'
          '2. 忽略电池优化 —— 否则系统休眠会推迟闹钟\n\n'
          '取图始终由你在 App 内走代理完成，绝不会在后台偷跑直连。\n'
          '没有这些权限也能提交，只是可能收不到到点提醒。',
          style: const TextStyle(color: Colors.white70, fontSize: 13, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('暂不'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('去授权'),
          ),
        ],
      ),
    );
    if (go != true) return;
    if (!okNotif) await NativeBridge.requestNotifPermission();
    if (!exempt) await NativeBridge.requestBatteryExemption();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState st) {
    if (st == AppLifecycleState.resumed) _collectDueJobs();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _keyCtrl.dispose();
    _baseCtrl.dispose();
    _imgModelCtrl.dispose();
    _vidModelCtrl.dispose();
    _chatModelCtrl.dispose();
    _promptCtrl.dispose();
    _customWCtrl.dispose();
    _customHCtrl.dispose();
    _customResCtrl.dispose();
    _customDurCtrl.dispose();
    super.dispose();
  }

  void _syncCtrlsFromState() {
    final cfg = state.curCfg;
    _keyCtrl.text = cfg.key;
    _baseCtrl.text = cfg.baseUrl;
    _imgModelCtrl.text = cfg.imgModel;
    _vidModelCtrl.text = cfg.vidModel;
    _chatModelCtrl.text = cfg.chatModel;
    _promptCtrl.text = state.prompt;
    _customWCtrl.text = state.customW;
    _customHCtrl.text = state.customH;
    _customResCtrl.text = state.customRes;
    _customDurCtrl.text = state.customDur;
  }

  void _toast(String msg, {bool isErr = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(msg, style: const TextStyle(color: Colors.white, fontSize: 13)),
          backgroundColor: isErr
              ? const Color(0xFF9C2D49).withValues(alpha: 0.94)
              : const Color(0xFF282D5C).withValues(alpha: 0.94),
          behavior: SnackBarBehavior.floating,
          duration: Duration(milliseconds: isErr ? 4500 : 2800),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      );
  }

  void _save() {
    AppStorage.saveState(state);
  }

  List<String> _modelsFor(String kind) {
    final c = state.modelCache[state.platform];
    final vidRe = RegExp(r't2v|i2v|video|sora|kling|veo|seedance|hailuo|omni', caseSensitive: false);
    if (kind == 'img') {
      return {...ProviderService.defaultImgModels(state.platform), ...?(c?.img)}
          .where((m) => !vidRe.hasMatch(m))
          .toList();
    }
    if (kind == 'vid') {
      return {...ProviderService.defaultVidModels(state.platform), ...?(c?.vid)}
          .where((m) => m.isNotEmpty)
          .toList();
    }
    final base = {...ProviderService.defaultChatModels(state.platform), ...?(c?.chat)}
        .where((m) => m.isNotEmpty);
    if (state.task == TaskKind.image && _refPaths.isNotEmpty) {
      return base
          .where((m) => ProviderService.supportsVisionChatModel(m, cache: c))
          .toList();
    }
    return base.toList();
  }

  Future<void> _fetchModels() async {
    if (state.curCfg.key.trim().isEmpty) {
      _toast('请先填写 API Key', isErr: true);
      return;
    }
    setState(() => _fetchingModels = true);
    try {
      final entry = await ProviderService.fetchModels(
        id: state.platform,
        cfg: state.curCfg,
        proxy: state.proxy,
      );
      state.modelCache[state.platform] = entry;
      _save();
      if (!mounted) return;
      setState(() => _fetchingModels = false);
      _toast('模型拉取成功：生图 ${entry.img.length} · 视频 ${entry.vid.length} · 对话 ${entry.chat.length}');
    } catch (e) {
      if (!mounted) return;
      setState(() => _fetchingModels = false);
      _toast('拉取失败：$e', isErr: true);
    }
  }

  Future<void> _refreshBalance({bool force = false}) async {
    final pId = state.platform;
    final cfg = state.curCfg;
    if (cfg.key.trim().isEmpty) {
      setState(() => _balanceText = '💰 填写 Key 后可查余额');
      return;
    }
    if (!ProviderService.supportsBalance(pId)) {
      final txt = await ProviderService.fetchBalance(id: pId, cfg: cfg, proxy: state.proxy);
      if (mounted) setState(() => _balanceText = '💰 $txt');
      return;
    }
    final cached = _balCache[pId];
    if (!force && cached != null && DateTime.now().millisecondsSinceEpoch - cached.ts < 5 * 60 * 1000) {
      setState(() => _balanceText = '💰 ${pId.label} 余额：${cached.text}（缓存）');
      return;
    }
    setState(() => _balanceText = '⏳ 查询余额中…');
    try {
      final txt = await ProviderService.fetchBalance(id: pId, cfg: cfg, proxy: state.proxy);
      _balCache[pId] = (text: txt, ts: DateTime.now().millisecondsSinceEpoch);
      if (mounted && state.platform == pId) {
        setState(() => _balanceText = '💰 ${pId.label} 余额：$txt');
      }
    } catch (e) {
      if (mounted && state.platform == pId) {
        setState(() => _balanceText = '💰 查询失败：$e');
      }
    }
  }

  Future<void> _pickRefs() async {
    if (_refPaths.length >= 4) {
      _toast('参考图最多 4 张', isErr: true);
      return;
    }
    final files = await FilePicker.pickFiles(type: FileType.image);
    if (files.isEmpty) return;
    setState(() {
      for (final f in files) {
        if (f.path != null && _refPaths.length < 4) {
          _refPaths.add(f.path!);
        }
      }
    });
  }

  Future<void> _optimizePrompt() async {
    final raw = _promptCtrl.text.trim();
    if (raw.isEmpty) {
      _toast('请先输入需要优化的提示词', isErr: true);
      return;
    }
    if (state.curCfg.key.trim().isEmpty) {
      _toast('请先填写 ${state.platform.label} 的 API Key', isErr: true);
      return;
    }
    state.curCfg.chatModel = _chatModelCtrl.text.trim();
    _save();
    final useRefs = state.task == TaskKind.image && _refPaths.isNotEmpty;
    final cache = state.modelCache[state.platform];
    if (useRefs && !ProviderService.supportsVisionChatModel(state.curCfg.chatModel, cache: cache)) {
      _toast('生图带参考图时，优化模型必须具备视觉能力，请先换选视觉模型', isErr: true);
      return;
    }
    setState(() => _optimizing = true);
    try {
      final improved = await ProviderService.optimizePrompt(
        id: state.platform,
        cfg: state.curCfg,
        proxy: state.proxy,
        task: state.task,
        lang: state.optimizeLang,
        inputPrompt: raw,
        refPaths: useRefs ? List.of(_refPaths) : const [],
        modelCache: cache,
      );
      if (!mounted) return;
      setState(() {
        _prevPromptForUndo = raw;
        _promptCtrl.text = improved;
        state.prompt = improved;
        _optimizing = false;
      });
      _save();
      _toast('✨ 提示词优化完成（可点 ↩ 还原）');
    } catch (e) {
      if (!mounted) return;
      setState(() => _optimizing = false);
      _toast('优化失败：$e', isErr: true);
    }
  }

  double _curRatioFloat() {
    if (state.ratio == 'custom') {
      final w = double.tryParse(_customWCtrl.text.trim()) ?? 16;
      final h = double.tryParse(_customHCtrl.text.trim()) ?? 9;
      return (w > 0 && h > 0) ? w / h : 16 / 9;
    }
    final wh = ProviderService.ratios[state.ratio];
    return wh != null ? wh[0] / wh[1] : 16 / 9;
  }

  List<int>? _targetWH() {
    if (state.ratio == 'custom') {
      final w = int.tryParse(_customWCtrl.text.trim()) ?? 0;
      final h = int.tryParse(_customHCtrl.text.trim()) ?? 0;
      return (w > 0 && h > 0) ? [w, h] : null;
    }
    return ProviderService.ratios[state.ratio];
  }

  Future<void> _generate() async {
    if (_busy) return;
    final cfg = state.curCfg;
    if (cfg.key.trim().isEmpty) {
      _toast('请先填写 ${state.platform.label} 的 API Key', isErr: true);
      return;
    }
    final model = state.task == TaskKind.image ? _imgModelCtrl.text.trim() : _vidModelCtrl.text.trim();
    if (model.isEmpty) {
      _toast('请填写模型 ID', isErr: true);
      return;
    }
    if (state.task == TaskKind.image) {
      cfg.imgModel = model;
    } else {
      cfg.vidModel = model;
    }
    var prompt = _promptCtrl.text.trim();
    if (prompt.isEmpty) {
      _toast('提示词不能为空', isErr: true);
      return;
    }
    if (state.task == TaskKind.image && state.transparent) {
      prompt += '。Fully transparent background (alpha channel), no backdrop, subject isolated on transparency.';
    }

    final resMode = state.task == TaskKind.image ? state.imgRes : state.vidRes;
    List<int>? wh = _targetWH();
    if (resMode == 'custom') {
      final m = RegExp(r'(\d{2,5})\s*[x×*]\s*(\d{2,5})', caseSensitive: false).firstMatch(_customResCtrl.text);
      if (m != null) {
        wh = [int.parse(m.group(1)!), int.parse(m.group(2)!)];
      } else {
        _toast('请按 宽x高 格式填写自定义分辨率（如 2048x1152）', isErr: true);
        return;
      }
    } else if (state.task == TaskKind.image && resMode.isNotEmpty && state.platform != ProviderId.aihubmix && state.platform != ProviderId.gemini) {
      wh = ProviderService.calcResPixels(resMode, _curRatioFloat()) ?? wh;
    } else if (state.task == TaskKind.video && resMode.isNotEmpty && state.platform == ProviderId.aihubmix) {
      wh = ProviderService.calcVideoWH(resMode, _curRatioFloat()) ?? wh;
    }

    _save();
    setState(() {
      _busy = true;
      _abortFlag = false;
      _vidProgress = null;
      _statusErr = false;
      _grounding = const GroundingResult();
      _statusText = '正在请求 ${state.platform.label} · $model …';
    });

    try {
      if (state.task == TaskKind.image) {
        if (state.platform == ProviderId.gemini && state.geminiMode == GeminiApiMode.batch) {
          await _ensureBatchPermissions();
        }
        await NativeBridge.notifyShow(
          enabled: state.notifEnabled,
          priority: state.notifPriority,
          text: '图片生成中 · $model',
        );
        // 官方自带工具：搜索接地按开关 + 模型支持；url_context 仅当提示词含链接
        final tools = GeminiTools.decide(
          model: model,
          prompt: prompt,
          webSearchEnabled:
              state.platform == ProviderId.gemini && state.geminiWebSearch,
          imageSearchEnabled:
              state.platform == ProviderId.gemini && state.geminiImageSearch,
        );
        final list = await ProviderService.generateImages(
          id: state.platform,
          cfg: cfg,
          proxy: state.proxy,
          p: GenImageParams(
            model: model,
            prompt: prompt,
            refPaths: List.of(_refPaths),
            ratio: state.ratio,
            wh: wh,
            res: resMode,
            effort: state.effort,
            transparent: state.transparent,
            n: state.n,
            apiMode: state.geminiMode,
            webSearch: tools.webSearch,
            urlContext: tools.urlContext,
            imageSearch: tools.imageSearch,
          ),
        );
        for (final rec in list) {
          await AppStorage.addHistory(rec);
          if (mounted) setState(() => _results.insert(0, rec));
        }
        final cTxt = list.first.costText;
        // 取回本次接地来源：图搜/网页搜索命中时按官方要求展示署名
        setState(() {
          _grounding = ProviderService.lastGrounding;
          _statusErr = false;
          _statusText = '✅ 生成完成 · ${list.length} 张$cTxt · ${state.platform.label}';
        });
        _toast('🎉 生成完成 ${list.length} 张图');
        await NativeBridge.notifyResult(ok: true, text: '${list.length} 张图已生成 · $model$cTxt');
        _refreshBalance(force: true);
      } else {
        if (!ProviderService.supportsVideo(state.platform)) {
          throw Exception(ProviderService.videoNote(state.platform) ?? '当前平台不支持视频生成');
        }
        final dur = state.dur == 'custom' ? _customDurCtrl.text.trim() : state.dur;
        await NativeBridge.notifyShow(
          enabled: state.notifEnabled,
          priority: state.notifPriority,
          text: '视频生成中 · $model',
        );
        final params = GenVideoParams(
          model: model,
          prompt: prompt,
          refPaths: List.of(_refPaths),
          ratio: state.ratio,
          wh: wh,
          res: resMode,
          dur: dur,
        );
        final job = await ProviderService.submitVideo(
          id: state.platform,
          cfg: cfg,
          proxy: state.proxy,
          p: params,
        );
        final t0 = DateTime.now();
        var tick = 0;
        while (DateTime.now().difference(t0).inMinutes < 15) {
          if (_abortFlag) {
            setState(() {
              _statusErr = true;
              _statusText = '⏹ 已中止轮询（服务端任务 ID：${job.id}）';
            });
            return;
          }
          await Future<void>.delayed(const Duration(seconds: 10));
          if (!mounted) return;
          final poll = await ProviderService.pollVideo(
            id: state.platform,
            cfg: cfg,
            proxy: state.proxy,
            job: job,
          );
          final el = DateTime.now().difference(t0).inSeconds;
          if (poll.status == 'completed') {
            setState(() {
              _vidProgress = 0.99;
              _statusText = '视频就绪，流式落盘中…';
            });
            await NativeBridge.notifyUpdate(enabled: state.notifEnabled, text: '视频就绪，下载中…', progress: 99);
            final rec = await ProviderService.downloadVideoResult(
              id: state.platform,
              cfg: cfg,
              proxy: state.proxy,
              params: params,
              poll: poll,
            );
            await AppStorage.addHistory(rec);
            final mb = (await File(rec.filePath).length() / 1048576).toStringAsFixed(1);
            if (!mounted) return;
            setState(() {
              _vidProgress = 1.0;
              _results.insert(0, rec);
              _statusErr = false;
              _statusText = '✅ 视频生成完成 · $mb MB · ${el}s${rec.costText}';
            });
            _toast('🎬 视频生成完成 ($mb MB)');
            await NativeBridge.notifyResult(ok: true, text: '视频已生成 · $model · $mb MB${rec.costText}');
            _refreshBalance(force: true);
            return;
          }
          if (poll.status == 'failed' || poll.status == 'cancelled') {
            throw Exception('任务${poll.status}：${poll.error ?? ''}');
          }
          tick++;
          final ph = (0.20 + 0.72 * (1 - 1 / (1 + tick * 0.45))).clamp(0.1, 0.92);
          setState(() {
            _vidProgress = ph;
            _statusText = '生成中… ${poll.status} · 已等待 ${el}s（${job.id.substring(0, job.id.length > 16 ? 16 : job.id.length)}）';
          });
          await NativeBridge.notifyUpdate(
            enabled: state.notifEnabled,
            text: '${poll.status} · 已等待 ${el}s',
            progress: (ph * 100).round(),
          );
        }
        throw Exception('等待超时（15 分钟）');
      }
    } on BatchQueuedException catch (q) {
      if (!mounted) return;
      final hTxt = formatBatchHours(state.batchReminderHours);
      final job = await BatchCollector.enqueue(
        queued: q,
        platform: state.platform,
        cfg: state.curCfg,
        prompt: prompt,
        reminderHours: state.batchReminderHours,
      );
      await _refreshPendingJobs();
      if (!mounted) return;
      setState(() {
        _statusErr = false;
        _statusText = '⏳ 已接单 · ${q.count} 张 · 定好 $hTxt 小时后提醒你试试收图';
      });
      _toast('Batch 已提交（省 50%），$hTxt 小时后喊你回 App 试试看～');
      await NativeBridge.notifyResult(
        ok: true,
        text: '🎨 Batch 已排班：${q.count} 张 · 定好 $hTxt 小时后提醒你打开 App 试试（未收到会按整数倍续响）',
      );
      debugPrint('batch job queued: ${job.jobName}');
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusErr = true;
        _statusText = '❌ $e';
      });
      _toast('生成失败：$e', isErr: true);
      await NativeBridge.notifyResult(ok: false, text: '$model：$e');
    } finally {
      await NativeBridge.notifyHide();
      if (mounted) {
        setState(() {
          _busy = false;
          _vidProgress = null;
        });
      }
    }
  }

  /// 接地来源署名条。
  ///
  /// 官方硬性要求（Grounding with Google Image Search）：
  /// 必须提供指向「包含该图片的网页」的可点击链接，且单击即直达，不得经中间页。
  /// 因此这里每一条都是一次点击直接 launchUrl，不做二次确认或跳板。
  Widget _buildGroundingBar() {
    final g = _grounding;
    if (g.isEmpty || !g.hasAttribution) {
      // 有查询但无可署名来源时，仍如实告知已联网，避免用户以为没生效
      if (g.webSearchQueries.isEmpty && g.imageSearchQueries.isEmpty) {
        return const SizedBox.shrink();
      }
    }
    final links = g.sources.where((s) => s.hasLink).toList();
    if (links.isEmpty) {
      return const SizedBox.shrink();
    }
    final queries = <String>[
      ...g.imageSearchQueries,
      ...g.webSearchQueries,
    ].take(3).toList();

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 6),
      child: GlassPanel(
        blur: 10,
        borderRadius: BorderRadius.circular(12),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text('🔎', style: TextStyle(fontSize: 12)),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    queries.isEmpty
                        ? '已联网检索，来源如下'
                        : '已联网检索：${queries.join(' · ')}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.62),
                      fontSize: 10.5,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final s in links.take(6))
                  GestureDetector(
                    onTap: () async {
                      final uri = Uri.tryParse(s.clickableUri!);
                      if (uri == null) return;
                      final ok = await launchUrl(
                        uri,
                        mode: LaunchMode.externalApplication,
                      );
                      if (!ok && mounted) {
                        _toast('无法打开链接：${s.clickableUri}', isErr: true);
                      }
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 9, vertical: 4),
                      decoration: BoxDecoration(
                        color: const Color(0xFF8A93FF).withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: const Color(0xFF8A93FF).withValues(alpha: 0.35),
                        ),
                      ),
                      child: Text(
                        s.title ?? s.domain ?? '来源',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Color(0xFFB9BFFF),
                          fontSize: 10.5,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  String _dueLabel(int dueAt) {
    final d = DateTime.fromMillisecondsSinceEpoch(dueAt).difference(DateTime.now());
    if (d.isNegative) return '已到时间';
    if (d.inMinutes < 60) return '${d.inMinutes} 分钟后';
    return '${(d.inMinutes / 60).round()} 小时后';
  }

  Future<void> _collectOneJob(BatchJob job) async {
    setState(() => _batchJobBusy = true);
    try {
      final n = await BatchCollector.collectOneNow(job, state.platforms, state.proxy);
      await _refreshPendingJobs();
      if (!mounted) return;
      _toast(
        n > 0 ? '📥 顺利抱走 $n 张图！' : '古见还在打草稿，已顺延到下一轮整倍提醒（${_dueLabel(job.dueAt)}）',
        isErr: n == 0,
      );
      if (n > 0) _refreshBalance(force: true);
    } on BatchKeyMissingException catch (e) {
      if (mounted) _toast('$e', isErr: true);
    } catch (e) {
      if (mounted) _toast('收图失败：$e', isErr: true);
    } finally {
      if (mounted) setState(() => _batchJobBusy = false);
    }
  }

  Future<String> _saveToAlbum(MediaResult rec) async {
    final ext = p.extension(rec.filePath).replaceFirst('.', '');
    final name = 'komi_${rec.createdAt}_${rec.platform}.${ext.isEmpty ? (rec.kind == TaskKind.video ? 'mp4' : 'png') : ext}';
    return await NativeBridge.saveMediaToSystemAlbum(
      filePath: rec.filePath,
      fileName: name,
      mime: rec.mime,
    );
  }

  Widget _buildBackground(bool isLandscape) {
    final wp = state.wallpaper;
    Widget img;
    if (wp.mode == 'custom' && wp.customPath.isNotEmpty && File(wp.customPath).existsSync()) {
      img = Image.file(File(wp.customPath), fit: BoxFit.cover);
    } else {
      final preset = kWallpaperPresets.firstWhere(
        (e) => e.id == wp.mode,
        orElse: () => kWallpaperPresets.last,
      );
      img = Image.asset(isLandscape ? preset.landAsset : preset.portAsset, fit: BoxFit.cover);
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        img,
        Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                const Color(0xFF141634).withValues(alpha: wp.dim),
                const Color(0xFF141634).withValues(alpha: (wp.dim + 0.12).clamp(0.0, 0.88)),
              ],
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter, control: true): _generate,
      },
      child: Scaffold(
        key: _scaffoldKey,
        backgroundColor: const Color(0xFF191B3A),
        endDrawer: HistoryDrawer(
          key: _histKey,
          onToast: _toast,
          onSaveToAlbum: _saveToAlbum,
          onCollectNow: (job) async {
            // Batch 只走 Gemini 官方接口，Key 由 BatchCollector 统一取 Gemini 平台配置，
            // 与当前选中的平台无关；Key 为空时 collector 直接抛异常，不发请求。
            final n = await BatchCollector.collectOneNow(job, state.platforms, state.proxy);
            await _refreshPendingJobs();
            if (n > 0) _refreshBalance(force: true);
            return n;
          },
          onLoadToGallery: (rec) async {
            setState(() => _results.insert(0, rec));
            _toast('已从历史载入作品区 ✓');
          },
        ),
        body: LayoutBuilder(
          builder: (ctx, box) {
            final isLandscape = box.maxWidth >= box.maxHeight;
            final twoCol = box.maxWidth >= 920;
            final blur = state.wallpaper.blur;

            return Stack(
              fit: StackFit.expand,
              children: [
                _buildBackground(isLandscape),
                SafeArea(
                  child: Column(
                    children: [
                      // 接地来源署名（有接地命中时才出现）
                      _buildGroundingBar(),
                      // 顶栏
                      Padding(
                        padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            GlassPanel(
                              blur: blur,
                              borderRadius: BorderRadius.circular(18),
                              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                              child: const Align(
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  '🎬 ikun新媒体制作中心',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 18,
                                    fontWeight: FontWeight.w700,
                                    shadows: [Shadow(color: Color(0x880A0C24), blurRadius: 8)],
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Expanded(
                                  child: GlassButton(
                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                                    onTap: () {
                                      _scaffoldKey.currentState?.openEndDrawer();
                                      _histKey.currentState?.reload();
                                    },
                                    child: const Center(child: Text('🕘 历史')),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: GlassButton(
                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                                    onTap: () {
                                      showDialog(
                                        context: context,
                                        builder: (_) => SettingsDialog(
                                          state: state,
                                          onToast: _toast,
                                          onStateChanged: () {
                                            _syncCtrlsFromState();
                                            setState(() {});
                                          },
                                          onWipeAll: () async {
                                            await AppStorage.wipeAll();
                                            setState(() {
                                              state = WorkbenchState();
                                              _results.clear();
                                              _refPaths.clear();
                                              _syncCtrlsFromState();
                                            });
                                            _toast('全部本地数据已清空');
                                          },
                                        ),
                                      );
                                    },
                                    child: const Center(child: Text('⚙️ 设置')),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      // 主体区
                      Expanded(
                        child: twoCol
                            ? Padding(
                                padding: const EdgeInsets.fromLTRB(14, 4, 14, 14),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    SizedBox(
                                      width: 450,
                                      child: SingleChildScrollView(
                                        child: _buildControlPanel(blur),
                                      ),
                                    ),
                                    const SizedBox(width: 14),
                                    Expanded(child: _buildGalleryPanel(blur, expand: true)),
                                  ],
                                ),
                              )
                            : SingleChildScrollView(
                                padding: const EdgeInsets.fromLTRB(12, 4, 12, 20),
                                child: Column(
                                  children: [
                                    _buildControlPanel(blur),
                                    const SizedBox(height: 12),
                                    _buildGalleryPanel(blur, expand: false),
                                  ],
                                ),
                              ),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _lb(String title, [String sub = '']) => Padding(
        padding: const EdgeInsets.only(top: 12, bottom: 6),
        child: Row(
          children: [
            Text(
              title,
              style: const TextStyle(
                color: Color(0xFFD6DCFF),
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                shadows: [Shadow(color: Color(0x770A0C20), blurRadius: 5)],
              ),
            ),
            if (sub.isNotEmpty) ...[
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  sub,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.56), fontSize: 11),
                ),
              ),
            ],
          ],
        ),
      );

  Widget _buildControlPanel(double blur) {
    final cfg = state.curCfg;
    final caps = ProviderService.resCaps(
      state.platform,
      state.task,
      state.task == TaskKind.image ? _imgModelCtrl.text : _vidModelCtrl.text,
    );
    final resKeyVal = state.task == TaskKind.image ? state.imgRes : state.vidRes;
    final allowedRes = caps.modes.contains('custom') ? caps.modes : [...caps.modes, 'custom'];

    return GlassPanel(
      blur: blur,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text(
                '创作控制台',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  shadows: [Shadow(color: Color(0x770A0C20), blurRadius: 5)],
                ),
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  state.proxy.mode.label,
                  style: const TextStyle(color: Colors.white70, fontSize: 10.5),
                ),
              ),
            ],
          ),
          _lb('平台'),
          GlassSegment<ProviderId>(
            selected: state.platform,
            items: ProviderId.values.map((p) => (value: p, label: p.label)).toList(),
            onChanged: (p) {
              setState(() {
                state.platform = p;
                _syncCtrlsFromState();
                if (state.task == TaskKind.video && !ProviderService.supportsVideo(p)) {
                  _statusErr = false;
                  _statusText = '⚠ ${ProviderService.videoNote(p) ?? ''}';
                }
              });
              _save();
              _refreshBalance();
            },
          ),
          _lb('任务类型'),
          GlassSegment<TaskKind>(
            selected: state.task,
            wrap: false,
            items: const [
              (value: TaskKind.image, label: '🖼️ 图片'),
              (value: TaskKind.video, label: '🎬 视频'),
            ],
            onChanged: (t) {
              setState(() {
                state.task = t;
                if (t == TaskKind.video && !ProviderService.supportsVideo(state.platform)) {
                  _statusErr = false;
                  _statusText = '⚠ ${ProviderService.videoNote(state.platform) ?? ''}';
                }
              });
              _save();
            },
          ),
          _lb(
            'API Key',
            cfg.key.isEmpty
                ? '（未设置）'
                : '· 已保存（…${cfg.key.substring(cfg.key.length > 4 ? cfg.key.length - 4 : 0)}）',
          ),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _keyCtrl,
                  obscureText: _hideKey,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  decoration: glassInputDeco(state.platform == ProviderId.gemini ? 'AQ... / AIza...' : 'sk-...'),
                  onChanged: (v) {
                    cfg.key = v.trim();
                    _save();
                    setState(() {});
                  },
                ),
              ),
              const SizedBox(width: 6),
              GlassButton(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                onTap: () => setState(() => _hideKey = !_hideKey),
                child: Text(_hideKey ? '👁' : '🙈'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Theme(
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              tilePadding: EdgeInsets.zero,
              childrenPadding: const EdgeInsets.only(bottom: 4),
              title: Text(
                '高级：接口地址 Base URL',
                style: TextStyle(color: Colors.white.withValues(alpha: 0.72), fontSize: 12),
              ),
              iconColor: Colors.white70,
              collapsedIconColor: Colors.white54,
              children: [
                TextField(
                  controller: _baseCtrl,
                  style: const TextStyle(color: Colors.white, fontSize: 12.5),
                  decoration: glassInputDeco('https://...'),
                  onChanged: (v) {
                    cfg.baseUrl = v.trim().isNotEmpty
                        ? v.trim()
                        : WorkbenchState.defaultProviders()[state.platform]!.baseUrl;
                    _save();
                  },
                ),
              ],
            ),
          ),
          if (state.task == TaskKind.image) ...[
            _lb('图像模型'),
            ModelComboField(
              controller: _imgModelCtrl,
              models: _modelsFor('img'),
              hint: '模型 ID，点 ▾ 选择或手填',
              loading: _fetchingModels,
              onFetch: _fetchModels,
              onChanged: (v) {
                cfg.imgModel = v.trim();
                _save();
                setState(() {});
              },
            ),
          ] else ...[
            _lb('视频模型'),
            ModelComboField(
              controller: _vidModelCtrl,
              models: _modelsFor('vid'),
              hint: '视频模型 ID，点 ▾ 选择或手填',
              loading: _fetchingModels,
              onFetch: _fetchModels,
              onChanged: (v) {
                cfg.vidModel = v.trim();
                _save();
                setState(() {});
              },
            ),
          ],
          if (state.platform == ProviderId.gemini && state.task == TaskKind.image) ...[
            _lb('接口模式', '· ${state.geminiMode.hint}'),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final m in GeminiApiMode.values)
                  _chip(
                    label: m.label,
                    on: state.geminiMode == m,
                    onTap: () {
                      setState(() => state.geminiMode = m);
                      _save();
                    },
                  ),
              ],
            ),
            const SizedBox(height: 8),
            _lb(
              '官方工具',
              state.geminiWebSearch
                  ? '· 联网检索按次计费（\$14/1000 次，月赠 5000）'
                  : '· 提示词含链接时自动读取网页内容',
            ),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                _chip(
                  label: '🔍 联网搜索',
                  on: state.geminiWebSearch,
                  onTap: () {
                    setState(() => state.geminiWebSearch = !state.geminiWebSearch);
                    _save();
                  },
                ),
                _chip(
                  label: '🖼️ 图搜参考',
                  on: state.geminiImageSearch,
                  onTap: () {
                    setState(() => state.geminiImageSearch = !state.geminiImageSearch);
                    _save();
                  },
                ),
                if (GeminiTools.containsUrl(_promptCtrl.text))
                  _chip(
                    label: '🔗 读网页（已检测到 '
                        '${GeminiTools.countUrls(_promptCtrl.text)} 个链接）',
                    on: true,
                    disabled: true,
                    onTap: () {},
                  ),
              ],
            ),
            if (state.geminiWebSearch &&
                !GeminiTools.supportsWebSearch(
                    _imgModelCtrl.text.trim().isEmpty
                        ? state.curCfg.imgModel
                        : _imgModelCtrl.text.trim()))
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  '⚠️ 当前模型不支持搜索接地，开关不会生效（如 gemini-2.5-flash-image）',
                  style: TextStyle(
                    color: const Color(0xFFFFC46B).withValues(alpha: 0.9),
                    fontSize: 10.5,
                  ),
                ),
              ),
            if (state.geminiImageSearch &&
                !GeminiTools.supportsImageSearch(
                    _imgModelCtrl.text.trim().isEmpty
                        ? state.curCfg.imgModel
                        : _imgModelCtrl.text.trim()))
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  '⚠️ 图搜参考仅支持 gemini-nano-banana-3 / 2.1 / 3.1-flash-image，'
                  '当前模型不会生效',
                  style: TextStyle(
                    color: const Color(0xFFFFC46B).withValues(alpha: 0.9),
                    fontSize: 10.5,
                  ),
                ),
              ),
          ],
          _lb('提示词 Prompt', state.task == TaskKind.image ? '（支持添加最多 4 张参考图）' : '（参考图=首帧/尾帧）'),
          Stack(
            children: [
              TextField(
                controller: _promptCtrl,
                maxLines: 4,
                minLines: 3,
                style: const TextStyle(color: Colors.white, fontSize: 13.5, height: 1.45),
                decoration: glassInputDeco('描述你想要的画面 / 镜头动态…').copyWith(
                  contentPadding: const EdgeInsets.fromLTRB(12, 10, 48, 12),
                ),
                onChanged: (v) {
                  state.prompt = v;
                  _save();
                },
              ),
              Positioned(
                right: 6,
                bottom: 6,
                child: GlassButton(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  onTap: _pickRefs,
                  child: const Text('➕'),
                ),
              ),
            ],
          ),
          if (_refPaths.isNotEmpty) ...[
            const SizedBox(height: 8),
            SizedBox(
              height: 58,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _refPaths.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (_, i) => Stack(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Image.file(
                        File(_refPaths[i]),
                        width: 58,
                        height: 58,
                        fit: BoxFit.cover,
                        cacheWidth: 160,
                      ),
                    ),
                    Positioned(
                      top: 2,
                      right: 2,
                      child: GestureDetector(
                        onTap: () => setState(() => _refPaths.removeAt(i)),
                        child: Container(
                          width: 18,
                          height: 18,
                          decoration: const BoxDecoration(shape: BoxShape.circle, color: Colors.black87),
                          child: const Icon(Icons.close, size: 12, color: Colors.white),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          // 提示词框下方：当前平台对话模型 + 中英文开关 + 优化提示词按钮
          _lb(
            '提示词优化（当前平台对话模型）',
            state.task == TaskKind.image && _refPaths.isNotEmpty
                ? '· 已附参考图，仅限视觉模型（同步接口）'
                : (state.platform == ProviderId.gemini ? '· 强制同步接口' : ''),
          ),
          ModelComboField(
            controller: _chatModelCtrl,
            models: _modelsFor('chat'),
            hint: state.task == TaskKind.image && _refPaths.isNotEmpty
                ? '请选择支持视觉的对话模型'
                : '选择对话模型用于润色提示词',
            loading: _fetchingModels,
            onFetch: _fetchModels,
            onChanged: (v) {
              cfg.chatModel = v.trim();
              _save();
              setState(() {});
            },
          ),
          if (state.task == TaskKind.image &&
              _refPaths.isNotEmpty &&
              !ProviderService.supportsVisionChatModel(
                _chatModelCtrl.text,
                cache: state.modelCache[state.platform],
              )) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                const Expanded(
                  child: Text(
                    '⚠ 当前模型不支持视觉，带参考图优化时将被拦截',
                    style: TextStyle(color: Color(0xFFFF9DB0), fontSize: 11.5),
                  ),
                ),
                if (_modelsFor('chat').isNotEmpty)
                  TextButton(
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(0, 26),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: () {
                      final rec = _modelsFor('chat').first;
                      setState(() {
                        _chatModelCtrl.text = rec;
                        cfg.chatModel = rec;
                      });
                      _save();
                    },
                    child: const Text('切到视觉模型', style: TextStyle(fontSize: 11.5, color: Color(0xFF9FA8FF))),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 8),
          Row(
            children: [
              GlassSegment<PromptLang>(
                selected: state.optimizeLang,
                items: const [
                  (value: PromptLang.zh, label: '中文'),
                  (value: PromptLang.en, label: 'English'),
                ],
                onChanged: (l) {
                  setState(() => state.optimizeLang = l);
                  _save();
                },
              ),
              const SizedBox(width: 8),
              Expanded(
                child: GlassButton(
                  primary: true,
                  onTap: _optimizing ? null : _optimizePrompt,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (_optimizing) ...[
                        const SizedBox(
                          width: 13,
                          height: 13,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                        ),
                        const SizedBox(width: 6),
                        const Text('润色中…'),
                      ] else
                        const Text('✨ 优化提示词'),
                    ],
                  ),
                ),
              ),
              if (_prevPromptForUndo != null) ...[
                const SizedBox(width: 6),
                GlassButton(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  onTap: () {
                    setState(() {
                      _promptCtrl.text = _prevPromptForUndo!;
                      state.prompt = _prevPromptForUndo!;
                      _prevPromptForUndo = null;
                    });
                    _save();
                    _toast('已还原优化前的提示词');
                  },
                  child: const Text('↩ 还原'),
                ),
              ],
            ],
          ),
          _lb('画面比例'),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final r in ['', ...ProviderService.ratios.keys, 'custom'])
                _chip(
                  label: r.isEmpty ? '不设置' : (r == 'custom' ? '自定义' : r),
                  on: state.ratio == r,
                  onTap: () {
                    setState(() => state.ratio = r);
                    _save();
                  },
                ),
            ],
          ),
          if (state.ratio == 'custom') ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _customWCtrl,
                    keyboardType: TextInputType.number,
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                    decoration: glassInputDeco('宽 px（如 1344）'),
                    onChanged: (v) {
                      state.customW = v;
                      _save();
                    },
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _customHCtrl,
                    keyboardType: TextInputType.number,
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                    decoration: glassInputDeco('高 px（如 768）'),
                    onChanged: (v) {
                      state.customH = v;
                      _save();
                    },
                  ),
                ),
              ],
            ),
          ],
          _lb('分辨率', '· ${caps.note}'),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final r in (state.platform == ProviderId.gemini && state.task == TaskKind.image
                  ? ProviderService.geminiImgRes
                  : ProviderService.resList))
                _chip(
                  label: r.isEmpty ? '默认' : (r == 'custom' ? '自定义' : r),
                  on: resKeyVal == r,
                  disabled: !allowedRes.contains(r),
                  onTap: () {
                    if (!allowedRes.contains(r)) {
                      _toast('当前平台/模型不支持该档位：${caps.note}', isErr: true);
                      return;
                    }
                    setState(() {
                      if (state.task == TaskKind.image) {
                        state.imgRes = r;
                      } else {
                        state.vidRes = r;
                      }
                    });
                    _save();
                  },
                ),
            ],
          ),
          if (resKeyVal == 'custom') ...[
            const SizedBox(height: 8),
            TextField(
              controller: _customResCtrl,
              style: const TextStyle(color: Colors.white, fontSize: 13),
              decoration: glassInputDeco('自定义分辨率 宽x高（如 2048x1152）'),
              onChanged: (v) {
                state.customRes = v;
                _save();
              },
            ),
          ],
          if (state.task == TaskKind.image) ...[
            _lb('思考强度', '（渲染质量 / reasoning）'),
            GlassSegment<String>(
              selected: state.effort,
              wrap: false,
              items: const [
                (value: '', label: '不设置'),
                (value: 'low', label: '低'),
                (value: 'medium', label: '中'),
                (value: 'high', label: '高'),
              ],
              onChanged: (e) {
                setState(() => state.effort = e);
                _save();
              },
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                const Text('🫥 透明背景', style: TextStyle(color: Colors.white, fontSize: 13)),
                Switch(
                  value: state.transparent,
                  activeColor: const Color(0xFF5DD6A2),
                  onChanged: (v) {
                    setState(() => state.transparent = v);
                    _save();
                  },
                ),
                const Spacer(),
                const Text('🔢 数量 ', style: TextStyle(color: Colors.white, fontSize: 13)),
                DropdownButton<int>(
                  value: state.n,
                  dropdownColor: const Color(0xFF1F2348),
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  underline: const SizedBox.shrink(),
                  items: [1, 2, 3, 4].map((n) => DropdownMenuItem(value: n, child: Text('$n 张'))).toList(),
                  onChanged: (v) {
                    if (v == null) return;
                    setState(() => state.n = v);
                    _save();
                  },
                ),
              ],
            ),
          ] else ...[
            _lb('视频时长'),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final d in ['', '5', '8', '10', '15', '20', 'custom'])
                  _chip(
                    label: d.isEmpty ? '默认' : (d == 'custom' ? '自定义' : '${d}s'),
                    on: state.dur == d,
                    onTap: () {
                      setState(() => state.dur = d);
                      _save();
                    },
                  ),
              ],
            ),
            if (state.dur == 'custom') ...[
              const SizedBox(height: 8),
              TextField(
                controller: _customDurCtrl,
                keyboardType: TextInputType.number,
                style: const TextStyle(color: Colors.white, fontSize: 13),
                decoration: glassInputDeco('自定义秒数（如 8）'),
                onChanged: (v) {
                  state.customDur = v;
                  _save();
                },
              ),
            ],
          ],
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    _balanceText,
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                ),
                GlassButton(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  onTap: () => _refreshBalance(force: true),
                  child: const Text('↻ 刷新'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: GlassButton(
              primary: true,
              padding: const EdgeInsets.symmetric(vertical: 13),
              radius: 14,
              onTap: _busy ? null : _generate,
              child: Center(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_busy) ...[
                      const SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      ),
                      const SizedBox(width: 8),
                      const Text('生成中…', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                    ] else
                      const Text('✨ 生成', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                  ],
                ),
              ),
            ),
          ),
          if (_busy && state.task == TaskKind.video) ...[
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: GlassButton(
                danger: true,
                onTap: () {
                  _abortFlag = true;
                  _toast('正在中止轮询…');
                },
                child: const Center(child: Text('⏹ 中止轮询')),
              ),
            ),
          ],
          if (_statusText.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              _statusText,
              style: TextStyle(
                color: _statusErr ? const Color(0xFFFF9DB0) : Colors.white.withValues(alpha: 0.85),
                fontSize: 12,
                shadows: const [Shadow(color: Color(0x880A0C20), blurRadius: 4)],
              ),
            ),
            if (_vidProgress != null) ...[
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: _vidProgress,
                  minHeight: 5,
                  backgroundColor: Colors.white12,
                  color: const Color(0xFF8A93FF),
                ),
              ),
            ],
            if (_pendingJobs.isNotEmpty) ...[
              const SizedBox(height: 8),
              for (final j in _pendingJobs)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '⏳ ${j.count} 张 · ${j.model} · ${_dueLabel(j.dueAt)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.62),
                            fontSize: 11,
                          ),
                        ),
                      ),
                      TextButton(
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          minimumSize: const Size(0, 26),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: _batchJobBusy ? null : () => _collectOneJob(j),
                        child: Text(
                          _batchJobBusy ? '收取中…' : '现在收',
                          style: const TextStyle(fontSize: 11, color: Color(0xFF9FA8FF)),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _chip({
    required String label,
    required bool on,
    bool disabled = false,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Opacity(
        opacity: disabled ? 0.38 : 1.0,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            color: on
                ? const Color(0xFF8A93FF).withValues(alpha: 0.45)
                : Colors.white.withValues(alpha: 0.08),
            border: Border.all(
              color: on ? Colors.white.withValues(alpha: 0.65) : Colors.white.withValues(alpha: 0.22),
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: on ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildGalleryPanel(double blur, {required bool expand}) {
    final header = Row(
      children: [
        const Text(
          '作品区',
          style: TextStyle(
            color: Colors.white,
            fontSize: 15,
            fontWeight: FontWeight.w700,
            shadows: [Shadow(color: Color(0x770A0C20), blurRadius: 5)],
          ),
        ),
        const SizedBox(width: 8),
        Text('GALLERY', style: TextStyle(color: Colors.white.withValues(alpha: 0.50), fontSize: 11)),
        const Spacer(),
        if (_results.isNotEmpty)
          GlassButton(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            onTap: () => setState(() => _results.clear()),
            child: const Text('清空'),
          ),
      ],
    );

    final body = _results.isEmpty
        ? Padding(
            padding: const EdgeInsets.symmetric(vertical: 64),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('✨', style: TextStyle(fontSize: 34)),
                  const SizedBox(height: 8),
                  const Text('生成的图片和视频会在这里出现', style: TextStyle(color: Colors.white70, fontSize: 13.5)),
                  const SizedBox(height: 4),
                  Text(
                    '选平台 → 填 Key → 写/润色提示词 → 生成',
                    style: TextStyle(color: Colors.white.withValues(alpha: 0.5), fontSize: 11.5),
                  ),
                ],
              ),
            ),
          )
        : GridView.builder(
            shrinkWrap: !expand,
            physics: expand ? null : const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 300,
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
              childAspectRatio: 0.88,
            ),
            itemCount: _results.length,
            itemBuilder: (_, idx) {
              final rec = _results[idx];
              final f = File(rec.filePath);
              final exists = f.existsSync();
              final meta = '${rec.platform} · ${rec.model}${rec.costText}';
              return Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  color: Colors.black.withValues(alpha: 0.25),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.22)),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    Expanded(
                      child: GestureDetector(
                        onTap: () {
                          if (!exists) return;
                          showDialog(
                            context: context,
                            builder: (_) => rec.kind == TaskKind.image
                                ? ImageLightboxDialog(
                                    filePath: rec.filePath,
                                    title: meta,
                                    onSave: () async {
                                      final path = await _saveToAlbum(rec);
                                      _toast('✅ 已保存：$path');
                                    },
                                  )
                                : VideoPlayerDialog(
                                    filePath: rec.filePath,
                                    title: meta,
                                    onSave: () async {
                                      final path = await _saveToAlbum(rec);
                                      _toast('✅ 已保存：$path');
                                    },
                                  ),
                          );
                        },
                        child: Container(
                          width: double.infinity,
                          color: Colors.black26,
                          child: !exists
                              ? const Center(child: Icon(Icons.broken_image, color: Colors.white54))
                              : (rec.kind == TaskKind.image
                                  ? Image.file(f, fit: BoxFit.cover, cacheWidth: 640)
                                  : Stack(
                                      fit: StackFit.expand,
                                      children: [
                                        Container(color: const Color(0xFF1A1E44)),
                                        const Center(
                                          child: Column(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(Icons.play_circle_fill, color: Colors.white, size: 48),
                                              SizedBox(height: 6),
                                              Text('点击播放 MP4 视频', style: TextStyle(color: Colors.white70, fontSize: 12)),
                                            ],
                                          ),
                                        ),
                                      ],
                                    )),
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                      color: Colors.black.withValues(alpha: 0.42),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              meta,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Colors.white70, fontSize: 11),
                            ),
                          ),
                          const SizedBox(width: 6),
                          GlassButton(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            onTap: () async {
                              try {
                                final saved = await _saveToAlbum(rec);
                                _toast('✅ 已保存：$saved');
                              } catch (e) {
                                _toast('保存失败：$e', isErr: true);
                              }
                            },
                            child: const Text('⬇', style: TextStyle(fontSize: 12)),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            },
          );

    return GlassPanel(
      blur: blur,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          const SizedBox(height: 10),
          expand ? Expanded(child: body) : body,
        ],
      ),
    );
  }
}
