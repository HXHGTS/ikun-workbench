import 'dart:convert';
import 'grounding_sources.dart';

enum ProviderId {
  openrouter,
  cherryin,
  aihubmix,
  akile,
  astraFlow,
  openai,
  gemini;

  String get label => switch (this) {
        ProviderId.openrouter => 'OpenRouter',
        ProviderId.cherryin => 'CherryIN',
        ProviderId.aihubmix => 'AIHubMix',
        ProviderId.akile => 'AkileAI',
        ProviderId.astraFlow => 'AstraFlow',
        ProviderId.openai => 'OpenAI 官方',
        ProviderId.gemini => 'Gemini 官方',
      };

  static ProviderId? tryParse(String? raw) {
    if (raw == null) return null;
    for (final v in values) {
      if (v.name == raw) return v;
    }
    return null;
  }
}

/// Gemini 官方 API 根地址：Batch 提交与收图**强制**用它，
/// 不读取用户本地配置的 baseUrl（避免「任务交给反代、结果回官方查」的错配）。
const String kGeminiOfficialBase =
    'https://generativelanguage.googleapis.com/v1beta';

/// AstraFlow 官方统一、区域公网与 VPC 内网入口；内网入口仅同区域 VPC 可访问。
const kAstraFlowEndpoints = <String, String>{
  '中国大陆 · 统一': 'https://api.modelverse.cn/v1',
  '海外 · 统一': 'https://api.umodelverse.ai/v1',
  '乌兰察布 · 公网': 'https://api-cn-wlcb.modelverse.cn/v1',
  '上海二 · 公网': 'https://api-cn-sh2.modelverse.cn/v1',
  '洛杉矶 · 公网': 'https://api-us-ca.umodelverse.ai/v1',
  '新加坡 · 公网': 'https://api-sg.umodelverse.ai/v1',
  '法兰克福 · 公网': 'https://api-ge-fra.umodelverse.ai/v1',
  '乌兰察布 · VPC 内网': 'https://api-cn-wlcb-internal.modelverse.cn/v1',
  '上海二 · VPC 内网': 'https://api-cn-sh2-internal.modelverse.cn/v1',
  '洛杉矶 · VPC 内网': 'https://api-us-ca-internal.umodelverse.ai/v1',
  '新加坡 · VPC 内网': 'https://api-sg-internal.umodelverse.ai/v1',
  '法兰克福 · VPC 内网': 'https://api-ge-fra-internal.umodelverse.ai/v1',
};

enum TaskKind { image, video }

enum PromptLang {
  zh,
  en;

  String get label => this == PromptLang.zh ? '中文' : 'English';
}

enum ProxyMode {
  system,
  custom,
  none;

  String get label => switch (this) {
        ProxyMode.system => '系统代理',
        ProxyMode.custom => '自定义代理',
        ProxyMode.none => '不设置代理',
      };
}

/// Gemini 官方的请求模式：同步（自动选择接口）与 Batch 异步。
/// [interactions] 仅保留为内部值，不再作为独立选项在 UI 列出：
/// 选择「同步」时，支持的图像模型会自动使用 Interactions API。
enum GeminiApiMode {
  sync,
  interactions,
  batch;

  String get label => switch (this) {
        GeminiApiMode.sync => '实时',
        GeminiApiMode.interactions => 'Interactions',
        GeminiApiMode.batch => '队列',
      };

  String get hint => switch (this) {
        GeminiApiMode.sync => '按模型自动选择接口，请求完成后返回结果',
        GeminiApiMode.interactions => 'Interactions API（内部自动选择）',
        GeminiApiMode.batch => '任务进入队列，享 5 折，到点提醒打开 App 试收',
      };

  static GeminiApiMode tryParse(String? raw) {
    if (raw == GeminiApiMode.batch.name) return GeminiApiMode.batch;
    // Interactions 不再单独列出；旧存档归一到同步，
    // 由生图逻辑按模型能力自动决定是否使用 Interactions。
    return GeminiApiMode.sync;
  }
}

