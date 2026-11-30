import 'package:demoapp/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Shows Hello World text', (WidgetTester tester) async {
    await tester.pumpWidget(const MainApp());

    expect(find.text('Hello World!'), findsOneWidget);
  });
}
