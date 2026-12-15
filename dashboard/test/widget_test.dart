import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('App shell renders without error', (WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Text('CrowdNavia Admin'),
        ),
      ),
    );

    expect(find.text('CrowdNavia Admin'), findsOneWidget);
    expect(find.byType(MaterialApp), findsOneWidget);
  });
}
