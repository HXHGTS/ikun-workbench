import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import '../core/batch_response.dart';
import '../core/gemini_tools.dart';
import '../core/grounding_sources.dart';
import '../core/models.dart';
import '../core/prompt_optimizer.dart';
import '../core/openai_responses.dart';
import '../core/rust_bridge.dart';
import '../core/storage.dart';
import 'astraflow_wan.dart';
import 'astraflow_midjourney.dart';
import 'astraflow_extra.dart';

class GenImageParams {
  final String model;
  final String prompt;
  final List<String> refPaths;
  final String ratio;
  final List<int>? wh;
  final String res;
  final String effort;
  final bool transparent;
  final int n;
  final GeminiApiMode apiMode;

  /// 是否允许模型联网检索（Google 搜索接地）。按次计费，默认关。
  final bool webSearch;

  /// 是否挂 url_context（prompt 含链接时才为 true）。
  final bool urlContext;

  /// 是否启用图片搜索接地（仅部分 Preview 模型支持）。
  final bool imageSearch;

  const GenImageParams({
    required this.model,
    required this.prompt,
    required this.refPaths,
    required this.ratio,
    this.wh,
    required this.res,
    required this.effort,
    required this.transparent,
    required this.n,
    this.apiMode = GeminiApiMode.sync,
    this.webSearch = false,
    this.urlContext = false,
    this.imageSearch = false,
  });
}

class GenVideoParams {
  final String model;
  final String prompt;
  final List<String> refPaths;
  final String ratio;
  final List<int>? wh;
  final String res;
  final String dur;

  const GenVideoParams({
    required this.model,
    required this.prompt,
    required this.refPaths,
    required this.ratio,
    this.wh,
    required this.res,
    required this.dur,
  });
}

class VideoJob {
  final String id;
  final String pollUrl;
  final String mode; // "openrouter" | "sora" | "gemini_interactions" | "gemini_veo"
  final String? inlineVideoB64;
  final String? immediateUrl;
  final String? immediateCost;

  const VideoJob({
    required this.id,
    required this.pollUrl,
    required this.mode,
    this.inlineVideoB64,
    this.immediateUrl,
    this.immediateCost,
  });
}

class VideoPollResult {
  final String status; // pending | completed | failed | cancelled
  final String? url;
  final String? inlineB64;
  final String? error;
  final String costText;

  const VideoPollResult({
    required this.status,
    this.url,
    this.inlineB64,
    this.error,
    this.costText = '',
  });
}

class ResCapabilities {
  final List<String> modes;
  final String note;
  const ResCapabilities(this.modes, this.note);
}

class ProviderService {
  static const Map<String, List<int>> ratios = {
    '1:1': [1024, 1024],
    '3:2': [1216, 832],
    '2:3': [832, 1216],
    '4:3': [1152, 864],
    '3:4': [864, 1152],
    '16:9': [1344, 768],
    '9:16': [768, 1344],
    '21:9': [1536, 640],
  };

  static const Map<String, List<int>> vidSizes = {
    '16:9': [1280, 720],
    '9:16': [720, 1280],
    '1:1': [1024, 1024],
  };

  static const resList = ['', '720p', '1080p', '2K', '4K', '8K', 'custom'];
  static const orVidRes = ['720p', '1080p', '4K'];
  static const geminiImgRes = ['', '512', '1K', '2K', '4K', '8K'];
  static const geminiVidRes = ['', '360p', '720p', '1080p', '4k'];

  static const _resPx = {
    '720p': 1280,
    '1080p': 1920,
    '2K': 2560,
    '4K': 3840,
    '8K': 7680,
  };

  static const _resStd = {
    '720p': [1280, 720],
    '1080p': [1920, 1080],
    '2K': [2560, 1440],
    '4K': [3840, 2160],
    '8K': [7680, 4320],
  };

  static List<String> defaultImgModels(ProviderId id) => switch (id) {
        ProviderId.openrouter => [
            'openai/gpt-image-2.5-flare',
            'openai/gpt-image-2',
            'openai/gpt-image-1.5',
            'google/gemini-2.5-flash-image',
          ],
        ProviderId.cherryin => [
            'openai/gpt-image-2.5-flare',
            'openai/gpt-image-2',
            'google/gemini-2.5-flash-image',
            'google/gemini-3-pro-image-preview',
            'bytedance/seedream-4.5',
            'qwen/qwen-image',
          ],
        ProviderId.aihubmix => [
            'gemini-3.1-flash-image',
            'gemini-3-pro-image',
            'gemini-2.5-flash-image',
            'gemini-3.1-flash-lite-image',
          ],
        ProviderId.astraFlow => [
            'gemini-nano-banana-3',
            'gemini-nano-banana-2.1',
            'gemini-3.1-flash-image',
            'gemini-3-pro-image',
            'gemini-2.5-flash-image',
            'gpt-image-2.6-flare',
            'gpt-image-2.6-sunburst',
            'gpt-image-2.5-flare',
            'gpt-image-2.5-sunburst',
            'gpt-image-2',
            'gpt-image-1.5',
            'gpt-image-1-mini',
            'flux-2-pro',
            'flux-pro-1.1',
            'qwen-image-3.0',
            'qwen-image-3.0-pro',
            'wan2.7-image',
            'wan2.7-image-pro',
            'midjourney-fast-imagine',
            'grok-imagine-image',
            'grok-imagine-image-quality',
            'minimax-h3-image',
            'flux-kontext-pro',
            'doubao-seedream-5-5-261028',
            'doubao-seedream-5-0-pro-260628',
          ],
        ProviderId.akile => [
            'gpt-image-2.5-flare',
            'gpt-image-2',
            'gpt-image-2.5-sunburst',
          ],
        ProviderId.openai => ['gpt-image-2.6-flare', 'gpt-image-2.6-sunburst', 'gpt-image-2.5-flare', 'gpt-image-2.5-sunburst'],
        ProviderId.gemini => [
            'gemini-nano-banana-2.1',
            'gemini-3-pro-image',
            'gemini-3.1-flash-lite-image',
            'gemini-2.5-flash-image',
          ],
      };

  static List<String> defaultVidModels(ProviderId id) => switch (id) {
        ProviderId.openrouter => [
            'google/veo-3.1-fast',
            'bytedance/seedance-2.5-fast',
          ],
        ProviderId.aihubmix => [
            'wan2.6-t2v',
            'veo-3.1-fast-generate-preview',
            'sora-2',
            'kling-v2-6',
            'doubao-seedance-2-0-260128',
          ],
        ProviderId.gemini => [
            'gemini-omni-1.2-flash',
            'gemini-omni-1.1-flash',
          ],
        _ => [],
      };

  static List<String> defaultChatModels(ProviderId id) => switch (id) {
        ProviderId.openrouter => [
            'google/gemini-2.5-flash',
            'openai/gpt-4o-mini',
            'deepseek/deepseek-chat',
            'anthropic/claude-sonnet-4',
          ],
        ProviderId.cherryin => [
            'openai/gpt-4o-mini',
            'google/gemini-2.5-flash',
            'deepseek/deepseek-chat',
          ],
        ProviderId.aihubmix => [
            'gpt-4o-mini',
            'gemini-2.5-flash',
            'deepseek-chat',
          ],
        ProviderId.astraFlow => [],
        ProviderId.akile => [
            'gpt-4o-mini',
            'gpt-4.1-mini',
            'deepseek-chat',
          ],
        ProviderId.openai => ['gpt-6.1-terra', 'gpt-6-luna', 'gpt-6.2-sol'],
        ProviderId.gemini => [
            'gemini-3.8-flash',
            'gemini-3.6-flash',
            'gemini-3.5-flash-lite',
            'gemini-3.1-pro-preview',
            'gemini-2.5-flash',
          ],
      };

  static bool supportsVideo(ProviderId id) =>
      id == ProviderId.openrouter || id == ProviderId.aihubmix || id == ProviderId.gemini;

  static String? videoNote(ProviderId id) => switch (id) {
        ProviderId.cherryin => 'CherryIN 暂未提供统一视频端点，视频请用 OpenRouter / AIHubMix / Gemini 官方',
        ProviderId.akile => 'AkileAI 平台不提供视频模型，视频请用 OpenRouter / AIHubMix / Gemini 官方',
        ProviderId.openai => 'OpenAI 官方视频接口已关闭，请使用其他平台的视频节点',
        _ => null,
      };

  static bool supportsBalance(ProviderId id) =>
      id != ProviderId.akile &&
      id != ProviderId.gemini &&
      id != ProviderId.openai &&
      id != ProviderId.astraFlow;

  static ResCapabilities resCaps(ProviderId id, TaskKind task, String model) {
    final m = model.toLowerCase();
    if (task == TaskKind.video) {
      if (!supportsVideo(id)) {
        return ResCapabilities(const [''], '${id.label} 无视频生成');
      }
      if (id == ProviderId.openrouter) {
        return const ResCapabilities(
          ['', '720p', '1080p', '4K'],
          'OpenRouter 支持 720p / 1080p / 4K（resolution 参数）',
        );
      }
      if (id == ProviderId.gemini) {
        return const ResCapabilities(
          geminiVidRes,
          'Gemini Omni Flash 支持 360p / 720p / 1080p / 4k；Veo 支持 720p / 1080p / 4k（1080p/4k 限 8 秒）',
        );
      }
      return const ResCapabilities(resList, '以 宽x高 提交，超档位由上游校验');
    }

    switch (id) {
      case ProviderId.openrouter:
        return const ResCapabilities([''], 'OpenRouter 图像端点像素由比例决定，无分辨率参数');
      case ProviderId.gemini:
        if (m.contains('2.5-flash-image')) {
          return const ResCapabilities([''], 'gemini-2.5-flash-image 仅支持默认 1K 档位');
        }
        if (m.contains('flash-lite-image')) {
          return const ResCapabilities(['', '1K'], 'Gemini 3.1 Flash Lite Image 仅支持 1K');
        }
        if (m.contains('nano-banana-3')) {
          return const ResCapabilities(
            ['', '1K', '2K', '4K', '8K'],
            'Nano Banana 3 支持 1K / 2K / 4K / 8K（官方 imageSize）',
          );
        }
        if (m.contains('nano-banana-2.1') || m.contains('3-pro-image')) {
          return const ResCapabilities(
            ['', '1K', '2K', '4K'],
            '支持 1K / 2K / 4K（官方 imageSize）',
          );
        }
        if (m.contains('3.1-flash-image')) {
          return const ResCapabilities(
            ['', '512', '1K', '2K', '4K'],
            '支持 512 / 1K / 2K / 4K（Gemini 官方 imageSize）',
          );
        }
        return const ResCapabilities(
          ['', '1K', '2K', '4K'],
          '支持 1K / 2K / 4K（Gemini 官方 imageSize）',
        );
      case ProviderId.openai:
        return const ResCapabilities(['', '720p', '1080p', '2K', '4K', 'custom'], 'GPT Image 2.5/2.6：宽高需为16的倍数，像素和边长须满足官方限制');
      case ProviderId.astraFlow:
        if (astraImageProtocol(model) == 'gemini') {
          if (m.contains('2.5-flash-image')) return const ResCapabilities([''], '该模型使用默认尺寸');
          if (m == 'gemini-nano-banana-3') return const ResCapabilities(['', '1K', '2K', '4K', '8K'], 'Nano Banana 3 imageSize 档位');
          if (m.contains('3.1-flash-image')) return const ResCapabilities(['', '512', '1K', '2K', '4K'], 'Gemini 3.1 Flash Image imageSize 档位');
          return const ResCapabilities(['', '1K', '2K', '4K'], 'Gemini imageSize 档位');
        }
        return const ResCapabilities(resList, '尺寸由模型协议决定');
      case ProviderId.akile:
        return const ResCapabilities(resList, 'gpt-image 系：尺寸自动归一到官方档（1024/1536）');
      case ProviderId.cherryin:
        return const ResCapabilities(resList, 'gpt-image 系自动归档；qwen/seedream/wan 系按像素提交');
      case ProviderId.aihubmix:
        if (RegExp(r'gpt-image|dall-e|gemini').hasMatch(m)) {
          return const ResCapabilities([''], '该模型不支持分辨率参数（固定尺寸档）');
        }
        return const ResCapabilities(['', '720p', '1080p', '2K', '4K'], '720P/1080P 按 1K 档提交，上限 4K');
    }
  }

