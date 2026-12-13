import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:ikun_workbench/core/models.dart';
import 'package:ikun_workbench/core/openai_responses.dart';
import 'package:ikun_workbench/services/providers.dart';

void main() {
  test('OpenAI defaults and old settings migrate safely', () {
    final state = WorkbenchState.fromJsonMap(jsonDecode('{"platform":"gemini","platforms":{}}') as Map<String, dynamic>);
    final cfg = state.platforms[ProviderId.openai]!;
    expect(state.platform, ProviderId.gemini);
    expect(cfg.baseUrl, 'https://api.openai.com/v1');
    expect(cfg.imgModel, 'gpt-image-2.6-flare');
    expect(ProviderService.supportsVideo(ProviderId.openai), isFalse);
    expect(ProviderService.supportsVisionChatModel(cfg.chatModel), isTrue);
    state.platform = ProviderId.openai;
    expect(WorkbenchState.fromJsonMap(jsonDecode(state.toJsonString()) as Map<String, dynamic>).platform, ProviderId.openai);
  });

  test('Responses image request keeps references and model separation', () {
    final content = <Map<String, dynamic>>[
      {'type': 'input_text', 'text': '画图'},
      {'type': 'input_image', 'image_url': 'data:image/png;base64,YQ=='},
    ];
    final body = OpenAIResponses.imageBody(model: 'gpt-6.1-terra', imageModel: 'gpt-image-2.6-flare', content: content, wh: [1024, 1024], transparent: true);
    expect(body['model'], 'gpt-6.1-terra');
    expect((body['tools'] as List).single['model'], 'gpt-image-2.6-flare');
    expect((body['input'] as List).single['content'], content);
    expect(body['store'], isFalse);
    expect(OpenAIResponses.images({'status':'completed','output':[{'type':'image_generation_call','result':'YWJj'}]}), ['YWJj']);
    expect(() => OpenAIResponses.imageBody(model: 'x', imageModel: 'y', content: content, wh: [1000,1024]), throwsException);
  });

  test('Responses extracts final text and rejects failed output', () {
    expect(OpenAIResponses.outputText({'status':'completed','output':[{'type':'message','content':[{'type':'output_text','text':'优化结果'}]}]}), '优化结果');
    expect(() => OpenAIResponses.outputText({'status':'failed','error':{'message':'bad'}}), throwsException);
  });
}
