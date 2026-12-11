import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whats4k/main.dart';

void main() {
  testWidgets('Whats4K app renders', (WidgetTester tester) async {
    await tester.pumpWidget(const ProviderScope(child: Whats4KApp()));
    expect(find.text('Whats4K'), findsOneWidget);
  });
}