  static List<int>? calcResPixels(String res, double ratioFloat) {
    final base = _resPx[res];
    if (base == null) return null;
    double w, h;
    if (ratioFloat >= 1) {
      w = base.toDouble();
      h = base / ratioFloat;
    } else {
      h = base.toDouble();
      w = base * ratioFloat;
    }
    return [
      math.max(256, (w / 32).round() * 32),
      math.max(256, (h / 32).round() * 32),
    ];
  }

  static List<int>? calcVideoWH(String res, double ratioFloat) {
    final std = _resStd[res];
    if (std == null) return null;
    if ((ratioFloat - 16 / 9).abs() < 0.02) return std;
    double w, h;
    if (ratioFloat >= 1) {
      w = std[0].toDouble();
      h = std[0] / ratioFloat;
    } else {
      h = std[1].toDouble();
      w = std[1] * ratioFloat;
    }
    return [w.round(), h.round()];
  }

  /// Build the synchronous AstraFlow Qwen/Seedream request after reading references.
  static Map<String, dynamic> astraQwenSeedreamBody(GenImageParams p, List<String> refs) {
    final protocol = astraImageProtocol(p.model);
    if (protocol != 'qwen' && protocol != 'seedream') throw Exception('不支持的图片模型');
    final qwen = protocol == 'qwen';
    if (refs.length > (qwen ? 3 : 10)) throw Exception('参考图数量超过模型上限');
    if (qwen && p.transparent) throw Exception('Qwen Image 3.0 不支持透明背景选项');
    if (!qwen && p.transparent && p.model.toLowerCase().contains('5-0-pro') && refs.length != 1) {
      throw Exception('Seedream 5.0 Pro 透明背景需要一张带透明通道的参考图');
    }
    if (p.effort.isNotEmpty) throw Exception('该模型不支持质量选项');
    final wh = p.wh ?? (p.ratio.isNotEmpty && p.ratio != 'custom' ? ratios[p.ratio] : null);
    if (wh == null && (p.ratio.isNotEmpty || p.res == 'custom')) throw Exception('图片比例或自定义尺寸无效');
    if (p.res.isNotEmpty && p.res != 'custom' && p.wh == null) {
      throw Exception('所选分辨率未转换为像素尺寸');
    }
    final body = <String, dynamic>{'model': p.model, 'prompt': p.prompt};
    if (refs.isNotEmpty) body[qwen ? 'images' : 'image'] = refs.length == 1 && !qwen ? refs.first : refs;
    if (wh != null) {
      if (wh.length < 2 || wh[0] <= 0 || wh[1] <= 0) throw Exception('图片尺寸无效');
      final w = wh[0], h = wh[1], area = wh[0] * wh[1];
      if (qwen && (area < 512 * 512 || area > 2048 * 2048 || w > 8 * h || h > 8 * w)) {
        throw Exception('Qwen 图片尺寸超出支持范围');
      }
      if (!qwen && (area < 921600 || area > 4642220 || w > 16 * h || h > 16 * w)) {
        throw Exception('Seedream 图片尺寸超出支持范围');
      }
      body['size'] = qwen ? '$w*$h' : '${w}x$h';
    }
    if (!qwen && p.transparent) {
      body['background'] = 'transparent';
      body['output_format'] = 'png';
    }
    return body;
  }

  static String? _sizeFor(String model, List<int>? wh) {
    if (wh == null || wh.length < 2) return null;
    final w = wh[0], h = wh[1];
    if (w <= 0 || h <= 0) return null;
    final m = model.toLowerCase();
    final r = w / h;
    if (m.contains('gpt-image') || m.contains('flare')) {
      return (r - 1).abs() < 0.16 ? '1024x1024' : (r > 1 ? '1536x1024' : '1024x1536');
    }
    if (m.contains('dall-e')) {
      if (r > 1.15) return '1792x1024';
      if (r < 0.87) return '1024x1792';
      return '1024x1024';
    }
    return '${w}x$h';
  }

  static String _cleanBase(String base) => base.trim().replaceAll(RegExp(r'/+$'), '');

