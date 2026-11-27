import 'package:flutter/material.dart';
import 'core/storage.dart';
import 'ui/workbench_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppStorage.init();
  final initialState = await AppStorage.loadState();
  runApp(IkunWorkbenchApp(initialState: initialState));
}

class IkunWorkbenchApp extends StatelessWidget {
  final dynamic initialState;
  const IkunWorkbenchApp({super.key, required this.initialState});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'ikun新媒体制作中心',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        useMaterial3: true,
        colorSchemeSeed: const Color(0xFF8A93FF),
        fontFamilyFallback: const [
          'PingFang SC',
          'HarmonyOS Sans SC',
          'Microsoft YaHei',
          'Noto Sans CJK SC',
        ],
      ),
      home: WorkbenchPage(initialState: initialState),
    );
  }
}