class WallpaperPreset {
  final String id;
  final String title;
  final String subtitle;
  final String landAsset;
  final String portAsset;

  const WallpaperPreset({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.landAsset,
    required this.portAsset,
  });
}

const kWallpaperPresets = <WallpaperPreset>[
  WallpaperPreset(
    id: 'preset1',
    title: '樱花黄昏教室',
    subtitle: '伊旦校服 · 猫耳笔记本',
    landAsset: 'assets/wallpapers/komi_1_land.webp',
    portAsset: 'assets/wallpapers/komi_1_port.webp',
  ),
  WallpaperPreset(
    id: 'preset2',
    title: '夏夜花火祭典',
    subtitle: '紫藤浴衣 · 黑猫巧克力',
    landAsset: 'assets/wallpapers/komi_2_land.webp',
    portAsset: 'assets/wallpapers/komi_2_port.webp',
  ),
  WallpaperPreset(
    id: 'preset3',
    title: '雨夜霓虹猫咖',
    subtitle: '常服开衫 · 琉璃氛围',
    landAsset: 'assets/wallpapers/komi_3_land.webp',
    portAsset: 'assets/wallpapers/komi_3_port.webp',
  ),
];

class ProviderConfig {
  String key;
  String baseUrl;
  String imgModel;
  String vidModel;
  String chatModel;

  ProviderConfig({
    required this.key,
    required this.baseUrl,
    required this.imgModel,
    required this.vidModel,
    required this.chatModel,
  });

  Map<String, dynamic> toJson({bool includeKey = true}) => {
        'key': includeKey ? key : '',
        'baseUrl': baseUrl,
        'imgModel': imgModel,
        'vidModel': vidModel,
        'chatModel': chatModel,
      };

  static ProviderConfig fromJson(
    Map<String, dynamic> j,
    ProviderConfig fallback,
  ) {
    return ProviderConfig(
      key: (j['key'] as String?) ?? fallback.key,
      baseUrl: ((j['baseUrl'] ?? j['base']) as String?)?.trim().isNotEmpty == true
          ? ((j['baseUrl'] ?? j['base']) as String).trim()
          : fallback.baseUrl,
      imgModel: (j['imgModel'] as String?) ?? fallback.imgModel,
      vidModel: (j['vidModel'] as String?) ?? fallback.vidModel,
      chatModel: (j['chatModel'] as String?) ?? fallback.chatModel,
    );
  }
}

class ModelCacheEntry {
  List<String> img;
  List<String> vid;
  List<String> chat;
  List<String> visionChat;

  ModelCacheEntry({
    List<String>? img,
    List<String>? vid,
    List<String>? chat,
    List<String>? visionChat,
  })  : img = img ?? [],
        vid = vid ?? [],
        chat = chat ?? [],
        visionChat = visionChat ?? [];

  Map<String, dynamic> toJson() => {
        'img': img,
        'vid': vid,
        'chat': chat,
        'visionChat': visionChat,
      };

  static ModelCacheEntry fromJson(Map<String, dynamic>? j) {
    if (j == null) return ModelCacheEntry();
    return ModelCacheEntry(
      img: (j['img'] as List?)?.map((e) => e.toString()).toList() ?? [],
      vid: (j['vid'] as List?)?.map((e) => e.toString()).toList() ?? [],
      chat: (j['chat'] as List?)?.map((e) => e.toString()).toList() ?? [],
      visionChat: (j['visionChat'] as List?)?.map((e) => e.toString()).toList() ?? [],
    );
  }
}

class ProxySettings {
  ProxyMode mode;
  String scheme; // http, https, socks5, socks5h
  String host;
  int port;
  String username;
  String password;

  ProxySettings({
    this.mode = ProxyMode.system,
    this.scheme = 'http',
    this.host = '127.0.0.1',
    this.port = 7890,
    this.username = '',
    this.password = '',
  });

