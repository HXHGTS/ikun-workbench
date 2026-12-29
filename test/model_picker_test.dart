import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ikun_workbench/ui/glass_widgets.dart';

void main() {
  testWidgets('ModelComboField picker selection is safe during dialog dismissal', (tester) async {
    final ctrl = TextEditingController(text: 'old');
    String? picked;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ModelComboField(
          controller: ctrl,
          models: const ['alpha', 'beta'],
          hint: 'hint',
          onChanged: (v) => picked = v,
        ),
      ),
    ));
    await tester.tap(find.text('▾'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'alp');
    await tester.pump();
    expect(find.text('alpha'), findsOneWidget);
    expect(find.text('beta'), findsNothing);
    await tester.tap(find.text('alpha'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(picked, 'alpha');
    expect(ctrl.text, 'alpha');
    ctrl.dispose();
  });
}
