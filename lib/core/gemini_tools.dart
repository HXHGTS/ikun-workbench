/// Gemini 官方自带工具的请求构造（纯 Dart，可脱离 Flutter 实跑测试）。
///
/// 依据官方文档：
/// - Interactions API：`tools: [{"type": "google_search"}, {"type": "url_context"}]`
///   https://ai.google.dev/gemini-api/docs/google-search
/// - 经典 :generateContent：`tools: [{"googleSearch": {}}, {"urlContext": {}}]`
///   https://docs.cloud.google.com/gemini/platform/models/tools/url-context
///
/// 计费要点（必须清楚）：
/// - Gemini 3+ 的 Google 搜索按**每次搜索查询**计费：$14 / 1000 次，
///   每月赠送 5000 次；付费层另有 1500 请求/天限制。
/// - 一次 prompt 可能触发多条查询（模型自行拆分），就计多次。
/// - URL context 不额外收搜索费，但抓回的内容按输入 token 计费。
///
/// Grounding with Google Image Search（Preview）：
/// - 让模型检索真实网络图片作为视觉参考，适合「画当前某地实景」类需求。
/// - 仅以下模型支持：gemini-nano-banana-3 / gemini-nano-banana-2.1 /
///   gemini-3.1-flash-image。
/// - 两种接口的 searchTypes 形态不同（照抄会 400）：
///   · Interactions：`{"type":"google_search","search_types":["web_search","image_search"]}`
///   · :generateContent：`{"googleSearch":{"searchTypes":{"imageSearch":{},
///     "webSearch":{}}}}`
/// - 合规硬要求：若展示模型检索到的源图，必须提供**单击直达原网页**的链接
///   （不是图片文件地址），不得用中间查看器包裹。本实现对来源 URL 原样保留，
///   由界面直接展示，避免违规。
library;

class GeminiTools {
  /// 官方文档明确支持 Google 搜索接地的图像模型（小写比较）。
  ///
  /// 依据 Grounding with Google Search 的 Supported models 列表：
  /// Gemini Nano Banana 3 / Gemini Nano Banana 2.1 / Gemini 3 Pro Image /
  /// Gemini 3.1 Flash Image 均在列。
  /// `gemini-2.5-flash-image` 已弃用且未列入，故不放行，避免 400。
  static const Set<String> searchCapableImageModels = <String>{
    'gemini-nano-banana-3',
    'gemini-nano-banana-2.1',
    'gemini-3-pro-image',
    'gemini-3.1-flash-image',
  };

  /// 官方明确的 Grounding with Google Image Search 支持模型（Preview）。
  /// 三个之外一律不放行，避免 400。
  static const Set<String> imageSearchCapableModels = <String>{
    'gemini-nano-banana-3',
    'gemini-nano-banana-2.1',
    'gemini-3.1-flash-image',
  };

  /// 该模型是否支持图片搜索接地（比 web search 白名单更窄）。
  static bool supportsImageSearch(String model) {
    final m = model.trim().toLowerCase();
    if (m.isEmpty) return false;
    if (imageSearchCapableModels.contains(m)) return true;
    // 允许 -preview 等后缀变体，但不放行 2.5
    if (m.contains('2.5-flash-image')) return false;
    return m.contains('nano-banana-3') ||
        m.contains('nano-banana-2.1') ||
        m.contains('3.1-flash-image');
  }

  /// 该图像模型是否支持 Google 搜索接地。
  static bool supportsWebSearch(String model) {
    final m = model.trim().toLowerCase();
    if (m.isEmpty) return false;
    if (searchCapableImageModels.contains(m)) return true;
    // 允许带后缀的变体（如 -preview），但明确排除已弃用的 2.5
    if (m.contains('2.5-flash-image')) return false;
    return m.contains('nano-banana-3') ||
        m.contains('nano-banana-2.1') ||
        m.contains('3-pro-image') ||
        m.contains('3.1-flash-image');
  }

  /// 该图像模型能否走 Interactions API。
  /// Imagen 只支持 :predict；Nano Banana / Gemini 图像模型均支持。
  static bool supportsInteractionsImage(String model) {
    final m = model.trim().toLowerCase();
    if (m.isEmpty || m.startsWith('imagen')) return false;
    return m.contains('nano-banana') ||
        m.contains('-image') ||
        m.contains('gemini-image');
  }

