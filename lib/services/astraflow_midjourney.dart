/// Pure helpers for the AstraFlow ModelVerse Midjourney async task API.
///
/// https://astraflow.ucloud.cn/en-us/reference/modelverse-api-protocol/image/midjourney/midjourney/midjourney-image-task
/// https://astraflow.ucloud.cn/en-us/reference/modelverse-api-protocol/image/midjourney/midjourney/midjourney-task-status
const astraMidjourneyImagine = 'midjourney-fast-imagine';
const astraMidjourneyUpscale = 'midjourney-fast-upscale';
const astraMidjourneyVariation = 'midjourney-fast-variation';
const astraMidjourneyReroll = 'midjourney-fast-reroll';

Map<String, Object> astraMidjourneyImagineBody(String prompt) {
  if (prompt.trim().isEmpty) throw ArgumentError.value(prompt, 'prompt');
  return {'model': astraMidjourneyImagine, 'input': {'prompt': prompt}};
}

Map<String, Object> astraMidjourneyActionBody({
  required String model,
  required String taskId,
  required String customId,
}) {
  if (!const {astraMidjourneyUpscale, astraMidjourneyVariation, astraMidjourneyReroll}.contains(model)) {
    throw ArgumentError.value(model, 'model');
  }
  if (taskId.trim().isEmpty) throw ArgumentError.value(taskId, 'taskId');
  if (customId.trim().isEmpty) throw ArgumentError.value(customId, 'customId');
  return {
    'model': model,
    'parameters': {'mj_task_id': taskId, 'mj_custom_id': customId},
  };
}

Map<String, dynamic> _output(Map<String, dynamic> response) {
  final output = response['output'];
  if (output is! Map<String, dynamic>) throw const FormatException('Missing or invalid output');
  return output;
}

String _requiredString(Map<String, dynamic> object, String key) {
  final value = object[key];
  if (value is! String || value.trim().isEmpty) throw FormatException('Missing or invalid $key');
  return value;
}

/// Extracts the task identifier from a successful submission response.
String parseAstraMidjourneySubmit(Map<String, dynamic> response) =>
    _requiredString(_output(response), 'task_id');

enum AstraMidjourneyPhase { pending, running, success, failure, unknown }

class AstraMidjourneyStatus {
  const AstraMidjourneyStatus({required this.taskId, required this.rawStatus, required this.phase, required this.urls, required this.buttons, this.errorMessage});

  final String taskId;
  final String rawStatus;
  final AstraMidjourneyPhase phase;
  final List<String> urls;
  /// Original button objects, including custom_id, label and emoji when present.
  final List<Map<String, dynamic>> buttons;
  final String? errorMessage;
  bool get isTerminal => phase == AstraMidjourneyPhase.success || phase == AstraMidjourneyPhase.failure;
}

AstraMidjourneyStatus parseAstraMidjourneyStatus(Map<String, dynamic> response) {
  final output = _output(response);
  final taskId = _requiredString(output, 'task_id');
  final rawStatus = _requiredString(output, 'task_status');
  final phase = switch (rawStatus) {
    'Pending' => AstraMidjourneyPhase.pending,
    'Running' => AstraMidjourneyPhase.running,
    'Success' => AstraMidjourneyPhase.success,
    'Failure' => AstraMidjourneyPhase.failure,
    _ => AstraMidjourneyPhase.unknown,
  };
  final rawUrls = output['urls'];
  if (rawUrls != null && (rawUrls is! List || rawUrls.any((value) => value is! String))) {
    throw const FormatException('Invalid urls');
  }
  final rawButtons = output['buttons'];
  if (rawButtons != null && (rawButtons is! List || rawButtons.any((value) => value is! Map<String, dynamic>))) {
    throw const FormatException('Invalid buttons');
  }
  final error = output['error_message'];
  if (error != null && error is! String) throw const FormatException('Invalid error_message');
  return AstraMidjourneyStatus(
    taskId: taskId,
    rawStatus: rawStatus,
    phase: phase,
    urls: List<String>.unmodifiable((rawUrls as List?)?.cast<String>() ?? const <String>[]),
    buttons: List<Map<String, dynamic>>.unmodifiable(
      (rawButtons as List?)?.map((button) => Map<String, dynamic>.unmodifiable(button as Map<String, dynamic>)) ?? const <Map<String, dynamic>>[],
    ),
    errorMessage: error as String?,
  );
}