  static void _validateAstraBase(ProviderId id, String base) {
    if (id != ProviderId.astraFlow) return;
    final uri = Uri.tryParse(base.trim());
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty || uri.userInfo.isNotEmpty || uri.hasQuery || uri.hasFragment) {
      throw Exception('AstraFlow 接口地址必须是有效的 HTTPS 地址，且不能包含查询参数或片段');
    }
  }

  /// Only route model IDs whose AstraFlow image protocol is known.
  static String? astraImageProtocol(String model) {
    final m = model.trim().toLowerCase();
    if (RegExp(r'^gpt-image-(1|1-mini|1\.5|2|2\.5-flare|2\.5-sunburst|2\.6-flare|2\.6-sunburst)$').hasMatch(m)) return 'openai';
    if (RegExp(r'^gemini-(2\.5-flash-image|3-pro-image(-preview)?|3\.1-flash-image(-preview)?|nano-banana-2\.1|nano-banana-3)$').hasMatch(m)) return 'gemini';
    if (m == 'flux-2-pro' || m == 'flux-pro-1.1') return 'flux';
    if (m == 'qwen-image-3.0' || m == 'qwen-image-3.0-pro') return 'qwen';
    if (m == 'wan2.7-image' || m == 'wan2.7-image-pro') return 'wan';
    if (m == astraMidjourneyImagine) return 'midjourney';
    if (astraFlowExtraImageModels.contains(m)) return 'extra';
    if (m == 'doubao-seedream-5-5-261028' || m == 'doubao-seedream-5-0-pro-260628') return 'seedream';
    return null;
  }

  static String astraGeminiBase(String base) {
    final clean = _cleanBase(base);
    if (clean.endsWith('/v1beta')) return clean;
    if (clean.endsWith('/v1')) return '${clean.substring(0, clean.length - 3)}/v1beta';
    throw Exception('AstraFlow Base URL 必须以 /v1 或 /v1beta 结尾');
  }

  static Map<String, String> _authHeaders(ProviderId id, String key, {bool jsonBody = false}) {
    final h = <String, String>{};
    if (id == ProviderId.gemini) {
      if (key.isNotEmpty) h['x-goog-api-key'] = key;
    } else {
      if (key.isNotEmpty) h['Authorization'] = 'Bearer $key';
      h['X-Title'] = 'Komi-Workbench';
    }
    if (jsonBody) h['Content-Type'] = 'application/json';
    return h;
  }

  static String _fmtErr(RustHttpResponse r) {
    if (r.error != null && r.error!.isNotEmpty) return r.error!;
    final b = r.jsonBody;
    if (b is Map) {
      final err = b['error'];
      if (err is Map && err['message'] != null) {
        return 'HTTP ${r.status}: ${err['message']}';
      }
      if (err is String && err.isNotEmpty) {
        return 'HTTP ${r.status}: $err';
      }
      if (b['errors'] is List && (b['errors'] as List).isNotEmpty) {
        final first = (b['errors'] as List).first;
        if (first is Map && first['message'] != null) {
          return 'HTTP ${r.status}: ${first['message']}';
        }
        return 'HTTP ${r.status}: ${jsonEncode(first)}';
      }
      if (b['message'] != null) return 'HTTP ${r.status}: ${b['message']}';
      return 'HTTP ${r.status}: ${jsonEncode(b).substring(0, math.min(360, jsonEncode(b).length))}';
    }
    final t = r.bodyText ?? '';
    return 'HTTP ${r.status} ${t.substring(0, math.min(260, t.length))}';
  }

  static Future<({String mime, String b64})> _readFileB64(String filePath) async {
    final bytes = await File(filePath).readAsBytes();
    final lower = filePath.toLowerCase();
    final mime = lower.endsWith('.png')
        ? 'image/png'
        : (lower.endsWith('.webp') ? 'image/webp' : 'image/jpeg');
    return (mime: mime, b64: base64Encode(bytes));
  }

  static Future<String> _readFileDataUrl(String filePath) async {
    final r = await _readFileB64(filePath);
    return 'data:${r.mime};base64,${r.b64}';
  }

  /* ═══════════ 模型在线拉取 ═══════════ */
  static Future<ModelCacheEntry> fetchModels({
    required ProviderId id,
    required ProviderConfig cfg,
    required ProxySettings proxy,
  }) async {
    _validateAstraBase(id, cfg.baseUrl);
    final base = _cleanBase(cfg.baseUrl);
    if (id == ProviderId.gemini) {
      final all = <Map<String, dynamic>>[];
      String? pageToken;
      for (var page = 0; page < 5; page++) {
        final q = pageToken == null ? 'pageSize=200' : 'pageSize=200&pageToken=${Uri.encodeComponent(pageToken)}';
        final r = await RustHttpClient.request(
          method: 'GET',
          url: '$base/models?$q',
          headers: _authHeaders(id, cfg.key),
          proxy: proxy,
          timeoutMs: 60000,
        );
        if (!r.ok) throw Exception(_fmtErr(r));
        final b = r.jsonBody as Map<String, dynamic>? ?? {};
        final list = (b['models'] as List? ?? []).cast<Map<String, dynamic>>();
        all.addAll(list);
        pageToken = b['nextPageToken'] as String?;
        if (pageToken == null || pageToken.isEmpty) break;
      }

      final imgs = <String>[];
      final vids = <String>[];
      final chats = <String>[];
      for (final m in all) {
        final rawName = (m['name'] as String? ?? '').replaceFirst(RegExp(r'^models/'), '');
        if (rawName.isEmpty) continue;
        final lower = rawName.toLowerCase();
        final methods = (m['supportedGenerationMethods'] as List? ?? []).map((e) => e.toString()).toList();
        if (lower.contains('image') || lower.contains('nano-banana') || lower.contains('imagen')) {
          imgs.add(rawName);
        } else if (lower.contains('omni') || lower.contains('veo')) {
          vids.add(rawName);
        } else if (methods.contains('generateContent') &&
            !RegExp(r'tts|transcribe|embedding|robotics|lyria|computer-use|native-audio').hasMatch(lower)) {
          chats.add(rawName);
        }
      }
      final finalChats = chats.isNotEmpty ? chats : defaultChatModels(id);
      return ModelCacheEntry(
        img: imgs.isNotEmpty ? imgs : defaultImgModels(id),
        vid: vids.isNotEmpty ? vids : defaultVidModels(id),
        chat: finalChats,
        visionChat: finalChats.where((m) => supportsVisionChatModel(m)).toList(),
      );
    }

    // OpenAI 兼容系 (/models)
    final r = await RustHttpClient.request(
      method: 'GET',
      url: '$base/models',
      headers: _authHeaders(id, cfg.key),
      proxy: proxy,
      timeoutMs: 60000,
    );
    if (!r.ok) throw Exception(_fmtErr(r));
    final b = r.jsonBody as Map<String, dynamic>? ?? {};
    final data = (b['data'] as List? ?? []);

    final img = <String>[];
    final vid = <String>[];
    final chat = <String>[];
    final visionChat = <String>[];
    final nonChatRe = RegExp(
      r't2v|i2v|video|sora|kling|veo|seedance|hailuo|wan\d|image|dall|flux|seedream|imagen|banana|embed|whisper|tts|audio|moderation',
      caseSensitive: false,
    );
    final imgRe = RegExp(r'image|dall|flux|seedream|imagen|banana|wan.*t2i', caseSensitive: false);
    final vidRe = RegExp(r't2v|i2v|video|sora|kling|veo|seedance|hailuo', caseSensitive: false);

    for (final item in data) {
      if (item is! Map) continue;
      final mid = item['id']?.toString() ?? '';
      if (mid.isEmpty) continue;
      final arch = item['architecture'];
      final outMods = arch is Map && arch['output_modalities'] is List
          ? (arch['output_modalities'] as List).map((e) => e.toString()).toList()
          : <String>[];
      final inMods = arch is Map && arch['input_modalities'] is List
          ? (arch['input_modalities'] as List).map((e) => e.toString()).toList()
          : <String>[];

      if (id == ProviderId.openrouter) {
        if (outMods.contains('image')) img.add(mid);
        if (outMods.contains('text') && !outMods.contains('image') && !vidRe.hasMatch(mid)) {
          chat.add(mid);
          if (inMods.contains('image')) visionChat.add(mid);
        }
      } else {
        if (imgRe.hasMatch(mid) && !vidRe.hasMatch(mid)) {
          img.add(mid);
        } else if (vidRe.hasMatch(mid)) {
          vid.add(mid);
        } else if (!nonChatRe.hasMatch(mid)) {
          chat.add(mid);
          if (inMods.contains('image')) visionChat.add(mid);
        }
      }
    }

    if (id == ProviderId.openrouter) {
      final vr = await RustHttpClient.request(
        method: 'GET',
        url: '$base/videos/models',
        headers: _authHeaders(id, cfg.key),
        proxy: proxy,
        timeoutMs: 60000,
      );
      if (vr.ok && vr.jsonBody is Map) {
        final vdata = (vr.jsonBody as Map)['data'] as List? ?? [];
        for (final v in vdata) {
          if (v is Map && v['id'] != null) vid.add(v['id'].toString());
        }
      }
    }

    final allIds = data.whereType<Map>().map((e) => e['id']?.toString() ?? '').where((s) => s.isNotEmpty).toList();
    final finalChats = chat.isNotEmpty ? chat.toSet().toList() : allIds;
    return ModelCacheEntry(
      img: id == ProviderId.astraFlow
          ? {...defaultImgModels(id), ...img}.toList()
          : (img.isNotEmpty ? img.toSet().toList() : allIds),
      vid: vid.toSet().toList(),
      chat: finalChats,
      visionChat: visionChat.toSet().toList(),
    );
  }

  /* ═══════════ 余额查询 ═══════════ */
  static Future<String> fetchBalance({
    required ProviderId id,
    required ProviderConfig cfg,
    required ProxySettings proxy,
  }) async {
    if (cfg.key.isEmpty) return '填写 Key 后可查余额';
    if (id == ProviderId.akile) return 'AkileAI 无统一余额接口（见平台控制台）';
    if (id == ProviderId.gemini) return 'Gemini 官方 API 无余额接口（见 Google AI Studio）';
    if (id == ProviderId.openai) return '请在 OpenAI 官方控制台查看用量和账单';

    final base = _cleanBase(cfg.baseUrl);
    if (id == ProviderId.openrouter) {
      final r = await RustHttpClient.request(
        method: 'GET',
        url: '$base/credits',
        headers: _authHeaders(id, cfg.key),
        proxy: proxy,
        timeoutMs: 30000,
      );
      if (!r.ok) throw Exception(_fmtErr(r));
      final d = (r.jsonBody as Map?)?['data'] as Map? ?? {};
      final total = (d['total_credits'] as num?)?.toDouble() ?? 0.0;
      final used = (d['total_usage'] as num?)?.toDouble() ?? 0.0;
      return '\$${(total - used).toStringAsFixed(2)}（总额 \$${total.toStringAsFixed(2)} · 已用 \$${used.toStringAsFixed(2)}）';
    }

    // CherryIN / AIHubMix: New API billing
    final s = await RustHttpClient.request(
      method: 'GET',
      url: '$base/dashboard/billing/subscription',
      headers: _authHeaders(id, cfg.key),
      proxy: proxy,
      timeoutMs: 30000,
    );
    if (!s.ok) {
      if (s.status == 404) return '该平台未提供余额查询接口';
      throw Exception(_fmtErr(s));
    }
    final sb = s.jsonBody as Map? ?? {};
    final hard = ((sb['hard_limit_usd'] ?? sb['system_hard_limit_usd']) as num?)?.toDouble() ?? 0.0;
    final hardTxt = hard >= 1e8 ? '无限' : '\$${hard.toStringAsFixed(2)}';
    final now = DateTime.now();
    final end = now.add(const Duration(days: 1)).toIso8601String().substring(0, 10);
    final u = await RustHttpClient.request(
      method: 'GET',
      url: '$base/dashboard/billing/usage?start_date=${now.year}-01-01&end_date=$end',
      headers: _authHeaders(id, cfg.key),
      proxy: proxy,
      timeoutMs: 30000,
    );
    double? used;
    if (u.ok && u.jsonBody is Map && (u.jsonBody as Map)['total_usage'] != null) {
      used = (((u.jsonBody as Map)['total_usage'] as num).toDouble()) / 100.0;
    }
    return used != null ? '令牌额度 $hardTxt · 已用 \$${used.toStringAsFixed(2)}' : '令牌额度 $hardTxt';
  }

  static Future<double?> _usageTotal(ProviderId id, ProviderConfig cfg, ProxySettings proxy) async {
    if (id != ProviderId.cherryin && id != ProviderId.aihubmix) return null;
    try {
      final base = _cleanBase(cfg.baseUrl);
      final r = await RustHttpClient.request(
        method: 'GET',
        url: '$base/dashboard/billing/usage?start_date=2026-01-01&end_date=2099-12-31',
        headers: _authHeaders(id, cfg.key),
        proxy: proxy,
        timeoutMs: 15000,
      );
      if (r.ok && r.jsonBody is Map && (r.jsonBody as Map)['total_usage'] != null) {
        return ((r.jsonBody as Map)['total_usage'] as num).toDouble();
      }
    } catch (_) {}
    return null;
  }

  static String _extractCostText(dynamic body, {double? diffCents}) {
    double? usd;
    int? tokens;
    bool approx = false;
    if (body is Map) {
      final u = body['usage'];
      if (u is Map) {
        if (u['cost'] is num) usd = (u['cost'] as num).toDouble();
        else if (u['total_cost'] is num) usd = (u['total_cost'] as num).toDouble();
        tokens = (u['output_tokens'] as num?)?.toInt() ??
            (u['total_tokens'] as num?)?.toInt() ??
            (u['outputTokenCount'] as num?)?.toInt() ??
            (u['totalTokenCount'] as num?)?.toInt();
      }
      if (usd == null && body['cost'] is num) usd = (body['cost'] as num).toDouble();
      final um = body['usageMetadata'];
      if (um is Map) {
        tokens ??= (um['candidatesTokenCount'] as num?)?.toInt() ?? (um['totalTokenCount'] as num?)?.toInt();
      }
    }
    if (usd == null && diffCents != null && diffCents > 0.0001) {
      usd = diffCents / 100.0;
      approx = true;
    }
    final parts = <String>[];
    if (usd != null) parts.add('${approx ? '≈' : ''}\$${usd.toStringAsFixed(4)}');
    if (tokens != null && tokens > 0) parts.add('$tokens tok');
    return parts.isEmpty ? '' : ' · 💰 ${parts.join(' · ')}';
  }

  /// 判断对话模型是否支持视觉输入（结合参考图优化时做强制门禁）。
  /// 优先采用远端接口返回的 input_modalities（visionChat 缓存），未提供时按已知模型家族精确识别。
  static bool supportsVisionChatModel(String rawModel, {ModelCacheEntry? cache}) {
    final m = rawModel.trim();
    if (m.isEmpty) return false;
    final lower = m.toLowerCase();

    // 明显不是视觉对话的专用/纯文本模型一律拦截
    if (RegExp(r'tts|transcribe|embedding|whisper|moderation|lyria|imagen|dall|flux|seedream|t2v|i2v').hasMatch(lower)) {
      return false;
    }

    if (cache != null && cache.visionChat.isNotEmpty) {
      if (cache.visionChat.contains(m)) return true;
      if (cache.chat.contains(m)) return false;
    }

    // 已知纯文本家族（除非明确带视觉/多模态后缀）
    final hasVisionTag = RegExp(r'(-|_|/)vl\b|\bvl-|vision|multimodal|omni|pixtral|qvq|glm-[45]\.\d*v\b|glm-4v').hasMatch(lower);
    if (RegExp(r'deepseek|gpt-3\.5|o1-mini|o1-preview|qwq|gemma-2|llama-3\.1|llama-3-').hasMatch(lower) && !hasVisionTag) {
      return false;
    }
    if (RegExp(r'qwen[0-9.]*-(turbo|plus|max|long|coder)').hasMatch(lower) && !hasVisionTag) {
      return false;
    }

    // 已知支持视觉输入的多模态家族
    if (hasVisionTag) return true;
    if (lower.contains('gemini') || lower.contains('gemma-3')) return true;
    if (RegExp(r'gpt-4o|gpt-4\.1|gpt-4\.5|gpt-4-turbo|gpt-5|gpt-6|chatgpt-4o|\bo3\b|\bo4').hasMatch(lower)) {
      return true;
    }
    if (RegExp(r'\bo1\b').hasMatch(lower)) return true;
    if (RegExp(r'claude-3|claude-(sonnet|opus|haiku)-4|claude-4').hasMatch(lower)) return true;
    if (RegExp(r'grok-(2-vision|3|4)|llama-3\.2-(11|90)b|llama-4').hasMatch(lower)) return true;

    return false;
  }

  /* ═══════════ 提示词优化 ═══════════ */
  /// 注意：优化提示词始终采用同步接口；涉及 Gemini 官方时强制直走 :generateContent，严禁采用异步 Batch/Interactions。
  static Future<String> optimizePrompt({
    required ProviderId id,
    required ProviderConfig cfg,
    required ProxySettings proxy,
    required TaskKind task,
    required PromptLang lang,
    required String inputPrompt,
    List<String> refPaths = const [],
    ModelCacheEntry? modelCache,
    bool webSearchEnabled = false,
  }) async {
    _validateAstraBase(id, cfg.baseUrl);
    if (cfg.key.trim().isEmpty) throw Exception('请先填写 ${id.label} 的 API Key');
    final chatModel = cfg.chatModel.trim();
    if (chatModel.isEmpty) throw Exception('请先选择或填写对话模型 ID');

    final useRefs = task == TaskKind.image && refPaths.isNotEmpty;
    if (useRefs && !supportsVisionChatModel(chatModel, cache: modelCache)) {
      throw Exception('生图包含参考图时，优化提示词的模型必须支持视觉能力（当前「$chatModel」不支持，请改选如 gemini-2.5-flash / gpt-4o-mini 等视觉模型）');
    }

    final sys = PromptOptimizerPrompts.buildSystemPrompt(task, lang, hasRefs: useRefs);
    final userText = PromptOptimizerPrompts.buildUserPrompt(
      inputPrompt,
      lang: lang,
      hasRefs: useRefs,
    );
    final base = _cleanBase(cfg.baseUrl);

    String out = '';
    if (id == ProviderId.openai) {
      final content = <Map<String, dynamic>>[{'type': 'input_text', 'text': userText}];
      if (useRefs) {
        for (final rp in refPaths) {
          content.add({'type': 'input_image', 'image_url': await _readFileDataUrl(rp)});
        }
      }
      final r = await RustHttpClient.request(
        method: 'POST', url: '$base/responses',
        headers: _authHeaders(id, cfg.key, jsonBody: true),
        body: jsonEncode(OpenAIResponses.promptBody(model: chatModel, instructions: sys, content: content)),
        proxy: proxy, timeoutMs: 90000,
      );
      if (!r.ok) throw Exception(_fmtErr(r));
      out = OpenAIResponses.outputText(r.jsonBody);
    } else if (id == ProviderId.gemini) {
      // 官方 URL context 单次最多处理 20 个 URL，超了直接提示，别让请求白跑。
      final urlCount = GeminiTools.countUrls(inputPrompt);
      if (task == TaskKind.image && urlCount > 20) {
        throw Exception('提示词包含 $urlCount 个网址，超过官方单次上限 20 个，请精简后再试');
      }
      // 提示词优化固定走 :generateContent：优化用的是对话模型，
      // 不能受生图接口模式自动切换（sync → Interactions）影响。
      // 严禁采用异步：不使用 batchGenerateContent 或 background 模式。
      final userParts = <Map<String, dynamic>>[];
      if (useRefs) {
        for (final rp in refPaths) {
          final f = await _readFileB64(rp);
          userParts.add({
            'inlineData': {'mimeType': f.mime, 'data': f.b64}
          });
        }
      }
      userParts.add({'text': userText});

      final tools = task == TaskKind.image
          ? GeminiTools.forPromptOptimization(
              prompt: inputPrompt, webSearchEnabled: webSearchEnabled)
          : <Map<String, dynamic>>[];
      final payload = {
        if (tools.isNotEmpty) 'tools': tools,
        'systemInstruction': {
          'parts': [
            {'text': sys}
          ],
        },
        'contents': [
          {
            'role': 'user',
            'parts': userParts,
          }
        ],
      };
      final r = await RustHttpClient.request(
        method: 'POST',
        url: '$base/models/$chatModel:generateContent',
        headers: _authHeaders(id, cfg.key, jsonBody: true),
        body: jsonEncode(payload),
        proxy: proxy,
        timeoutMs: 90000,
      );
      if (!r.ok) throw Exception(_fmtErr(r));
      final b = r.jsonBody as Map? ?? {};
      final cands = b['candidates'] as List? ?? [];
      if (cands.isNotEmpty && cands.first is Map) {
        final parts = ((cands.first as Map)['content'] as Map?)?['parts'] as List? ?? [];
        out = parts
            .whereType<Map>()
            .where((p) => p['thought'] != true && p['text'] != null)
            .map((p) => p['text'].toString())
            .join('\n');
      }
    } else {
      final dynamic userContent;
      if (useRefs) {
        final contentParts = <Map<String, dynamic>>[
          {'type': 'text', 'text': userText},
        ];
        for (final rp in refPaths) {
          contentParts.add({
            'type': 'image_url',
            'image_url': {'url': await _readFileDataUrl(rp)},
          });
        }
        userContent = contentParts;
      } else {
        userContent = userText;
      }
      final payload = {
        'model': chatModel,
        'messages': [
          {'role': 'system', 'content': sys},
          {'role': 'user', 'content': userContent},
        ],
        'temperature': 0.7,
      };
      final r = await RustHttpClient.request(
        method: 'POST',
        url: '$base/chat/completions',
        headers: _authHeaders(id, cfg.key, jsonBody: true),
        body: jsonEncode(payload),
        proxy: proxy,
        timeoutMs: 90000,
      );
      if (!r.ok) throw Exception(_fmtErr(r));
      final b = r.jsonBody as Map? ?? {};
      final choices = b['choices'] as List? ?? [];
      if (choices.isNotEmpty && choices.first is Map) {
        final msg = (choices.first as Map)['message'] as Map?;
        final content = msg?['content'];
        if (content is String) {
          out = content;
        } else if (content is List) {
          out = content.whereType<Map>().map((c) => c['text']?.toString() ?? '').join('\n');
        }
      }
    }

    out = out.trim();
    // 清理偶发代码块包裹
    out = out.replaceFirst(RegExp(r'^```[a-zA-Z]*\s*'), '').replaceFirst(RegExp(r'\s*```$'), '').trim();
    if (out.isEmpty) throw Exception('对话模型未返回有效提示词');
    return out;
  }

  /* ═══════════ 图像生成 ═══════════ */

  static Future<List<MediaResult>> generateImages({
    required ProviderId id,
    required ProviderConfig cfg,
    required ProxySettings proxy,
    required GenImageParams p,
  }) async {
    final astraProtocol = id == ProviderId.astraFlow ? astraImageProtocol(p.model) : null;
    if (id == ProviderId.astraFlow) {
      _validateAstraBase(id, cfg.baseUrl);
      if (astraProtocol == null) throw Exception('AstraFlow 不支持或尚未适配图片模型：${p.model}');
      if (p.webSearch || p.urlContext || p.imageSearch) {
        throw Exception('AstraFlow 图片接口暂不支持所选搜索或 URL 工具');
      }
      if (astraProtocol == 'gemini' && (p.ratio == 'custom' || p.res == 'custom' || p.effort.isNotEmpty)) {
        throw Exception('AstraFlow Gemini 图片接口不支持自定义像素尺寸或思考强度，请选择默认值');
      }
      if (astraProtocol == 'flux' && p.effort.isNotEmpty) {
        throw Exception('AstraFlow Flux 图片接口不支持思考强度，请选择默认值');
      }
      if (astraProtocol == 'gemini' && p.transparent && p.model.toLowerCase() != 'gemini-nano-banana-3') {
        throw Exception('该 AstraFlow Gemini 图片模型不支持透明背景选项');
      }
      // Gemini-only UI state may persist when switching providers; ignore it here.
      if (astraProtocol != 'gemini' && !_cleanBase(cfg.baseUrl).endsWith('/v1')) {
        throw Exception('AstraFlow 非 Gemini 图片接口的 Base URL 必须以 /v1 结尾');
      }
    }
    if (id == ProviderId.gemini && p.imageSearch) {
      if (GeminiTools.validHttpUrls(p.prompt).isEmpty) {
        throw Exception('图搜参考需要提示词中包含合法的 http:// 或 https:// 网址');
      }
      if (p.apiMode == GeminiApiMode.batch) {
        throw Exception('队列模式不支持图搜参考');
      }
      if (!GeminiTools.supportsImageSearch(p.model)) {
        throw Exception('当前生图模型不支持图搜参考');
      }
    }

    // 模式策略：
    // - 图搜必须走 generateContent（该接口返回 groundingMetadata）；
    // - 用户选「同步」且模型支持 Interactions 时，自动使用官方推荐的 Interactions；
    // - 提示词优化不走这里，始终固定 generateContent（见 optimizePrompt）。
    final autoInteractions = id == ProviderId.gemini &&
        p.apiMode == GeminiApiMode.sync &&
        GeminiTools.supportsInteractionsImage(p.model);
    final apiMode = id == ProviderId.astraFlow || p.imageSearch
        ? GeminiApiMode.sync
        : (autoInteractions ? GeminiApiMode.interactions : p.apiMode);
    // Never spend money on a request that silently drops selected references.
    if (p.refPaths.isNotEmpty && id == ProviderId.gemini && p.model.toLowerCase().startsWith('imagen')) {
      throw Exception('Imagen 文生图接口不支持当前参考图输入，请改用 Gemini 图像模型或移除参考图');
    }
    if (p.refPaths.length > 1 && id == ProviderId.aihubmix && !p.model.toLowerCase().contains('gemini')) {
      throw Exception('AIHubMix 当前模型接口仅支持一张参考图，请只保留一张或更换模型');
    }
    // Imagen 是 :predict 专用模型，Interactions API 不支持
    if (apiMode == GeminiApiMode.interactions && p.model.toLowerCase().startsWith('imagen')) {
      throw Exception('Imagen 不支持 Interactions API，请改用 Gemini 图像模型（如 gemini-nano-banana-2.1 / gemini-3-pro-image）');
    }
    final base = _cleanBase(cfg.baseUrl);
    final rawItems = <({String? b64, String? url, String mime})>[];
    final groundingSources = <GroundingSource>[];

    // 官方 Grounding with Google Image Search 的显示要求：必须给用户一个
    // 指向「包含源图的网页」（sourceUri）的可点击链接，不能用图片直链替代。
    void collectGrounding(dynamic body) {
      final g = GroundingParser.parse(body);
      for (final s in g.sources) {
        final link = s.clickableUri ?? '';
        if (link.isEmpty) continue;
        if (groundingSources.any((x) => x.clickableUri == link)) continue;
        groundingSources.add(s);
      }
    }

    dynamic lastBody;
    final u0 = await _usageTotal(id, cfg, proxy);

    if (id == ProviderId.openai) {
      if (cfg.key.trim().isEmpty) throw Exception('请先填写 OpenAI 官方 API Key');
      if (cfg.chatModel.trim().isEmpty) throw Exception('请先填写支持生图工具的对话模型（生图调度模型）');
      if (p.n != 1) throw Exception('OpenAI Responses 生图每次支持 1 张，请将数量设为 1');
      final content = <Map<String, dynamic>>[{'type': 'input_text', 'text': p.prompt}];
      for (final rp in p.refPaths) {
        content.add({'type': 'input_image', 'image_url': await _readFileDataUrl(rp)});
      }
      final body = OpenAIResponses.imageBody(
        model: cfg.chatModel.trim(), imageModel: p.model, content: content,
        wh: p.wh, quality: p.effort, transparent: p.transparent,
      );
      final r = await RustHttpClient.request(
        method: 'POST', url: '$base/responses',
        headers: _authHeaders(id, cfg.key, jsonBody: true),
        body: jsonEncode(body), proxy: proxy, timeoutMs: 300000,
      );
      if (!r.ok) throw Exception(_fmtErr(r));
      lastBody = r.jsonBody;
      for (final b64 in OpenAIResponses.images(lastBody)) {
        rawItems.add((b64: b64, url: null, mime: 'image/png'));
      }
    } else if (id == ProviderId.gemini || astraProtocol == 'gemini') {
      final geminiBase = astraProtocol == 'gemini' ? astraGeminiBase(base) : base;
      final geminiHeaders = astraProtocol == 'gemini'
          ? <String, String>{'x-goog-api-key': cfg.key, 'Content-Type': 'application/json'}
          : _authHeaders(id, cfg.key, jsonBody: true);
      final mLower = p.model.toLowerCase();
      if (mLower.startsWith('imagen')) {
        final body = <String, dynamic>{
          'instances': [
            {'prompt': p.prompt}
          ],
          'parameters': {
            'sampleCount': p.n,
            if (p.ratio.isNotEmpty && p.ratio != 'custom') 'aspectRatio': p.ratio,
          },
        };
        final r = await RustHttpClient.request(
          method: 'POST',
          url: '$base/models/${p.model}:predict',
          headers: _authHeaders(id, cfg.key, jsonBody: true),
          body: jsonEncode(body),
          proxy: proxy,
          timeoutMs: 300000,
        );
        if (!r.ok) throw Exception(_fmtErr(r));
        lastBody = r.jsonBody;
        final preds = (lastBody as Map?)?['predictions'] as List? ?? [];
        for (final pr in preds) {
          if (pr is Map && pr['bytesBase64Encoded'] != null) {
            rawItems.add((
              b64: pr['bytesBase64Encoded'].toString(),
              url: null,
              mime: pr['mimeType']?.toString() ?? 'image/png',
            ));
          }
        }
      } else if (apiMode == GeminiApiMode.interactions) {
        // Interactions API（官方新接口，同步返回）
        //
        // 官方明确：单次调用只返回 1 张图，没有 candidate_count / number_of_images
        // 参数（那是 Imagen :predict 的能力）。要 N 张必须发 N 次请求，
        // 在 prompt 里写「Generate N images」只会拿到 1 张，钱却照付。
        final input = <Map<String, dynamic>>[];
        for (final rp in p.refPaths) {
          final f = await _readFileB64(rp);
          input.add({'type': 'image', 'mime_type': f.mime, 'data': f.b64});
        }
        input.add({'type': 'text', 'text': p.prompt});

        final rf = <String, dynamic>{'type': 'image'};
        if (p.ratio.isNotEmpty && p.ratio != 'custom') rf['aspect_ratio'] = p.ratio;
        final iSize = geminiImageSize(p.model, p.res);
        if (iSize != null) rf['image_size'] = iSize;
        // 官方透明背景参数：仅 Gemini Nano Banana 3（v1beta）支持
        if (p.transparent && p.model.toLowerCase().contains('nano-banana-3')) {
          rf['background'] = 'transparent';
          rf['mime_type'] = 'image/png';
        }
        final tools = GeminiTools.forInteraction(
          webSearch: p.webSearch,
          urlContext: p.urlContext,
          imageSearch: p.imageSearch,
        );
        final body = <String, dynamic>{
          'model': p.model,
          'input': input,
          'response_format': rf,
          'store': true,
          'stream': false,
          if (tools.isNotEmpty) 'tools': tools,
        };

        final rounds = p.n.clamp(1, 4);
        for (var i = 0; i < rounds; i++) {
          final r = await RustHttpClient.request(
            method: 'POST',
            url: '$base/interactions',
            headers: _authHeaders(id, cfg.key, jsonBody: true),
            body: jsonEncode(body),
            proxy: proxy,
            timeoutMs: 300000,
          );
          if (!r.ok) {
            // 已经到手的不浪费；一张都没有才算失败
            if (rawItems.isNotEmpty) break;
            throw Exception(_fmtErr(r));
          }
          lastBody = r.jsonBody;
          collectGrounding(lastBody);
          // 只取 model_output 步骤里的图，跳过 thought 临时图与 input 回显
          final one = <({String? b64, String? url, String mime})>[];
          collectInteractionImages(lastBody, one);
          // 万一官方单次给了多张，本轮也只取第一张：
          // 保证「请求 N 次 = N 张」不会因为服务端行为而超额计费
          if (one.isNotEmpty) rawItems.add(one.first);
        }
        if (rawItems.isEmpty) {
          throw Exception('Interactions 未返回图片，可能被安全策略拦截或模型未产出');
        }
      } else if (apiMode == GeminiApiMode.batch) {
        // Batch API：只提交、不轮询。任务落库后由 24h 定时任务取回。
        // 口径铁律：Batch 只走 Gemini 官方接口，端点写死，不读本地 baseUrl。
        if (cfg.key.trim().isEmpty) {
          throw Exception('未填写 Gemini 官方 Key，无法提交 Batch 任务');
        }
        final parts = <Map<String, dynamic>>[];
        for (final rp in p.refPaths) {
          final f = await _readFileB64(rp);
          parts.add({
            'inlineData': {'mimeType': f.mime, 'data': f.b64}
          });
        }
        parts.add({'text': p.prompt});

        final imgCfg = <String, dynamic>{};
        if (p.ratio.isNotEmpty && p.ratio != 'custom') imgCfg['aspectRatio'] = p.ratio;
        final iSize = geminiImageSize(p.model, p.res);
        if (iSize != null) imgCfg['imageSize'] = iSize;
        final genCfg = <String, dynamic>{
          'responseModalities': ['IMAGE'],
          if (imgCfg.isNotEmpty) 'imageConfig': imgCfg,
        };
        final rounds = p.n.clamp(1, 4);
        // 官方标准组合：display_name 标识批次，metadata.key 标识单条请求；
        // key 用「批次标签-序号」保证跨批次唯一，收图时可按 key 还原顺序。
        final batchTag = 'ikun-${DateTime.now().millisecondsSinceEpoch}';
        final requests = List<Map<String, dynamic>>.generate(
          rounds,
          (i) => {
            'request': {
              'contents': [
                {'role': 'user', 'parts': parts}
              ],
              'generationConfig': genCfg,
            },
            'metadata': {'key': '$batchTag-$i'},
          },
        );
        final body = {
          'batch': {
            'display_name': batchTag,
            'input_config': {
              'requests': {'requests': requests}
            },
          }
        };

        final r = await RustHttpClient.request(
          method: 'POST',
          url: '$kGeminiOfficialBase/models/${p.model}:batchGenerateContent',
          headers: _authHeaders(id, cfg.key, jsonBody: true),
          body: jsonEncode(body),
          proxy: proxy,
          timeoutMs: 120000,
        );
        if (!r.ok) throw Exception(_fmtErr(r));
        final opName = ((r.jsonBody as Map?)?['name'] ?? '').toString();
        if (opName.isEmpty) throw Exception('Batch 提交未返回任务名：${_fmtErr(r)}');
        // 不做任何轮询，直接交回上层落库排期
        throw BatchQueuedException(jobName: opName, count: rounds, model: p.model);
      } else {
        // Gemini 原生图像模型 (:generateContent)
        final parts = <Map<String, dynamic>>[];
        for (final rp in p.refPaths) {
          final f = await _readFileB64(rp);
          parts.add({
            'inlineData': {'mimeType': f.mime, 'data': f.b64}
          });
        }
        parts.add({'text': p.prompt});

        final imgCfg = <String, dynamic>{};
        if (p.ratio.isNotEmpty && p.ratio != 'custom') imgCfg['aspectRatio'] = p.ratio;
        final iSize = geminiImageSize(p.model, p.res);
        if (iSize != null) imgCfg['imageSize'] = iSize;
        if (id == ProviderId.astraFlow && p.transparent && p.model.toLowerCase() == 'gemini-nano-banana-3') {
          imgCfg['background'] = 'TRANSPARENT';
          imgCfg['imageOutputOptions'] = {'mimeType': 'image/png'};
        }
        final genCfg = <String, dynamic>{
          'responseModalities': ['IMAGE'],
          if (imgCfg.isNotEmpty) 'imageConfig': imgCfg,
        };
        final tools = GeminiTools.forGenerateContent(
          webSearch: id == ProviderId.gemini && p.webSearch,
          urlContext: id == ProviderId.gemini && p.urlContext,
          imageSearch: id == ProviderId.gemini && p.imageSearch,
        );
        final body = {
          'contents': [
            {'role': 'user', 'parts': parts}
          ],
          'generationConfig': genCfg,
          if (tools.isNotEmpty) 'tools': tools,
        };

        final rounds = p.n.clamp(1, 4);
        for (var i = 0; i < rounds; i++) {
          final r = await RustHttpClient.request(
            method: 'POST',
            url: '$geminiBase/models/${p.model}:generateContent',
            headers: geminiHeaders,
            body: jsonEncode(body),
            proxy: proxy,
            timeoutMs: 300000,
          );
          if (!r.ok) {
            if (rawItems.isNotEmpty) break;
            throw Exception(_fmtErr(r));
          }
          lastBody = r.jsonBody;
          collectGrounding(lastBody);
          final cands = (lastBody as Map?)?['candidates'] as List? ?? [];
          for (final c in cands) {
            if (c is! Map) continue;
            final cParts = (c['content'] as Map?)?['parts'] as List? ?? [];
            for (final cp in cParts) {
              if (cp is! Map || cp['thought'] == true) continue;
              final inl = cp['inlineData'] ?? cp['inline_data'];
              if (inl is Map && inl['data'] != null) {
                rawItems.add((
                  b64: inl['data'].toString(),
                  url: null,
                  mime: (inl['mimeType'] ?? inl['mime_type'] ?? 'image/png').toString(),
                ));
              }
            }
          }
        }
      }
    } else if (astraProtocol == 'extra') {
      if (p.refPaths.isNotEmpty && p.model.toLowerCase() != 'flux-kontext-pro') {
        throw Exception('Grok / MiniMax 参考图的 data URL 支持尚未确认，暂不能安全提交');
      }
      final refs = <String>[];
      for (final path in p.refPaths) {
        refs.add(await _readFileDataUrl(path));
      }
      final request = buildAstraFlowExtraImageRequest(
        model: p.model, prompt: p.prompt, references: refs,
        ratio: p.res == 'custom' ? 'custom' : p.ratio,
        wh: p.ratio == 'custom' || p.res == 'custom' ? p.wh : null,
        res: p.res, effort: p.effort, transparent: p.transparent, n: p.n,
      );
      final r = await RustHttpClient.request(
        method: 'POST', url: '$base${request.path}',
        headers: _authHeaders(id, cfg.key, jsonBody: true),
        body: jsonEncode(request.body), proxy: proxy, timeoutMs: 300000,
      );
      if (!r.ok) throw Exception(_fmtErr(r));
      lastBody = r.jsonBody;
      _collectDataList((lastBody as Map?)?['data'], rawItems);
      if (rawItems.isEmpty) throw Exception('接口已响应但未找到图片；请求可能已计费，请先核对服务商任务和费用');
    } else if (astraProtocol == 'midjourney') {
      if (p.refPaths.isNotEmpty || p.transparent || p.ratio.isNotEmpty || p.res.isNotEmpty || p.effort.isNotEmpty || p.n != 1) {
        throw Exception('Midjourney 当前仅支持一张拼图和默认选项；请将必要的参数写入提示词');
      }
      final submitted = await RustHttpClient.request(
        method: 'POST', url: '$base/tasks/submit',
        headers: _authHeaders(id, cfg.key, jsonBody: true),
        body: jsonEncode(astraMidjourneyImagineBody(p.prompt)), proxy: proxy, timeoutMs: 120000,
      );
      if (!submitted.ok) throw Exception(_fmtErr(submitted));
      final submittedBody = submitted.jsonBody;
      if (submittedBody is! Map<String, dynamic>) throw Exception('Midjourney 已提交但响应异常，请核对服务商任务与费用');
      final taskId = parseAstraMidjourneySubmit(submittedBody);
      for (var i = 0; i < 60; i++) {
        await Future<void>.delayed(const Duration(seconds: 5));
        final poll = await RustHttpClient.request(
          method: 'GET', url: '$base/tasks/status?task_id=${Uri.encodeQueryComponent(taskId)}',
          headers: _authHeaders(id, cfg.key), proxy: proxy, timeoutMs: 30000,
        );
        if (!poll.ok) throw Exception('Midjourney 任务 $taskId 查询失败，请先核对任务和费用：${_fmtErr(poll)}');
        final pollBody = poll.jsonBody;
        if (pollBody is! Map<String, dynamic>) throw Exception('Midjourney 任务 $taskId 状态响应异常，请先核对任务和费用');
        final status = parseAstraMidjourneyStatus(pollBody);
        if (status.phase == AstraMidjourneyPhase.failure) throw Exception('Midjourney 任务 $taskId 失败：${status.errorMessage ?? status.rawStatus}');
        if (status.phase == AstraMidjourneyPhase.success) {
          for (final url in status.urls) {
            rawItems.add((b64: null, url: url, mime: 'image/png'));
          }
          if (rawItems.isEmpty) throw Exception('Midjourney 任务 $taskId 已完成但无图片，请核对服务商任务');
          break;
        }
      }
      if (rawItems.isEmpty) throw Exception('Midjourney 任务 $taskId 仍未完成，请到服务商查看任务和费用，勿重复提交');
    } else if (astraProtocol == 'wan') {
      if (p.effort.isNotEmpty) throw Exception('Wan 图片接口不支持思考强度，请选择默认值');
      final refs = <String>[];
      for (final path in p.refPaths) {
        refs.add(await _readFileDataUrl(path));
      }
      final wh = p.wh ?? (p.ratio.isNotEmpty && p.ratio != 'custom' ? ratios[p.ratio] : null);
      if ((p.ratio.isNotEmpty && wh == null) || (p.res.isNotEmpty && p.res != 'custom' && wh == null && !const {'1K', '2K', '4K'}.contains(p.res))) {
        throw Exception('Wan 图片比例或分辨率无效');
      }
      if (p.res == 'custom' && wh == null) throw Exception('Wan 自定义分辨率缺少宽高');
      final size = wh != null && wh.length >= 2 ? '${wh[0]}*${wh[1]}' : (p.res.isNotEmpty ? p.res : null);
      final body = buildAstraFlowWanImageRequest(
        model: p.model, prompt: p.prompt, referenceImages: refs, size: size,
        transparent: p.transparent, n: p.n,
      );
      final r = await RustHttpClient.request(
        method: 'POST', url: '$base/images/generations',
        headers: _authHeaders(id, cfg.key, jsonBody: true),
        body: jsonEncode(body), proxy: proxy, timeoutMs: 300000,
      );
      if (!r.ok) throw Exception(_fmtErr(r));
      lastBody = r.jsonBody;
      _collectDataList((lastBody as Map?)?['data'], rawItems);
      if (rawItems.isEmpty) throw Exception('接口已响应但未找到图片；请求可能已计费，请先核对服务商任务和费用');
    } else if (astraProtocol == 'qwen' || astraProtocol == 'seedream') {
      final maxRefs = astraProtocol == 'qwen' ? 3 : 10;
      if (p.refPaths.length > maxRefs) throw Exception('该模型最多支持 $maxRefs 张参考图');
      final refs = <String>[];
      for (final path in p.refPaths) {
        refs.add(await _readFileDataUrl(path));
      }
      final body = astraQwenSeedreamBody(p, refs);
      for (var i = 0; i < p.n.clamp(1, 4); i++) {
        final r = await RustHttpClient.request(
          method: 'POST', url: '$base/images/generations',
          headers: _authHeaders(id, cfg.key, jsonBody: true),
          body: jsonEncode(body), proxy: proxy, timeoutMs: 300000,
        );
        if (!r.ok) {
          if (rawItems.isNotEmpty) break;
          throw Exception(_fmtErr(r));
        }
        lastBody = r.jsonBody;
        final before = rawItems.length;
        _collectDataList((lastBody as Map?)?['data'], rawItems);
        if (rawItems.length == before) {
          if (rawItems.isNotEmpty) break;
          throw Exception('接口已响应但未找到图片；请求可能已计费，请先核对服务商任务和费用');
        }
      }
    } else if (astraProtocol == 'flux') {
      final isFlux11 = p.model.toLowerCase() == 'flux-pro-1.1';
      if (p.refPaths.length > (isFlux11 ? 1 : 8)) throw Exception('当前 Flux 模型参考图数量超过上限');
      if (p.transparent) throw Exception('flux-2-pro 暂不支持透明背景选项');
      final body = <String, dynamic>{'prompt': p.prompt};
      for (var i = 0; i < p.refPaths.length; i++) {
        body[isFlux11 ? 'image_prompt' : (i == 0 ? 'input_image' : 'input_image_${i + 1}')] = (await _readFileB64(p.refPaths[i])).b64;
      }
      if (p.wh != null && p.wh!.length >= 2) {
        final w = p.wh![0], h = p.wh![1];
        if (w < (isFlux11 ? 256 : 64) || h < (isFlux11 ? 256 : 64) ||
            (isFlux11 && (w > 1440 || h > 1440)) || w % 32 != 0 || h % 32 != 0) {
          throw Exception('Flux 图片宽高不符合模型范围或 32 的倍数要求');
        }
        body['width'] = w;
        body['height'] = h;
      }
      for (var i = 0; i < p.n.clamp(1, 4); i++) {
        final r = await RustHttpClient.request(
          method: 'POST', url: '$base/${isFlux11 ? 'flux-pro-1.1' : 'flux-2-pro'}',
          headers: _authHeaders(id, cfg.key, jsonBody: true),
          body: jsonEncode(body), proxy: proxy, timeoutMs: 300000,
        );
        if (!r.ok) {
          if (rawItems.isNotEmpty) break;
          throw Exception(_fmtErr(r));
        }
        lastBody = r.jsonBody;
        final before = rawItems.length;
        _collectDataList((lastBody as Map?)?['data'], rawItems);
        if (rawItems.length == before) {
          if (rawItems.isNotEmpty) break;
          throw Exception('接口已响应但未找到图片；请求可能已计费，请先核对服务商任务和费用');
        }
      }
    } else if (id == ProviderId.openrouter) {
      final refUrls = [for (final rp in p.refPaths) await _readFileDataUrl(rp)];
      final body = <String, dynamic>{
        'model': p.model,
        'prompt': p.prompt,
        if (p.n > 1) 'n': p.n,
        if (refUrls.isNotEmpty)
          'input_references': refUrls.map((u) => {'type': 'image_url', 'image_url': {'url': u}}).toList(),
        if (p.wh != null && p.ratio.isNotEmpty && p.ratio != 'custom') 'aspect_ratio': p.ratio,
        if (p.effort.isNotEmpty) 'quality': p.effort,
        if (p.transparent) 'background': 'transparent',
      };
      var r = await RustHttpClient.request(
        method: 'POST',
        url: '$base/images',
        headers: _authHeaders(id, cfg.key, jsonBody: true),
        body: jsonEncode(body),
        proxy: proxy,
        timeoutMs: 300000,
      );
      if (r.status == 404 || r.status == 405) {
        if (refUrls.isNotEmpty) {
          throw Exception('OpenRouter /images 接口不可用，无法安全降级并保证参考图被接收：${_fmtErr(r)}');
        }
        body.remove('aspect_ratio');
        body.remove('background');
        body.remove('quality');
        r = await RustHttpClient.request(
          method: 'POST',
          url: '$base/images/generations',
          headers: _authHeaders(id, cfg.key, jsonBody: true),
          body: jsonEncode(body),
          proxy: proxy,
          timeoutMs: 300000,
        );
      }
      if (!r.ok) throw Exception(_fmtErr(r));
      lastBody = r.jsonBody;
      _collectDataList((lastBody as Map?)?['data'], rawItems);
    } else {
      // CherryIN / AIHubMix / AkileAI
      final mLower = p.model.toLowerCase();
      final sz = _sizeFor(p.model, p.wh);
      final isGpt = mLower.contains('gpt-image') || mLower.contains('dall');
      final isGemini = mLower.contains('gemini');

      if (id == ProviderId.aihubmix && isGemini) {
        final content = <Map<String, dynamic>>[
          {'type': 'text', 'text': p.prompt}
        ];
        for (final rp in p.refPaths) {
          content.add({
            'type': 'image_url',
            'image_url': {'url': await _readFileDataUrl(rp)}
          });
        }
        final r = await RustHttpClient.request(
          method: 'POST',
          url: '$base/chat/completions',
          headers: _authHeaders(id, cfg.key, jsonBody: true),
          body: jsonEncode({
            'model': p.model,
            'messages': [
              {'role': 'user', 'content': content}
            ],
          }),
          proxy: proxy,
          timeoutMs: 300000,
        );
        if (!r.ok) throw Exception(_fmtErr(r));
        lastBody = r.jsonBody;
        _collectChatImages(lastBody, rawItems);
      } else if (id == ProviderId.cherryin && isGemini && p.refPaths.isNotEmpty) {
        final content = <Map<String, dynamic>>[
          {'type': 'text', 'text': p.prompt}
        ];
        for (final rp in p.refPaths) {
          content.add({
            'type': 'image_url',
            'image_url': {'url': await _readFileDataUrl(rp)}
          });
        }
        final r = await RustHttpClient.request(
          method: 'POST',
          url: '$base/chat/completions',
          headers: _authHeaders(id, cfg.key, jsonBody: true),
          body: jsonEncode({
            'model': p.model,
            'messages': [
              {'role': 'user', 'content': content}
            ],
            if (p.effort.isNotEmpty) 'reasoning_effort': p.effort,
          }),
          proxy: proxy,
          timeoutMs: 300000,
        );
        if (!r.ok) throw Exception(_fmtErr(r));
        lastBody = r.jsonBody;
        _collectChatImages(lastBody, rawItems);
      } else if (p.refPaths.isNotEmpty && id != ProviderId.aihubmix) {
        // Multipart /images/edits (CherryIN / AkileAI)
        final fields = <String, String>{
          'model': p.model,
          'prompt': p.prompt,
          if (sz != null) 'size': sz,
          if (p.effort.isNotEmpty && isGpt) 'quality': p.effort,
          if (p.transparent && isGpt) 'background': 'transparent',
          if (p.n > 1) 'n': p.n.toString(),
        };
        final files = <MultipartUploadFile>[];
        for (var i = 0; i < p.refPaths.length; i++) {
          final rp = p.refPaths[i];
          final lower = rp.toLowerCase();
          final mime = lower.endsWith('.png')
              ? 'image/png'
              : (lower.endsWith('.webp') ? 'image/webp' : 'image/jpeg');
          files.add(MultipartUploadFile(
            field: id == ProviderId.astraFlow && p.refPaths.length > 1 ? 'image[]' : 'image',
            filename: 'ref$i.${mime.split('/').last}',
            mime: mime,
            filePath: rp,
          ));
        }
        final r = await RustHttpClient.request(
          method: 'POST',
          url: '$base/images/edits',
          headers: _authHeaders(id, cfg.key),
          multipartFields: fields,
          multipartFiles: files,
          proxy: proxy,
          timeoutMs: 300000,
        );
        if (!r.ok) throw Exception(_fmtErr(r));
        lastBody = r.jsonBody;
        _collectDataList((lastBody as Map?)?['data'], rawItems);
      } else {
        // 标准 /images/generations
        final body = <String, dynamic>{
          'model': p.model,
          'prompt': p.prompt,
          if (id != ProviderId.astraFlow && (isGpt || id == ProviderId.aihubmix)) 'response_format': 'b64_json',
          if (p.n > 1) 'n': p.n,
          if (sz != null && (isGpt || id == ProviderId.aihubmix || RegExp(r'qwen|seedream|wan|image').hasMatch(mLower)))
            'size': sz,
          if (p.effort.isNotEmpty && (isGpt || mLower.contains('flare'))) 'quality': p.effort,
          if (p.transparent && (isGpt || mLower.contains('flare'))) 'background': 'transparent',
          if (id == ProviderId.aihubmix && p.refPaths.isNotEmpty)
            'image': await _readFileDataUrl(p.refPaths.first),
        };
        var r = await RustHttpClient.request(
          method: 'POST',
          url: '$base/images/generations',
          headers: _authHeaders(id, cfg.key, jsonBody: true),
          body: jsonEncode(body),
          proxy: proxy,
          timeoutMs: 300000,
        );
        if (!r.ok && body.containsKey('response_format') && _fmtErr(r).toLowerCase().contains('response_format')) {
          body.remove('response_format');
          r = await RustHttpClient.request(
            method: 'POST',
            url: '$base/images/generations',
            headers: _authHeaders(id, cfg.key, jsonBody: true),
            body: jsonEncode(body),
            proxy: proxy,
            timeoutMs: 300000,
          );
        }
        if (!r.ok) throw Exception(_fmtErr(r));
        lastBody = r.jsonBody;
        _collectDataList((lastBody as Map?)?['data'], rawItems);
      }
    }

    if (rawItems.isEmpty) {
      throw Exception('响应中未找到图片数据');
    }

    double? diffCents;
    if (u0 != null) {
      final u1 = await _usageTotal(id, cfg, proxy);
      if (u1 != null && u1 > u0) diffCents = u1 - u0;
    }
    final costTxt = _extractCostText(lastBody, diffCents: diffCents);
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final out = <MediaResult>[];

    for (var i = 0; i < rawItems.length; i++) {
      final item = rawItems[i];
      var mime = item.mime;
      var ext = mime.contains('webp')
          ? 'webp'
          : (mime.contains('jpeg') || mime.contains('jpg') ? 'jpg' : 'png');
      final path = await AppStorage.allocMediaPath(ext);
      if (item.b64 != null) {
        final bytes = base64Decode(item.b64!);
        await File(path).writeAsBytes(bytes, flush: true);
      } else if (item.url != null) {
        final dl = await RustHttpClient.downloadFile(
          url: item.url!,
          savePath: path,
          // AstraFlow may return a third-party signed URL; never send the API key to it.
          headers: id == ProviderId.astraFlow ? <String, String>{} : _authHeaders(id, cfg.key),
          proxy: proxy,
        );
        if (!dl.ok) throw Exception(dl.error ?? '下载生成图失败');
        if (dl.mime != null && dl.mime!.startsWith('image/')) mime = dl.mime!;
      }
      out.add(MediaResult(
        kind: TaskKind.image,
        platform: id.label,
        model: p.model,
        prompt: p.prompt,
        filePath: path,
        mime: mime,
        costText: costTxt,
        createdAt: nowMs + i,
        sources: groundingSources,
      ));
    }
    return out;
  }

  /// 单次查询 Batch 任务并把图片落盘（不轮询，调用一次即返回）。
  /// 返回 null 表示任务尚未完成；抛异常表示任务失败。
  ///
  /// 端点写死 [kGeminiOfficialBase]：Batch 任务名只对官方有效，
  /// 不跟随 cfg.baseUrl，避免「提交走反代、收图回官方」的错配。
  static Future<({List<MediaResult> results, String state})?> fetchBatchResultOnce({
    required ProviderConfig cfg,
    required ProxySettings proxy,
    required BatchJob job,
  }) async {
    final r = await RustHttpClient.request(
      method: 'GET',
      url: '$kGeminiOfficialBase/${job.jobName}',
      headers: _authHeaders(ProviderId.gemini, cfg.key),
      proxy: proxy,
      // 内联结果会把全部图片的 base64 塞进一个响应体，几十 MB 很常见；
      // 60 秒走代理极易半途超时，表现为「流量走了一堆但一张图没到手」。
      timeoutMs: 300000,
    );
    if (!r.ok) throw Exception(_fmtErr(r));

    final body = r.jsonBody as Map?;
    if (body == null) throw Exception('Batch 查询响应不是合法 JSON');

    // 统一交给纯 Dart 解析器：处理 BATCH_STATE_* 前缀、metadata.state 位置、
    // 以及 inlinedResponses 的双重嵌套（REST 上并不存在 dest）。
    final parsed = BatchResponseParser.parse(body);
    final state = parsed.state;

    if (parsed.isFailed) {
      final errNode = body['error'];
      final msg = (errNode is Map ? errNode['message'] : errNode)?.toString() ??
          state;
      throw Exception('Batch 任务结束于 $state：$msg');
    }
    if (!parsed.isSucceeded) return null;

    // 输出走文件时（提交未用 inline 或服务端改走文件），明确报错而不是静默空手。
    if (parsed.responsesFile != null && parsed.images.isEmpty) {
      throw Exception(
        'Batch 结果输出到文件（${parsed.responsesFile}），当前版本仅支持内联结果收取',
      );
    }

    final rawItems = <({String? b64, String? url, String mime})>[
      for (final img in parsed.images) (b64: img.b64, url: img.url, mime: img.mime),
    ];
    if (rawItems.isEmpty) {
      // 逐条请求失败（如安全策略拦截）时，把真实原因抛出来，别只说「没返回图片」
      if (parsed.itemErrors.isNotEmpty) {
        throw Exception('Batch 全部 ${parsed.itemErrors.length} 条请求失败：'
            '${parsed.itemErrors.take(3).join(' | ')}');
      }
      return (results: <MediaResult>[], state: state);
    }

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final out = <MediaResult>[];
    for (var i = 0; i < rawItems.length; i++) {
      final item = rawItems[i];
      var mime = item.mime;
      final ext = mime.contains('webp')
          ? 'webp'
          : (mime.contains('jpeg') || mime.contains('jpg') ? 'jpg' : 'png');
      final path = await AppStorage.allocMediaPath(ext);
      if (item.b64 != null) {
        await File(path).writeAsBytes(base64Decode(item.b64!), flush: true);
      } else if (item.url != null) {
        final dl = await RustHttpClient.downloadFile(
          url: item.url!,
          savePath: path,
          headers: _authHeaders(ProviderId.gemini, cfg.key),
          proxy: proxy,
        );
        if (!dl.ok) throw Exception(dl.error ?? '下载 Batch 图片失败');
        if (dl.mime != null && dl.mime!.startsWith('image/')) mime = dl.mime!;
      }
      out.add(MediaResult(
        kind: TaskKind.image,
        platform: job.platform,
        model: job.model,
        prompt: job.prompt,
        filePath: path,
        mime: mime,
        costText: 'Batch 5 折',
        createdAt: nowMs + i,
      ));
    }
    return (results: out, state: state);
  }

  /// Gemini 图像模型支持的 image_size 档位；不支持或模型无该参数时返回 null（不发送）。
  /// 依据官方 image-generation 文档：
  /// - gemini-2.5-flash-image：无 imageSize 参数
  /// - gemini-3.1-flash-lite-image：仅 1K
  /// - gemini-3-pro-image：1K/2K/4K（不含 512）
  /// - gemini-3.1-flash-image / gemini-nano-banana-2.1：512/1K/2K/4K
  static String? geminiImageSize(String model, String res) {
    final m = model.toLowerCase();
    if (res.isEmpty || res == 'custom') return null;
    if (m.contains('2.5-flash-image')) return null;
    // 官方明确：8K 仅 Gemini Nano Banana 3 支持
    if (res == '8K') return m.contains('nano-banana-3') ? res : null;
    if (m.contains('flash-lite-image')) return res == '1K' ? res : null;
    // 官方明确：512 仅 Gemini 3.1 Flash Image 支持，
    // Nano Banana 3 / Nano Banana 2.1 / Pro 传了都会 400，故不发。
    if (m.contains('nano-banana-3')) return res == '512' ? null : res;
    if (m.contains('nano-banana-2.1')) return res == '512' ? null : res;
    if (m.contains('3-pro-image')) return res == '512' ? null : res;
    return res;
  }

  /// Veo 官方 durationSeconds 只接受 "4"/"6"/"8"；
  /// 1080p / 4k 必须 8 秒。
  static String _veoDuration(String raw, String res) {
    final v = int.tryParse(raw) ?? 8;
    final d = v <= 4 ? 4 : (v <= 6 ? 6 : 8);
    return ((res == '1080p' || res == '4k') ? 8 : d).toString();
  }

  /// Omni 官方建议先靠自然语言推断模式，task 仅作 fallback。
  /// 只在输入数量明确指向某种模式时下发：
  /// - 1 张图 → image_to_video
  /// - ≥3 张图 → reference_to_video
  /// - 0 张（文生视频）或 2 张（官方首尾帧插值）→ 不下发，交给模型推断
  static String? _omniTaskFor(int imageCount) {
    if (imageCount == 1) return 'image_to_video';
    if (imageCount >= 3) return 'reference_to_video';
    return null;
  }

  /// 只从 Interactions 的 model_output 步骤取图，跳过 thought（思考过程生成的临时图）。
  static void collectInteractionImages(
    dynamic body,
    List<({String? b64, String? url, String mime})> out,
  ) {
    if (body is! Map) return;
    final steps = body['steps'];
    if (steps is! List) {
      // 结构异常时退回通用解析
      _collectAnyImages(body, out);
      return;
    }
    for (final s in steps) {
      if (s is! Map || s['type'] != 'model_output') continue;
      final content = s['content'];
      if (content is! List) continue;
      for (final c in content) {
        if (c is! Map || c['type'] != 'image') continue;
        final data = c['data'];
        final uri = c['uri']?.toString();
        final mime = (c['mime_type'] ?? c['mimeType'] ?? 'image/png').toString();
        if (data is String && data.isNotEmpty) {
          out.add((b64: data, url: null, mime: mime));
        } else if (uri != null && uri.isNotEmpty) {
          out.add((b64: null, url: uri, mime: mime));
        }
      }
    }
  }

  /// 递归从任意 JSON 结构里捞出图片（兼容 inlineData / inline_data / image 三种写法）
  static void _collectAnyImages(dynamic node, List<({String? b64, String? url, String mime})> out) {
    if (node is List) {
      for (final e in node) {
        _collectAnyImages(e, out);
      }
      return;
    }
    if (node is! Map) return;
    for (final entry in node.entries) {
      final k = entry.key.toString();
      final v = entry.value;
      if ((k == 'inlineData' || k == 'inline_data' || k == 'image') && v is Map) {
        final data = v['data'];
        final mime = (v['mimeType'] ?? v['mime_type'] ?? 'image/png').toString();
        if (data is String && data.isNotEmpty) {
          out.add((b64: data, url: null, mime: mime));
          continue;
        }
      }
      if (v is Map || v is List) _collectAnyImages(v, out);
    }
  }

  static void _collectDataList(dynamic data, List<({String? b64, String? url, String mime})> out) {
    if (data is! List) return;
    for (final it in data) {
      if (it is! Map) continue;
      if (it['b64_json'] != null) {
        out.add((b64: it['b64_json'].toString(), url: null, mime: 'image/png'));
      } else if (it['url'] != null) {
        out.add((b64: null, url: it['url'].toString(), mime: 'image/png'));
      } else if (it['image'] != null) {
        out.add((b64: it['image'].toString(), url: null, mime: 'image/png'));
      }
    }
  }

  static void _collectChatImages(dynamic body, List<({String? b64, String? url, String mime})> out) {
    final msg = (body as Map?)?['choices']?[0]?['message'] as Map? ?? {};
    final mmc = msg['multi_mod_content'];
    if (mmc is List) {
      for (final it in mmc) {
        if (it is! Map) continue;
        final inl = it['inline_data'] ?? it['inlineData'];
        if (inl is Map && inl['data'] != null) {
          out.add((
            b64: inl['data'].toString(),
            url: null,
            mime: (inl['mime_type'] ?? inl['mimeType'] ?? 'image/png').toString(),
          ));
        }
      }
    }
    final imgs = msg['images'];
    if (imgs is List) {
      for (final im in imgs) {
        final u = im is String ? im : (im is Map ? (im['image_url']?['url'] ?? im['url'] ?? '').toString() : '');
        _pushUrlOrData(u, out);
      }
    }
    final content = msg['content'];
    final text = content is String
        ? content
        : (content is List ? content.whereType<Map>().map((c) => c['text']?.toString() ?? '').join('\n') : '');
    final re = RegExp(r'!\[[^\]]*\]\((data:image/[^)\s]+|https?://[^)\s]+)\)');
    for (final m in re.allMatches(text)) {
      _pushUrlOrData(m.group(1) ?? '', out);
    }
    if (out.isEmpty && text.startsWith('data:image')) {
      _pushUrlOrData(text.trim(), out);
    }
  }

  static void _pushUrlOrData(String u, List<({String? b64, String? url, String mime})> out) {
    if (u.isEmpty) return;
    if (u.startsWith('data:')) {
      final m = RegExp(r'^data:(image/[^;]+);base64,(.+)$', dotAll: true).firstMatch(u);
      if (m != null) {
        out.add((b64: m.group(2)!, url: null, mime: m.group(1)!));
      }
    } else {
      out.add((b64: null, url: u, mime: 'image/png'));
    }
  }

  /* ═══════════ 视频生成（提交 + 轮询 + 落盘） ═══════════ */
  static Future<VideoJob> submitVideo({
    required ProviderId id,
    required ProviderConfig cfg,
    required ProxySettings proxy,
    required GenVideoParams p,
  }) async {
    final base = _cleanBase(cfg.baseUrl);
    if (id == ProviderId.gemini) {
      final mLower = p.model.toLowerCase();
      if (mLower.startsWith('veo')) {
        final inst = <String, dynamic>{'prompt': p.prompt};
        if (p.refPaths.isNotEmpty) {
          final f = await _readFileB64(p.refPaths.first);
          inst['image'] = {'mimeType': f.mime, 'bytesBase64Encoded': f.b64};
          if (p.refPaths.length >= 2) {
            final f2 = await _readFileB64(p.refPaths[1]);
            inst['lastFrame'] = {'mimeType': f2.mime, 'bytesBase64Encoded': f2.b64};
          }
        }
        final veoRes = (p.res == '720p' || p.res == '1080p' || p.res == '4k') ? p.res : '';
        final params = <String, dynamic>{
          if (p.ratio == '16:9' || p.ratio == '9:16') 'aspectRatio': p.ratio,
          if (veoRes.isNotEmpty) 'resolution': veoRes,
          'durationSeconds': _veoDuration(p.dur, veoRes),
        };
        final r = await RustHttpClient.request(
          method: 'POST',
          url: '$base/models/${p.model}:predictLongRunning',
          headers: _authHeaders(id, cfg.key, jsonBody: true),
          body: jsonEncode({
            'instances': [inst],
            if (params.isNotEmpty) 'parameters': params,
          }),
          proxy: proxy,
          timeoutMs: 180000,
        );
        if (!r.ok || (r.jsonBody as Map?)?['name'] == null) throw Exception(_fmtErr(r));
        final opName = (r.jsonBody as Map)['name'].toString();
        return VideoJob(id: opName, pollUrl: '$base/$opName', mode: 'gemini_veo');
      }

      // Gemini Omni Flash (Interactions API)
      final input = <Map<String, dynamic>>[];
      for (final rp in p.refPaths) {
        final f = await _readFileB64(rp);
        input.add({'type': 'image', 'data': f.b64, 'mime_type': f.mime});
      }
      input.add({'type': 'text', 'text': p.prompt});

      final rf = <String, dynamic>{
        'type': 'video',
        'delivery': 'uri',
        if (p.ratio == '16:9' || p.ratio == '9:16') 'aspect_ratio': p.ratio,
        if (p.res == '360p' || p.res == '720p' || p.res == '1080p' || p.res == '4k')
          'resolution': p.res,
        // Omni 官方范围 3–15 秒；首尾帧插值（2 张图）限制 3–10 秒
        if (p.dur.isNotEmpty)
          'duration': '${(int.tryParse(p.dur) ?? 10).clamp(3, p.refPaths.length == 2 ? 10 : 15)}s',
      };
      final omniTask = _omniTaskFor(p.refPaths.length);
      final body = <String, dynamic>{
        'model': p.model,
        'input': input,
        'response_format': rf,
        'background': true,
        'store': true,
        'stream': false,
        if (omniTask != null)
          'generation_config': {
            'video_config': {'task': omniTask}
          },
      };
      final r = await RustHttpClient.request(
        method: 'POST',
        url: '$base/interactions',
        headers: _authHeaders(id, cfg.key, jsonBody: true),
        body: jsonEncode(body),
        proxy: proxy,
        timeoutMs: 180000,
      );
      if (!r.ok) throw Exception(_fmtErr(r));
      final b = r.jsonBody as Map? ?? {};
      final iid = b['id']?.toString() ?? '';
      if (iid.isEmpty) throw Exception('Interactions 未返回任务 ID');
      return VideoJob(
        id: iid,
        pollUrl: '$base/interactions/$iid',
        mode: 'gemini_interactions',
      );
    }

    if (id == ProviderId.openrouter) {
      final refUrls = [for (final rp in p.refPaths) await _readFileDataUrl(rp)];
      final body = <String, dynamic>{
        'model': p.model,
        'prompt': p.prompt,
      };
      if (refUrls.length == 1) {
        body['frame_images'] = [
          {
            'type': 'image_url',
            'image_url': {'url': refUrls[0]},
            'frame_type': 'first_frame',
          }
        ];
      } else if (refUrls.length == 2 && p.ratio != '9:16') {
        body['frame_images'] = [
          {
            'type': 'image_url',
            'image_url': {'url': refUrls[0]},
            'frame_type': 'first_frame',
          },
          {
            'type': 'image_url',
            'image_url': {'url': refUrls[1]},
            'frame_type': 'last_frame',
          },
        ];
      } else if (refUrls.isNotEmpty) {
        body['input_references'] = refUrls.map((u) => {'type': 'image_url', 'image_url': {'url': u}}).toList();
      }
      if (p.ratio.isNotEmpty && p.ratio != 'custom') body['aspect_ratio'] = p.ratio;
      if (p.wh != null && (p.ratio == 'custom' || p.res == 'custom')) {
        body['size'] = '${p.wh![0]}x${p.wh![1]}';
      }
      if (p.dur.isNotEmpty) body['duration'] = int.tryParse(p.dur) ?? 5;
      if (orVidRes.contains(p.res)) body['resolution'] = p.res;

      final r = await RustHttpClient.request(
        method: 'POST',
        url: '$base/videos',
        headers: _authHeaders(id, cfg.key, jsonBody: true),
        body: jsonEncode(body),
        proxy: proxy,
        timeoutMs: 180000,
      );
      if (!r.ok || (r.jsonBody as Map?)?['id'] == null) throw Exception(_fmtErr(r));
      final b = r.jsonBody as Map;
      final vid = b['id'].toString();
      return VideoJob(
        id: vid,
        pollUrl: b['polling_url']?.toString() ?? '$base/videos/$vid',
        mode: 'openrouter',
      );
    }

    // AIHubMix Sora 兼容 /videos
    final body = <String, dynamic>{
      'model': p.model,
      'prompt': p.prompt,
      if (p.refPaths.isNotEmpty) 'input_reference': await _readFileDataUrl(p.refPaths.first),
      if (p.wh != null) 'size': '${p.wh![0]}x${p.wh![1]}',
      if (p.dur.isNotEmpty) 'seconds': p.dur,
    };
    final r = await RustHttpClient.request(
      method: 'POST',
      url: '$base/videos',
      headers: _authHeaders(id, cfg.key, jsonBody: true),
      body: jsonEncode(body),
      proxy: proxy,
      timeoutMs: 180000,
    );
    if (!r.ok || (r.jsonBody as Map?)?['id'] == null) throw Exception(_fmtErr(r));
    final vid = (r.jsonBody as Map)['id'].toString();
    return VideoJob(id: vid, pollUrl: '$base/videos/$vid', mode: 'sora');
  }

  static Future<VideoPollResult> pollVideo({
    required ProviderId id,
    required ProviderConfig cfg,
    required ProxySettings proxy,
    required VideoJob job,
  }) async {
    final r = await RustHttpClient.request(
      method: 'GET',
      url: job.pollUrl,
      headers: _authHeaders(id, cfg.key),
      proxy: proxy,
      timeoutMs: 60000,
    );
    if (r.status == 0) return const VideoPollResult(status: 'pending');
    if (!r.ok) return VideoPollResult(status: 'failed', error: _fmtErr(r));
    final b = r.jsonBody as Map? ?? {};

    if (job.mode == 'gemini_veo') {
      if (b['done'] != true) return const VideoPollResult(status: 'pending');
      if (b['error'] != null) {
        return VideoPollResult(status: 'failed', error: (b['error'] as Map)['message']?.toString() ?? jsonEncode(b['error']));
      }
      final uri = b['response']?['generateVideoResponse']?['generatedSamples']?[0]?['video']?['uri']?.toString();
      if (uri == null || uri.isEmpty) {
        return const VideoPollResult(status: 'failed', error: 'Veo 返回完成但缺少视频地址');
      }
      return VideoPollResult(status: 'completed', url: uri, costText: _extractCostText(b));
    }

    if (job.mode == 'gemini_interactions') {
      final st = b['status']?.toString() ?? 'in_progress';
      if (st == 'failed' || st == 'cancelled' || st == 'incomplete') {
        final errs = b['errors'] as List?;
        final errMsg = (errs != null && errs.isNotEmpty && errs.first is Map)
            ? (errs.first as Map)['message']?.toString()
            : (st == 'incomplete' ? '任务结束但结果不完整' : '任务失败');
        return VideoPollResult(status: 'failed', error: errMsg);
      }
      // 官方还有 requires_action / requires_continuation 两种需要继续请求的终态；
      // 当前客户端未实现续跑，直接按失败收口，避免无限 pending。
      if (st == 'requires_action' || st == 'requires_continuation') {
        return VideoPollResult(
          status: 'failed',
          error: '任务需要继续请求（$st），当前版本未实现自动续跑',
        );
      }
      if (st != 'completed') return VideoPollResult(status: st);

      final steps = b['steps'] as List? ?? [];
      for (final s in steps.reversed) {
        if (s is! Map || s['type'] != 'model_output') continue;
        final content = s['content'] as List? ?? [];
        for (final c in content) {
          if (c is Map && c['type'] == 'video') {
            final uri = c['uri']?.toString();
            final data = c['data']?.toString();
            if (uri != null && uri.isNotEmpty) {
              return VideoPollResult(status: 'completed', url: uri, costText: _extractCostText(b));
            }
            if (data != null && data.isNotEmpty) {
              return VideoPollResult(status: 'completed', inlineB64: data, costText: _extractCostText(b));
            }
          }
        }
      }
      return const VideoPollResult(status: 'failed', error: 'Interaction 完成但未解析到视频内容');
    }

    // OpenRouter / Sora
    final st = b['status']?.toString() ?? 'pending';
    if (st == 'completed') {
      final unsigned = b['unsigned_urls'] as List?;
      final signed = b['signed_urls'] as List?;
      final url = (unsigned != null && unsigned.isNotEmpty)
          ? unsigned.first.toString()
          : ((signed != null && signed.isNotEmpty) ? signed.first.toString() : '${job.pollUrl}/content');
      return VideoPollResult(status: 'completed', url: url, costText: _extractCostText(b));
    }
    if (st == 'failed' || st == 'cancelled') {
      final err = b['error'];
      return VideoPollResult(
        status: st,
        error: err is Map ? err['message']?.toString() : err?.toString(),
      );
    }
    return VideoPollResult(status: st);
  }

  static Future<MediaResult> downloadVideoResult({
    required ProviderId id,
    required ProviderConfig cfg,
    required ProxySettings proxy,
    required GenVideoParams params,
    required VideoPollResult poll,
  }) async {
    final path = await AppStorage.allocMediaPath('mp4');
    if (poll.inlineB64 != null) {
      await File(path).writeAsBytes(base64Decode(poll.inlineB64!), flush: true);
    } else if (poll.url != null) {
      final dl = await RustHttpClient.downloadFile(
        url: poll.url!,
        savePath: path,
        headers: _authHeaders(id, cfg.key),
        proxy: proxy,
        timeoutMs: 300000,
      );
      if (!dl.ok) throw Exception(dl.error ?? '视频下载失败');
    } else {
      throw Exception('视频地址为空');
    }
    return MediaResult(
      kind: TaskKind.video,
      platform: id.label,
      model: params.model,
      prompt: params.prompt,
      filePath: path,
      mime: 'video/mp4',
      costText: poll.costText,
      createdAt: DateTime.now().millisecondsSinceEpoch,
    );
  }
}
