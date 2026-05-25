import 'package:flutter_test/flutter_test.dart';

import 'package:dashboard/main.dart';

void main() {
  testWidgets('App renders without error', (WidgetTester tester) async {
    await tester.pumpWidget(const CrowdsyDashboard());
    // App should at least render without crashing
    expect(find.text('Crowdsy Admin'), findsAny);
  });
}
