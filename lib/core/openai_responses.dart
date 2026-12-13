/// OpenAI Responses API 构造与解析，不依赖 Flutter，便于离线测试。
class OpenAIResponses {
  static Map<String, dynamic> promptBody({
    required String model,
    required String instructions,
    required List<Map<String, dynamic>> content,
  }) => {
    'model': model,
    'instructions': instructions,
    'input': [{'role': 'user', 'content': content}],
    'store': false,
  };

  static Map<String, dynamic> imageBody({
    required String model,
    required String imageModel,
    required List<Map<String, dynamic>> content,
    List<int>? wh,
    String quality = '',
    bool transparent = false,
  }) {
    if (imageModel.trim().isEmpty) throw Exception('请填写图像模型 ID');
    String? size;
    if (wh != null) {
      if (wh.length != 2) throw Exception('图片尺寸必须包含宽和高');
      final w = wh[0], h = wh[1];
      if (w <= 0 || h <= 0 || w % 16 != 0 || h % 16 != 0 ||
          w > 3840 || h > 3840 || w * h < 655360 || w * h > 8294400 ||
          w > h * 3 || h > w * 3) {
        throw Exception('OpenAI 图像尺寸需为 16 的倍数，边长不超过 3840，比例在 1:3 到 3:1，像素数 655360–8294400');
      }
      size = '${w}x$h';
    }
    if (quality.isNotEmpty && !const ['low', 'medium', 'high'].contains(quality)) {
      throw Exception('不支持的图像质量：$quality');
    }
    return {
      'model': model,
      'input': [{'role': 'user', 'content': content}],
      'tools': [{
        'type': 'image_generation',
        'model': imageModel,
        'output_format': 'png',
        if (size != null) 'size': size,
        if (quality.isNotEmpty) 'quality': quality,
        if (transparent) 'background': 'transparent',
      }],
      'tool_choice': {'type': 'image_generation'},
      'store': false,
    };
  }

  static List<Map> _output(dynamic response) {
    if (response is! Map) throw Exception('OpenAI 返回了无效响应');
    final status = response['status'];
    if (status != null && status != 'completed') {
      final detail = response['error'] ?? response['incomplete_details'] ?? '';
      throw Exception('OpenAI 响应状态：$status $detail');
    }
    final output = response['output'];
    return output is List ? output.whereType<Map>().toList() : [];
  }

  static String outputText(dynamic response) {
    final chunks = <String>[];
    for (final item in _output(response)) {
      if (item['type'] != 'message') continue;
      final content = item['content'];
      if (content is! List) continue;
      for (final part in content.whereType<Map>()) {
        if (part['type'] == 'output_text' && part['text'] is String) {
          chunks.add(part['text'] as String);
        } else if (part['type'] == 'refusal') {
          throw Exception('OpenAI 拒绝了请求：${part['refusal'] ?? ''}');
        }
      }
    }
    return chunks.join('\n');
  }

  static List<String> images(dynamic response) {
    final images = <String>[];
    for (final item in _output(response)) {
      if (item['type'] == 'image_generation_call' && item['result'] is String &&
          (item['result'] as String).isNotEmpty) {
        images.add(item['result'] as String);
      }
      if (item['type'] == 'message' && item['content'] is List) {
        for (final part in (item['content'] as List).whereType<Map>()) {
          if (part['type'] == 'refusal') throw Exception('OpenAI 拒绝了请求：${part['refusal'] ?? ''}');
        }
      }
    }
    return images;
  }
}
