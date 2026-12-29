import 'package:flutter_test/flutter_test.dart';
import 'package:ikun_workbench/core/models.dart';
import 'package:ikun_workbench/services/providers.dart';

void main() {
  test('AstraFlow Nano Banana models use Gemini protocol', () {
    for (final model in ['gemini-nano-banana-2.1', 'gemini-nano-banana-3']) {
      expect(ProviderService.astraImageProtocol(model), 'gemini');
      expect(ProviderService.defaultImgModels(ProviderId.astraFlow), contains(model));
    }
    expect(ProviderService.resCaps(ProviderId.astraFlow, TaskKind.image, 'gemini-nano-banana-3').modes, contains('8K'));
  });

  test('AstraFlow rejects plaintext endpoint before sending secrets', () async {
    final cfg = ProviderConfig(key: 'test', baseUrl: 'http://example.invalid/v1', imgModel: '', vidModel: '', chatModel: '');
    await expectLater(
      ProviderService.fetchModels(id: ProviderId.astraFlow, cfg: cfg, proxy: ProxySettings()),
      throwsA(predicate((error) => error.toString().contains('HTTPS'))),
    );
  });
}
