import 'package:flutter_test/flutter_test.dart';
import 'package:ikun_workbench/core/models.dart';
import 'package:ikun_workbench/services/providers.dart';

void main() {
  final cfg = ProviderConfig(
    key: 'k',
    baseUrl: 'https://example.invalid/v1beta',
    imgModel: '',
    vidModel: '',
    chatModel: '',
  );
  final proxy = ProxySettings(mode: ProxyMode.none);

  GenImageParams params(String model, {List<String> refs = const [], String res = ''}) =>
      GenImageParams(
        model: model,
        prompt: 'p',
        refPaths: refs,
        ratio: '1:1',
        res: res,
        effort: '',
        transparent: false,
        n: 1,
        apiMode: GeminiApiMode.interactions,
      );

  test('image_size 档位按模型校验', () {
    // 2.5-flash-image 无 imageSize
    expect(ProviderService.geminiImageSize('gemini-2.5-flash-image', '2K'), isNull);
    // lite 仅 1K
    expect(ProviderService.geminiImageSize('gemini-3.1-flash-lite-image', '1K'), '1K');
    expect(ProviderService.geminiImageSize('gemini-3.1-flash-lite-image', '2K'), isNull);
    // pro 不支持 512
    expect(ProviderService.geminiImageSize('gemini-3-pro-image', '512'), isNull);
    expect(ProviderService.geminiImageSize('gemini-3-pro-image', '4K'), '4K');
    // nano-banana 2.1 不提供 512（避免旧存档残留档位触发 400）
    expect(ProviderService.geminiImageSize('gemini-nano-banana-2.1', '512'), isNull);
    expect(ProviderService.geminiImageSize('gemini-nano-banana-2.1', '2K'), '2K');
    // 空 / custom 不发送
    expect(ProviderService.geminiImageSize('gemini-nano-banana-2.1', ''), isNull);
    expect(ProviderService.geminiImageSize('gemini-nano-banana-2.1', 'custom'), isNull);
  });

  test('Interactions 取图只认 model_output，跳过 thought 临时图', () {
    final body = {
      'id': 'v1_x',
      'steps': [
        {
          'type': 'thought',
          'content': [
            {'type': 'image', 'data': 'THOUGHT_IMG', 'mime_type': 'image/png'}
          ],
        },
        {
          'type': 'model_output',
          'content': [
            {'type': 'text', 'text': 'done'},
            {'type': 'image', 'data': 'FINAL_IMG', 'mime_type': 'image/png'},
          ],
        },
      ],
    };
    final out = <({String? b64, String? url, String mime})>[];
    ProviderService.collectInteractionImages(body, out);
    expect(out.length, 1);
    expect(out.first.b64, 'FINAL_IMG');
  });

  test('Imagen + Interactions 在网络前就被拦截', () async {
    await expectLater(
      ProviderService.generateImages(
        id: ProviderId.gemini,
        cfg: cfg,
        proxy: proxy,
        p: params('imagen-4.0-generate-001'),
      ),
      throwsA(predicate((e) => e.toString().contains('Imagen 不支持 Interactions'))),
    );
  });
}
