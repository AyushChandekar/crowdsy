import 'package:dashboard/services/api_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
  });

  test('uses the Android emulator host for the local ML service', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;

    expect(ApiService.defaultMlBaseUrl, 'http://10.0.2.2:8000/ml');
  });

  test('uses localhost for non-Android platforms', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;

    expect(ApiService.defaultMlBaseUrl, 'http://localhost:8000/ml');
  });
}
