import '../lib/core/openai_responses.dart';

void main() {
  void check(bool condition, String name) {
    if (!condition) throw StateError('FAIL: $name');
    print('PASS: $name');
  }
  final content = <Map<String, dynamic>>[
    {'type': 'input_text', 'text': 'draw'},
    {'type': 'input_image', 'image_url': 'data:image/png;base64,YQ=='},
  ];
  final body = OpenAIResponses.imageBody(model: 'gpt-6.1-terra', imageModel: 'gpt-image-2.6-flare', content: content, wh: [1536, 1024], quality: 'high', transparent: true);
  final tool = (body['tools'] as List).single as Map;
  check(body['model'] == 'gpt-6.1-terra' && tool['model'] == 'gpt-image-2.6-flare', '调度和图片模型分离');
  check(tool['size'] == '1536x1024' && tool['background'] == 'transparent' && tool['quality'] == 'high', '尺寸质量透明');
  check(((body['input'] as List).single as Map)['content'] == content && body['store'] == false, '参考图保留及不存储');
  check(OpenAIResponses.images({'status': 'completed', 'output': [{'type':'image_generation_call','result':'YWJj'}]}).single == 'YWJj', '提取图片');
  check(OpenAIResponses.outputText({'status':'completed','output':[{'type':'reasoning'},{'type':'message','content':[{'type':'output_text','text':'优化结果'}]}]}) == '优化结果', '提取文本');
  var rejected = false;
  try { OpenAIResponses.imageBody(model: 'x', imageModel: 'y', content: content, wh: [1023, 1024]); } catch (_) { rejected = true; }
  check(rejected, '无效尺寸拦截');
  rejected = false;
  try { OpenAIResponses.images({'status':'failed','error':{'message':'bad'}}); } catch (_) { rejected = true; }
  check(rejected, '失败状态拦截');
  rejected = false;
  try { OpenAIResponses.outputText({'status':'completed','output':[{'type':'message','content':[{'type':'refusal','refusal':'no'}]}]}); } catch (_) { rejected = true; }
  check(rejected, '拒绝响应拦截');
}
