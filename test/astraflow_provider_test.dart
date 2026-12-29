import 'package:flutter_test/flutter_test.dart';
import 'package:ikun_workbench/core/models.dart';
import 'package:ikun_workbench/services/providers.dart';

void main() {
  test('AstraFlow image routing is an explicit allowlist', () {
    expect(ProviderService.astraImageProtocol('gpt-image-2'), 'openai');
    expect(ProviderService.astraImageProtocol('gpt-image-2.5-flare'), 'openai');
    expect(ProviderService.astraImageProtocol('gemini-3.1-flash-image'), 'gemini');
    expect(ProviderService.astraImageProtocol('gemini-3-pro-image-preview'), 'gemini');
    expect(ProviderService.astraImageProtocol('flux-2-pro'), 'flux');
    expect(ProviderService.astraImageProtocol('flux-pro-1.1'), 'flux');
    expect(ProviderService.astraImageProtocol('qwen-image-3.0-pro'), 'qwen');
    expect(ProviderService.astraImageProtocol('doubao-seedream-5-5-261028'), 'seedream');
    expect(ProviderService.defaultImgModels(ProviderId.astraFlow), contains('qwen-image-3.0'));
    for (final model in ['unknown-image', 'gpt-image-999', 'gemini-2.5-flash', 'flux-unknown', 'openai/gpt-image-2']) {
      expect(ProviderService.astraImageProtocol(model), isNull, reason: model);
    }
  });

  test('Gemini base preserves region and path prefix', () {
    expect(ProviderService.astraGeminiBase('https://example.test/proxy/v1/'), 'https://example.test/proxy/v1beta');
    expect(ProviderService.astraGeminiBase('https://example.test/v1beta'), 'https://example.test/v1beta');
    expect(() => ProviderService.astraGeminiBase('https://example.test'), throwsException);
  });

  test('Qwen and Seedream request bodies retain references and dimensions', () {
    GenImageParams params(String model, {bool transparent = false, List<int>? wh}) => GenImageParams(
      model: model, prompt: 'x', refPaths: const [], ratio: '1:1', wh: wh,
      res: '', effort: '', transparent: transparent, n: 1,
    );
    final qwen = params('qwen-image-3.0-pro', wh: [1536, 1024]);
    expect(ProviderService.astraQwenSeedreamBody(qwen, ['data:image/png;base64,AA==']), {
      'model': 'qwen-image-3.0-pro', 'prompt': 'x',
      'images': ['data:image/png;base64,AA=='], 'size': '1536*1024',
    });
    final seed = params('doubao-seedream-5-5-261028', transparent: true);
    expect(ProviderService.astraQwenSeedreamBody(seed, ['a', 'b']), {
      'model': 'doubao-seedream-5-5-261028', 'prompt': 'x', 'image': ['a', 'b'],
      'size': '1024x1024', 'background': 'transparent', 'output_format': 'png',
    });
    expect(ProviderService.astraQwenSeedreamBody(seed, ['a'])['image'], 'a');
    expect(() => ProviderService.astraQwenSeedreamBody(qwen, List.filled(4, 'a')), throwsException);
    expect(() => ProviderService.astraQwenSeedreamBody(seed, List.filled(11, 'a')), throwsException);
    final seed50 = params('doubao-seedream-5-0-pro-260628', transparent: true);
    expect(() => ProviderService.astraQwenSeedreamBody(seed50, []), throwsException);
    expect(ProviderService.astraQwenSeedreamBody(seed50, ['a'])['background'], 'transparent');
    expect(() => ProviderService.astraQwenSeedreamBody(params('qwen-image-3.0', transparent: true), []), throwsException);
    expect(() => ProviderService.astraQwenSeedreamBody(params('qwen-image-3.0', wh: [4096, 4096]), []), throwsException);
  });

  test('unknown models fail before network access', () async {
    final cfg = ProviderConfig(key: 'test', baseUrl: 'https://example.invalid/v1', imgModel: '', vidModel: '', chatModel: '');
    final p = GenImageParams(model: 'unknown-image', prompt: 'x', refPaths: const [], ratio: '1:1', res: '', effort: '', transparent: false, n: 1);
    await expectLater(ProviderService.generateImages(id: ProviderId.astraFlow, cfg: cfg, proxy: ProxySettings(mode: ProxyMode.none), p: p), throwsA(isA<Exception>()));
  });
}