  /// 只验证 URL 语法，不代表目标可访问、可信或存在。
  static List<String> validHttpUrls(String text) {
    final result = <String>[];
    final pattern = RegExp(r'https?://[^\s<>"\u4e00-\u9fff]+', caseSensitive: false);
    for (final match in pattern.allMatches(text)) {
      final value = match.group(0)!.replaceFirst(RegExp(r'[，。！？、；：,.!?;:）)】\]]+$'), '');
      final uri = Uri.tryParse(value);
      if (uri == null || !uri.hasAuthority || uri.host.isEmpty ||
          (uri.scheme.toLowerCase() != 'http' && uri.scheme.toLowerCase() != 'https') ||
          uri.userInfo.isNotEmpty) continue;
      final host = uri.host;
      if (!host.contains(':')) {
        final labels = host.split('.');
        if (labels.any((label) => label.isEmpty ||
            !RegExp(r'^[a-zA-Z0-9](?:[a-zA-Z0-9-]*[a-zA-Z0-9])?$').hasMatch(label))) continue;
      }
      try {
        if (uri.hasPort && (uri.port < 1 || uri.port > 65535)) continue;
      } on FormatException {
        continue;
      }
      result.add(value);
    }
    return result;
  }

  /// prompt 里是否出现了 http(s) 链接（决定要不要挂 url_context）。
  ///
  /// 官方限制：单次最多分析 20 个 URL；不支持 YouTube、Google Workspace、
  /// 音视频文件与付费墙内容。这里只做「有没有链接」的粗判，
  /// 具体能否抓取由服务端校验并在响应里回报状态。
  static bool containsUrl(String prompt) {
    if (prompt.isEmpty) return false;
    return RegExp(r'https?://\S+', caseSensitive: false).hasMatch(prompt);
  }

  /// 统计 prompt 中的 URL 数量（官方上限 20）。
  static int countUrls(String prompt) {
    if (prompt.isEmpty) return 0;
    return RegExp(r'https?://\S+', caseSensitive: false)
        .allMatches(prompt)
        .length;
  }

  /// 提示词优化专用：只在 Gemini 官方生图提示词优化时调用。
  static List<Map<String, dynamic>> forPromptOptimization({
    required String prompt,
    required bool webSearchEnabled,
  }) => forGenerateContent(
        webSearch: webSearchEnabled,
        urlContext: containsUrl(prompt),
      );

  /// Interactions API 的 tools 数组。
  ///
  /// imageSearch 通过 `search_types` **数组**声明；
  /// 两者都不开时不下发 `search_types`（等价于默认 web_search）。
  static List<Map<String, dynamic>> forInteraction({
    required bool webSearch,
    required bool urlContext,
    bool imageSearch = false,
  }) {
    final tools = <Map<String, dynamic>>[];
    if (webSearch || imageSearch) {
      final types = <String>[
        if (webSearch) 'web_search',
        if (imageSearch) 'image_search',
      ];
      tools.add({
        'type': 'google_search',
        'search_types': types,
      });
    }
    if (urlContext) tools.add({'type': 'url_context'});
    return tools;
  }

  /// 经典 :generateContent 的 tools 数组（camelCase 字段名）。
  ///
  /// imageSearch 通过 `searchTypes` **对象**声明（与 Interactions 的数组形态不同）：
  /// `{"googleSearch":{"searchTypes":{"imageSearch":{},"webSearch":{}}}}`
  static List<Map<String, dynamic>> forGenerateContent({
    required bool webSearch,
    required bool urlContext,
    bool imageSearch = false,
  }) {
    final tools = <Map<String, dynamic>>[];
    if (webSearch || imageSearch) {
      if (imageSearch) {
        tools.add({
          'googleSearch': {
            'searchTypes': {
              if (imageSearch) 'imageSearch': <String, dynamic>{},
              if (webSearch) 'webSearch': <String, dynamic>{},
            },
          },
        });
      } else {
        // 只开 web search 时保持最简形态，等价于默认行为
        tools.add({'googleSearch': <String, dynamic>{}});
      }
    }
    if (urlContext) tools.add({'urlContext': <String, dynamic>{}});
    return tools;
  }

  /// 综合决策：返回本次请求实际要挂的工具。
  ///
  /// 规则：
  /// - webSearch 仅在用户显式开启**且**模型支持时才挂；
  /// - urlContext 仅在 prompt 里确有 URL 时才挂（否则纯属浪费）。
  static ({bool webSearch, bool urlContext, bool imageSearch}) decide({
    required String model,
    required String prompt,
    required bool webSearchEnabled,
    bool imageSearchEnabled = false,
  }) {
    final canSearch = webSearchEnabled && supportsWebSearch(model);
    // 图片搜索白名单更窄，且必须显式开启：它是 Preview 能力，
    // 且会把检索到的源图作为视觉参考，可能影响生成风格。
    final canImage = imageSearchEnabled && supportsImageSearch(model);
    final hasUrl = containsUrl(prompt);
    return (
      webSearch: canSearch,
      urlContext: hasUrl,
      imageSearch: canImage,
    );
  }
}
