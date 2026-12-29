import 'dart:convert';

/// Synchronous image protocols, not the similarly named video models.
const astraFlowExtraImageModels = <String>[
  'grok-imagine-image',
  'grok-imagine-image-quality',
  'minimax-h3-image',
  'flux-kontext-pro',
];

/// [path] is relative to a configured base URL ending in /v1.
class AstraFlowExtraRequest {
  final String path;
  final Map<String, dynamic> body;
  const AstraFlowExtraRequest(this.path, this.body);
}

/// Build JSON only. The caller is responsible for I/O and authentication.
///
/// [references] are data URLs already read by the caller. AstraFlow documents
/// Grok and MiniMax edit inputs as image URLs, but does not explicitly promise
/// data URL acceptance; their use here should be verified against the service.
/// Flux expects raw Base64, so its data URL prefix is removed.
///
/// Docs: https://astraflow.ucloud.cn/reference/modelverse-api-protocol/image/x-ai/grok-imagine/create-grok-imagine-image-generation
/// https://astraflow.ucloud.cn/reference/modelverse-api-protocol/image/mini-max/minimax-h3-image/create-mini-max-h3-image-edit
/// https://astraflow.ucloud.cn/en-us/reference/modelverse-api-protocol/image/black-forest-labs/flux-kontext-pro/flux-kontext-pro-image-generation-edit
AstraFlowExtraRequest buildAstraFlowExtraImageRequest({
  required String model,
  required String prompt,
  List<String> references = const [],
  String ratio = '',
  List<int>? wh,
  String res = '',
  String effort = '',
  bool transparent = false,
  int n = 1,
  bool webSearch = false,
  bool urlContext = false,
  bool imageSearch = false,
  bool asynchronous = false,
}) {
  final id = model.trim().toLowerCase();
  if (!astraFlowExtraImageModels.contains(id)) {
    throw ArgumentError('不支持的 AstraFlow 图片模型: $model');
  }
  if (prompt.trim().isEmpty) throw ArgumentError('提示词不能为空');
  if (id == 'minimax-h3-image' && prompt.runes.length > 32000) {
    throw ArgumentError('MiniMax 提示词不能超过 32000 字符');
  }
  if (transparent || effort.isNotEmpty || webSearch || urlContext || imageSearch || asynchronous) {
    throw ArgumentError('该模型不支持所选透明背景、质量、搜索或异步选项');
  }
  if (n < 1 || n > 10) throw ArgumentError('图片数量必须为 1–10');
  final flux = id == 'flux-kontext-pro';
  final mini = id == 'minimax-h3-image';
  if (flux && n != 1) throw ArgumentError('Flux Kontext Pro 每次仅支持一张图片');
  if (references.length > (flux ? 4 : mini ? 16 : 10)) {
    throw ArgumentError('参考图数量超过支持上限');
  }
  final rawRefs = references.map(_astraExtraBase64).toList();
  final body = <String, dynamic>{'prompt': prompt};
  if (!flux) {
    body['model'] = id;
    body['n'] = n;
  }
  final aspect = ratio.trim();
  if (wh != null && (wh.length != 2 || wh[0] <= 0 || wh[1] <= 0)) {
    throw ArgumentError('图片尺寸无效');
  }
  if (wh != null && aspect.isNotEmpty && aspect != 'custom') {
    throw ArgumentError('不能同时指定像素尺寸和比例');
  }
  if (aspect == 'custom' && wh == null) throw ArgumentError('自定义尺寸缺少宽高');
  if (!mini && wh != null) throw ArgumentError('该模型不支持精确像素尺寸');
  if (aspect.isNotEmpty && aspect != 'custom') {
    final match = RegExp(r'^([1-9][0-9]*):([1-9][0-9]*)$').firstMatch(aspect);
    if (match == null) throw ArgumentError('图片比例无效');
    final a = int.tryParse(match[1]!);
    final b = int.tryParse(match[2]!);
    if (a == null || b == null || a > 10000 || b > 10000) throw ArgumentError('图片比例无效');
    if (flux && (a * 9 > b * 21 || b * 9 > a * 21)) {
      throw ArgumentError('Flux 比例须介于 9:21 和 21:9');
    }
    if (!flux && !mini && !const {'1:1', '3:4', '4:3', '9:16', '16:9'}.contains(aspect)) {
      throw ArgumentError('Grok 比例未在已核实的支持列表中');
    }
    body['aspect_ratio'] = aspect;
  }
  if (wh != null) {
    if (res.isNotEmpty && res != 'custom') throw ArgumentError('不能同时指定像素尺寸和分辨率档位');
    body['size'] = '${wh[0]}x${wh[1]}';
  } else if (res.isNotEmpty) {
    if (res == 'custom') throw ArgumentError('自定义尺寸缺少宽高');
    final r = res.toUpperCase();
    if (flux || !(mini ? const {'1K', '2K', '4K'} : const {'1K', '2K'}).contains(r)) {
      throw ArgumentError('该模型不支持所选分辨率');
    }
    body[mini ? 'area' : 'size'] = mini ? r : r.toLowerCase();
  }
  if (flux) {
    for (var i = 0; i < rawRefs.length; i++) {
      body[i == 0 ? 'input_image' : 'input_image_${i + 1}'] = rawRefs[i];
    }
    return AstraFlowExtraRequest('/flux-kontext-pro', body);
  }
  if (references.isNotEmpty) {
    if (mini) {
      // The AstraFlow schema marks image required even when images is present.
      body['image'] = references.first;
      if (references.length > 1) body['images'] = List<String>.of(references);
    } else {
      body[references.length == 1 ? 'image' : 'images'] = references.length == 1
          ? references.first : List<String>.of(references);
    }
  }
  return AstraFlowExtraRequest(references.isEmpty ? '/images/generations' : '/images/edits', body);
}

String _astraExtraBase64(String value) {
  final match = RegExp(r'^data:image/[a-zA-Z0-9.+-]+;base64,([A-Za-z0-9+/]+={0,2})$').firstMatch(value);
  if (match == null) throw ArgumentError('参考图必须是 base64 图片 data URL');
  final payload = match[1]!;
  try {
    if (base64.decode(payload).isEmpty) throw const FormatException();
  } on FormatException {
    throw ArgumentError('参考图 Base64 无效');
  }
  return payload;
}
