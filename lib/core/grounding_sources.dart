/// 解析 Gemini 接地响应里的来源信息（纯 Dart，可实跑测试）。
///
/// 官方合规硬要求（Grounding with Google Image Search）：
/// - **来源署名**：必须提供指向「包含该图片的网页」的链接（即 sourceUri，
///   不是 imageUri 图片直链），且要让用户识别出这是链接。
/// - **直达**：若展示源图，必须能单击直达原网页，不得经过中间查看器。
///
/// 因此这里把 sourceUri / imageUri 分清楚，界面只拿 sourceUri 做可点击入口，
/// imageUri 仅作缩略展示用。
library;

/// 一条接地来源。
class GroundingSource {
  /// 来源网页地址（用于署名与直达，合规必需）。
  final String? sourceUri;

  /// 图片直链（可选，仅用于展示缩略图，不能替代 sourceUri）。
  final String? imageUri;

  /// 网页地址（web chunk 用），与 sourceUri 同义。
  final String? webUri;

  final String? title;
  final String? domain;

  /// 是否为图片来源（image chunk）。
  final bool isImage;

  const GroundingSource({
    this.sourceUri,
    this.imageUri,
    this.webUri,
    this.title,
    this.domain,
    this.isImage = false,
  });

  /// 可点击跳转的目标：图片源优先 sourceUri，网页源用 webUri。
  String? get clickableUri => sourceUri ?? webUri;

  bool get hasLink => (clickableUri ?? '').isNotEmpty;
}

/// 一次接地结果。
class GroundingResult {
  final List<String> webSearchQueries;
  final List<String> imageSearchQueries;
  final List<GroundingSource> sources;

  const GroundingResult({
    this.webSearchQueries = const [],
    this.imageSearchQueries = const [],
    this.sources = const [],
  });

  bool get isEmpty =>
      webSearchQueries.isEmpty && imageSearchQueries.isEmpty && sources.isEmpty;

  /// 有可署名的来源（合规展示依据）。
  bool get hasAttribution => sources.any((s) => s.hasLink);
}

class GroundingParser {
  /// 从一次响应体里抽取接地来源。
  ///
  /// 兼容三种容器：
  /// - :generateContent → `candidates[].groundingMetadata`
  /// - Interactions → `steps[].result[]`（google_search_result）或顶层 metadata
  /// - 任意深度兜底查找 `groundingMetadata`
  static GroundingResult parse(dynamic body) {
    final metas = <Map>[];
    _collectGroundingMetadata(body, metas, depth: 0);

    final webQ = <String>[];
    final imgQ = <String>[];
    final sources = <GroundingSource>[];

    for (final m in metas) {
      for (final q in _asStringList(m['webSearchQueries'] ?? m['web_search_queries'])) {
        if (!webQ.contains(q)) webQ.add(q);
      }
      for (final q in _asStringList(m['imageSearchQueries'] ?? m['image_search_queries'])) {
        if (!imgQ.contains(q)) imgQ.add(q);
      }
      for (final chunk in _asList(m['groundingChunks'] ?? m['grounding_chunks'])) {
        if (chunk is! Map) continue;
        final img = chunk['image'];
        if (img is Map) {
          final s = GroundingSource(
            sourceUri: _str(img['sourceUri'] ?? img['source_uri']),
            imageUri: _str(img['imageUri'] ?? img['image_uri']),
            title: _str(img['title']),
            domain: _str(img['domain']),
            isImage: true,
          );
          if (s.hasLink || (s.imageUri ?? '').isNotEmpty) sources.add(s);
          continue;
        }
        final web = chunk['web'];
        if (web is Map) {
          final s = GroundingSource(
            webUri: _str(web['uri']),
            title: _str(web['title']),
            domain: _str(web['domain']),
          );
          if (s.hasLink) sources.add(s);
        }
      }
    }

    return GroundingResult(
      webSearchQueries: webQ,
      imageSearchQueries: imgQ,
      sources: sources,
    );
  }

  /// 深度查找所有 groundingMetadata 节点（去重靠调用方逻辑）。
  static void _collectGroundingMetadata(dynamic node, List<Map> out, {required int depth}) {
    if (depth > 12 || node == null) return;
    if (node is List) {
      for (final e in node) {
        _collectGroundingMetadata(e, out, depth: depth + 1);
      }
      return;
    }
    if (node is! Map) return;

    final direct = node['groundingMetadata'] ?? node['grounding_metadata'];
    if (direct is Map) out.add(direct);

    for (final v in node.values) {
      if (v is Map || v is List) {
        _collectGroundingMetadata(v, out, depth: depth + 1);
      }
    }
  }

  static List _asList(dynamic v) => v is List ? v : const [];

  static List<String> _asStringList(dynamic v) {
    if (v is! List) return const [];
    return [
      for (final e in v)
        if (e != null && e.toString().trim().isNotEmpty) e.toString().trim(),
    ];
  }

  static String? _str(dynamic v) {
    if (v == null) return null;
    final s = v.toString().trim();
    return s.isEmpty ? null : s;
  }
}
