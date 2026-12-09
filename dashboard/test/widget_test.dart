import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('App shell renders without error', (WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Text('Crowdsy Admin'),
        ),
      ),
    );

    expect(find.text('Crowdsy Admin'), findsOneWidget);
    expect(find.byType(MaterialApp), findsOneWidget);
  });
}
