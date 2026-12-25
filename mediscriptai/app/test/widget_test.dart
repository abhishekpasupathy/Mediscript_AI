import 'package:app/main.dart' as compatibility_app;
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Compatibility entry point starts MediScript', (tester) async {
    compatibility_app.main();
    await tester.pump();

    expect(find.text('MediScript'), findsOneWidget);
    expect(find.text('ANALYZE'), findsOneWidget);
  });
}