  String get customUrl => host.trim().isEmpty ? '' : '$scheme://${host.trim()}:$port';

  Map<String, dynamic> toJson() => {
        'mode': mode.name,
        'scheme': scheme,
        'host': host,
        'port': port,
        'username': username,
        'password': password,
      };

  static ProxySettings fromJson(Map<String, dynamic>? j) {
    if (j == null) return ProxySettings();
    final modeStr = j['mode'] as String? ?? 'system';
    final mode = ProxyMode.values.firstWhere(
      (e) => e.name == modeStr,
      orElse: () => ProxyMode.system,
    );
    return ProxySettings(
      mode: mode,
      scheme: (j['scheme'] as String?) ?? 'http',
      host: (j['host'] as String?) ?? '127.0.0.1',
      port: (j['port'] as num?)?.toInt() ?? 7890,
      username: (j['username'] as String?) ?? '',
      password: (j['password'] as String?) ?? '',
    );
  }
}

class WallpaperSettings {
  String mode; // preset1 | preset2 | preset3 | custom
  String customPath;
  double dim; // 0.0 - 0.80
  double blur; // 0.0 - 28.0

  WallpaperSettings({
    this.mode = 'preset3',
    this.customPath = '',
    this.dim = 0.20,
    this.blur = 0.0,
  });

  Map<String, dynamic> toJson() => {
        'mode': mode,
        'customPath': customPath,
        'dim': dim,
        'blur': blur,
      };

