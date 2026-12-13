import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ikun_workbench/core/app_version.dart';
import 'package:ikun_workbench/core/models.dart';
import 'package:ikun_workbench/main.dart';

void main() {
  test('IkunWorkbenchApp widget type exists', () {
    expect(IkunWorkbenchApp, isNotNull);
  });

  test('Wallpaper blur defaults to 0px', () {
    expect(WallpaperSettings().blur, 0.0);
    expect(WallpaperSettings.fromJson({}).blur, 0.0);
  });

  test('App version constants are populated', () {
    expect(RegExp(r'^\d+\.\d+\.\d+$').hasMatch(kAppVersion), isTrue);
    expect(kAppBuildNumber, greaterThan(0));
  });

  test('Gemini API mode defaults to sync and survives serialization', () {
    final st = WorkbenchState();
    expect(st.geminiMode, GeminiApiMode.sync);

    st.geminiMode = GeminiApiMode.batch;
    final restored = WorkbenchState.fromJsonMap(jsonDecode(st.toJsonString()) as Map<String, dynamic>);
    expect(restored.geminiMode, GeminiApiMode.batch);

    // 旧存档没有该字段时回落同步；历史上的 interactions 也归一到同步
    final legacy = WorkbenchState.fromJsonMap(jsonDecode('{"platform":"gemini"}') as Map<String, dynamic>);
    expect(legacy.geminiMode, GeminiApiMode.sync);
    final oldInteractions = WorkbenchState.fromJsonMap(
      jsonDecode('{"platform":"gemini","geminiMode":"interactions"}') as Map<String, dynamic>,
    );
    expect(oldInteractions.geminiMode, GeminiApiMode.sync);
  });
}
