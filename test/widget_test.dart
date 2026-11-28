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
}
