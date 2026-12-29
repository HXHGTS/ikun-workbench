import 'package:flutter_test/flutter_test.dart';
import 'package:ikun_workbench/services/astraflow_midjourney.dart';

void main() {
  test('imagine body preserves the prompt', () {
    expect(astraMidjourneyImagineBody('cat --ar 3:2'), {
      'model': 'midjourney-fast-imagine',
      'input': {'prompt': 'cat --ar 3:2'},
    });
    expect(() => astraMidjourneyImagineBody('  '), throwsArgumentError);
  });

  test('follow-up models use task and button ids', () {
    for (final model in [astraMidjourneyUpscale, astraMidjourneyVariation, astraMidjourneyReroll]) {
      expect(astraMidjourneyActionBody(model: model, taskId: 'task', customId: 'button'), {
        'model': model,
        'parameters': {'mj_task_id': 'task', 'mj_custom_id': 'button'},
      });
    }
    expect(() => astraMidjourneyActionBody(model: astraMidjourneyImagine, taskId: 'a', customId: 'b'), throwsArgumentError);
    expect(() => astraMidjourneyActionBody(model: astraMidjourneyUpscale, taskId: '', customId: 'b'), throwsArgumentError);
  });

  test('submit and status parse documented output envelope', () {
    expect(parseAstraMidjourneySubmit({'output': {'task_id': '123'}}), '123');
    final status = parseAstraMidjourneyStatus({'output': {
      'task_id': '123', 'task_status': 'Success', 'urls': ['https://example.test/grid.png'],
      'buttons': [{'custom_id': 'opaque', 'label': 'U1'}],
    }});
    expect(status.phase, AstraMidjourneyPhase.success);
    expect(status.isTerminal, isTrue);
    expect(status.urls.single, 'https://example.test/grid.png');
    expect(status.buttons.single['custom_id'], 'opaque');
  });

  test('status preserves unknown values without treating them as success', () {
    for (final entry in {'Pending': AstraMidjourneyPhase.pending, 'Running': AstraMidjourneyPhase.running, 'Failure': AstraMidjourneyPhase.failure, 'new-status': AstraMidjourneyPhase.unknown}.entries) {
      final status = parseAstraMidjourneyStatus({'output': {'task_id': '1', 'task_status': entry.key, 'error_message': 'detail'}});
      expect(status.phase, entry.value);
      expect(status.rawStatus, entry.key);
      expect(status.isTerminal, entry.value == AstraMidjourneyPhase.failure);
      expect(status.errorMessage, 'detail');
    }
  });

  test('malformed response is rejected', () {
    expect(() => parseAstraMidjourneySubmit({}), throwsFormatException);
    expect(() => parseAstraMidjourneyStatus({'output': {'task_id': '1'}}), throwsFormatException);
    expect(() => parseAstraMidjourneyStatus({'output': {'task_id': '1', 'task_status': 'Success', 'urls': [1]}}), throwsFormatException);
    expect(() => parseAstraMidjourneyStatus({'output': {'task_id': '1', 'task_status': 'Success', 'buttons': ['bad']}}), throwsFormatException);
  });
}