  static WallpaperSettings fromJson(Map<String, dynamic>? j) {
    if (j == null) return WallpaperSettings();
    return WallpaperSettings(
      mode: (j['mode'] as String?) ?? 'preset3',
      customPath: (j['customPath'] as String?) ?? '',
      dim: ((j['dim'] as num?)?.toDouble() ?? 0.20).clamp(0.0, 0.80),
      blur: ((j['blur'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 28.0),
    );
  }
}

class WorkbenchState {
  ProviderId platform;
  TaskKind task;
  String ratio;
  String customW;
  String customH;
  String imgRes;
  String vidRes;
  String customRes;
  String effort;
  bool transparent;
  int n;
  String dur;
  String customDur;
  String prompt;
  PromptLang optimizeLang;
  bool notifEnabled;
  String notifPriority;
  GeminiApiMode geminiMode;
  double batchReminderHours;

  /// Gemini 官方提示词优化「Google 搜索接地」开关：开启后优化模型可联网检索。
  /// 官方对 Gemini 3+ 按**每次搜索查询**计费（$14/1000 次，月赠 5000 次，
  /// 另有 1500 请求/天限制），因此默认关闭，由用户显式开启。
  bool geminiWebSearch;

  /// Grounding with Google Image Search 开关（Preview）。
  /// 让模型检索真实网络图片作为视觉参考，仅部分图像模型支持，默认关闭。
  bool geminiImageSearch;
  Map<ProviderId, ProviderConfig> platforms;
  Map<ProviderId, ModelCacheEntry> modelCache;
  ProxySettings proxy;
  WallpaperSettings wallpaper;

  WorkbenchState({
    this.platform = ProviderId.openrouter,
    this.task = TaskKind.image,
    this.ratio = '',
    this.customW = '',
    this.customH = '',
    this.imgRes = '',
    this.vidRes = '',
    this.customRes = '',
    this.effort = '',
    this.transparent = false,
    this.n = 1,
    this.dur = '',
    this.customDur = '',
    this.prompt = '',
    this.optimizeLang = PromptLang.zh,
    this.notifEnabled = true,
    this.notifPriority = 'default',
    this.geminiMode = GeminiApiMode.sync,
    this.batchReminderHours = 24.0,
    this.geminiWebSearch = false,
    this.geminiImageSearch = false,
    Map<ProviderId, ProviderConfig>? platforms,
    Map<ProviderId, ModelCacheEntry>? modelCache,
    ProxySettings? proxy,
    WallpaperSettings? wallpaper,
  })  : platforms = platforms ?? defaultProviders(),
        modelCache = modelCache ?? {},
        proxy = proxy ?? ProxySettings(),
        wallpaper = wallpaper ?? WallpaperSettings();

  static Map<ProviderId, ProviderConfig> defaultProviders() => {
        ProviderId.openrouter: ProviderConfig(
          key: '',
          baseUrl: 'https://openrouter.ai/api/v1',
          imgModel: 'openai/gpt-image-2.5-flare',
          vidModel: 'google/veo-3.1-fast',
          chatModel: 'google/gemini-2.5-flash',
        ),
        ProviderId.cherryin: ProviderConfig(
          key: '',
          baseUrl: 'https://open.cherryin.net/v1',
          imgModel: 'openai/gpt-image-2.5-flare',
          vidModel: '',
          chatModel: 'openai/gpt-4o-mini',
        ),
        ProviderId.aihubmix: ProviderConfig(
          key: '',
          baseUrl: 'https://api.inferera.com/v1',
          imgModel: 'gemini-2.5-flash-image',
          vidModel: 'wan2.6-t2v',
          chatModel: 'gpt-4o-mini',
        ),
        ProviderId.akile: ProviderConfig(
          key: '',
          baseUrl: 'https://ai.akile.ai/v1',
          imgModel: 'gpt-image-2.5-flare',
          vidModel: '',
          chatModel: 'gpt-4o-mini',
        ),
        ProviderId.astraFlow: ProviderConfig(
          key: '',
          baseUrl: 'https://api.modelverse.cn/v1',
          imgModel: 'gemini-3.1-flash-image',
          vidModel: '',
          chatModel: '',
        ),
        ProviderId.openai: ProviderConfig(
          key: '',
          baseUrl: 'https://api.openai.com/v1',
          imgModel: 'gpt-image-2.6-flare',
          vidModel: '',
          chatModel: 'gpt-6.1-terra',
        ),
        ProviderId.gemini: ProviderConfig(
          key: '',
          baseUrl: kGeminiOfficialBase,
          imgModel: 'gemini-nano-banana-2.1',
          vidModel: 'gemini-omni-1.2-flash',
          chatModel: 'gemini-3.8-flash',
        ),
      };

  ProviderConfig get curCfg => platforms[platform]!;

  String toJsonString({bool includeKeys = true}) {
    final pMap = <String, dynamic>{};
    for (final e in platforms.entries) {
      pMap[e.key.name] = e.value.toJson(includeKey: includeKeys);
    }
    final cMap = <String, dynamic>{};
    for (final e in modelCache.entries) {
      cMap[e.key.name] = e.value.toJson();
    }
    return jsonEncode({
      'v': 2,
      'platform': platform.name,
      'task': task.name,
      'ratio': ratio,
      'customW': customW,
      'customH': customH,
      'imgRes': imgRes,
      'vidRes': vidRes,
      'customRes': customRes,
      'effort': effort,
      'transparent': transparent,
      'n': n,
      'dur': dur,
      'customDur': customDur,
      'prompt': prompt,
      'optimizeLang': optimizeLang.name,
      'notifEnabled': notifEnabled,
      'notifPriority': notifPriority,
      'geminiMode': geminiMode.name,
      'batchReminderHours': batchReminderHours,
      'geminiWebSearch': geminiWebSearch,
      'geminiImageSearch': geminiImageSearch,
      'platforms': pMap,
      'modelCache': cMap,
      'proxy': proxy.toJson(),
      'wallpaper': wallpaper.toJson(),
    });
  }

  static const _baseMigrate = {
    'https://open.cherryin.cc/v1': 'https://open.cherryin.net/v1',
    'https://aihubmix.com/v1': 'https://api.inferera.com/v1',
  };

  static WorkbenchState fromJsonMap(Map<String, dynamic> d) {
    final defs = defaultProviders();
    final rawPlatforms = d['platforms'] as Map<String, dynamic>? ?? {};
    for (final id in ProviderId.values) {
      final pj = rawPlatforms[id.name] as Map<String, dynamic>?;
      if (pj != null) {
        final cfg = ProviderConfig.fromJson(pj, defs[id]!);
        final migrated = _baseMigrate[cfg.baseUrl];
        if (migrated != null) cfg.baseUrl = migrated;
        defs[id] = cfg;
      }
    }
    final rawCache = d['modelCache'] as Map<String, dynamic>? ?? {};
    final cache = <ProviderId, ModelCacheEntry>{};
    for (final id in ProviderId.values) {
      final cj = rawCache[id.name] as Map<String, dynamic>?;
      if (cj != null) cache[id] = ModelCacheEntry.fromJson(cj);
    }

    // 兼容旧版随想：回退到 openrouter
    final parsedPlatform = ProviderId.tryParse(d['platform'] as String?) ?? ProviderId.openrouter;
    final parsedTask = (d['task'] == 'video') ? TaskKind.video : TaskKind.image;
    final parsedLang = (d['optimizeLang'] == 'en') ? PromptLang.en : PromptLang.zh;

    return WorkbenchState(
      platform: parsedPlatform,
      task: parsedTask,
      ratio: (d['ratio'] as String?) ?? '',
      customW: (d['customW'] as String?) ?? '',
      customH: (d['customH'] as String?) ?? '',
      imgRes: (d['imgRes'] as String?) ?? '',
      vidRes: (d['vidRes'] as String?) ?? '',
      customRes: (d['customRes'] as String?) ?? '',
      effort: (d['effort'] as String?) ?? '',
      transparent: d['transparent'] == true,
      n: ((d['n'] as num?)?.toInt() ?? 1).clamp(1, 4),
      dur: (d['dur'] as String?) ?? '',
      customDur: (d['customDur'] as String?) ?? '',
      prompt: (d['prompt'] as String?) ?? '',
      optimizeLang: parsedLang,
      notifEnabled: d['notifEnabled'] != false,
      notifPriority: (d['notifPriority'] as String?) ?? 'default',
      geminiMode: GeminiApiMode.tryParse(d['geminiMode'] as String?),
      batchReminderHours: sanitizeBatchHours(d['batchReminderHours'] as num?),
      geminiWebSearch: d['geminiWebSearch'] == true,
      geminiImageSearch: d['geminiImageSearch'] == true,
      platforms: defs,
      modelCache: cache,
      proxy: ProxySettings.fromJson(d['proxy'] as Map<String, dynamic>?),
      wallpaper: WallpaperSettings.fromJson(d['wallpaper'] as Map<String, dynamic>?),
    );
  }
}

/// 把提醒间隔规范化到 0.5h ~ 72h（步进 0.5h）。
double sanitizeBatchHours(num? raw) {
  if (raw == null || raw.isNaN || raw.isInfinite) return 24.0;
  final stepped = (raw * 2).round() / 2.0;
  return stepped.clamp(0.5, 72.0);
}

/// 格式化小时显示（如 0.5 / 2 / 24）。
String formatBatchHours(double h) {
  final v = sanitizeBatchHours(h);
  return (v - v.roundToDouble()).abs() < 0.01 ? v.round().toString() : v.toStringAsFixed(1);
}

/// Batch 任务：只记录、不轮询，到期由定时任务发提醒。
class BatchJob {
  final int? id;
  final String jobName;
  final String platform;
  final String model;
  final String prompt;
  final int count;
  final int createdAt;
  final int intervalMs;
  int dueAt;
  String state; // pending | done | failed
  String error; // 最近一次失败原因（网络失败也会记，任务仍 pending）

  BatchJob({
    this.id,
    required this.jobName,
    required this.platform,
    required this.model,
    required this.prompt,
    required this.count,
    required this.createdAt,
    this.intervalMs = 24 * 60 * 60 * 1000,
    required this.dueAt,
    this.state = 'pending',
    this.error = '',
  });

  Map<String, Object?> toDbMap() => {
        if (id != null) 'id': id,
        'job_name': jobName,
        'platform': platform,
        'model': model,
        'prompt': prompt,
        'count': count,
        'created_at': createdAt,
        'interval_ms': intervalMs,
        'due_at': dueAt,
        'state': state,
        'error': error,
      };

  static BatchJob fromDbMap(Map<String, Object?> m) => BatchJob(
        id: m['id'] as int?,
        jobName: m['job_name'] as String? ?? '',
        platform: m['platform'] as String? ?? '',
        model: m['model'] as String? ?? '',
        prompt: m['prompt'] as String? ?? '',
        count: (m['count'] as int?) ?? 1,
        createdAt: (m['created_at'] as int?) ?? 0,
        intervalMs: (m['interval_ms'] as int?) ?? (24 * 60 * 60 * 1000),
        dueAt: (m['due_at'] as int?) ?? 0,
        state: m['state'] as String? ?? 'pending',
        error: m['error'] as String? ?? '',
      );
}

/// Batch 提交成功后抛出，交给界面落库 + 排定时任务；不当作失败处理。
class BatchQueuedException implements Exception {
  final String jobName;
  final int count;
  final String model;

  BatchQueuedException({
    required this.jobName,
    required this.count,
    required this.model,
  });

  @override
  String toString() => '已提交 Batch 任务 $jobName（$count 张），将在设定时间提醒你来试收';
}

class MediaResult {
  final TaskKind kind;
  final String platform;
  final String model;
  final String prompt;
  final String filePath;
  final String mime;
  final String costText;
  final int createdAt;

  /// 图搜接地来源（仅 Gemini 官方生图且开启图搜时可能非空）。
  /// 每条的 clickableUri 必须指向包含源图的网页，供 UI 做署名与直达。
  final List<GroundingSource> sources;

  const MediaResult({
    required this.kind,
    required this.platform,
    required this.model,
    required this.prompt,
    required this.filePath,
    required this.mime,
    required this.costText,
    required this.createdAt,
    this.sources = const [],
  });
}

class HistoryRecord {
  final int? id;
  final TaskKind kind;
  final String platform;
  final String model;
  final String prompt;
  final String filePath;
  final String mime;
  final String costText;
  final int createdAt;

  const HistoryRecord({
    this.id,
    required this.kind,
    required this.platform,
    required this.model,
    required this.prompt,
    required this.filePath,
    required this.mime,
    required this.costText,
    required this.createdAt,
  });

  Map<String, Object?> toDbMap() => {
        if (id != null) 'id': id,
        'kind': kind.name,
        'platform': platform,
        'model': model,
        'prompt': prompt,
        'file_path': filePath,
        'mime': mime,
        'cost_text': costText,
        'created_at': createdAt,
      };

  static HistoryRecord fromDbMap(Map<String, Object?> m) => HistoryRecord(
        id: m['id'] as int?,
        kind: (m['kind'] == 'video') ? TaskKind.video : TaskKind.image,
        platform: (m['platform'] as String?) ?? '',
        model: (m['model'] as String?) ?? '',
        prompt: (m['prompt'] as String?) ?? '',
        filePath: (m['file_path'] as String?) ?? '',
        mime: (m['mime'] as String?) ?? 'image/png',
        costText: (m['cost_text'] as String?) ?? '',
        createdAt: (m['created_at'] as int?) ?? 0,
      );

  MediaResult toMediaResult() => MediaResult(
        kind: kind,
        platform: platform,
        model: model,
        prompt: prompt,
        filePath: filePath,
        mime: mime,
        costText: costText,
        createdAt: createdAt,
      );
}
