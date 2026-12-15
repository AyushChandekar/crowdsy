import 'package:dashboard/services/api_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('defaults to the local unified Rust backend on port 8080', () {
    // No CROWDNAVIA_API_BASE_URL defined in tests → localhost default.
    // Mobile devices reach the same host via `adb reverse tcp:8080 tcp:8080`
    // (see the repository README).
    expect(ApiService.defaultBaseUrl, 'http://localhost:8080/api');
  });

  test('pollStream emits values from the fetch function', () async {
    var calls = 0;
    final stream = pollStream(
      const Duration(milliseconds: 10),
      () async => ++calls,
    );

    final first = await stream.first;
    expect(first, 1);
  });

  test('pollStream survives a failing fetch', () async {
    var calls = 0;
    final stream = pollStream(
      const Duration(milliseconds: 5),
      () async {
        calls++;
        if (calls == 1) throw ApiException('boom', 500);
        return calls;
      },
    );

    // First value may be skipped (error swallowed); wait for a good one.
    final value = await stream.firstWhere((v) => v >= 2);
    expect(value, greaterThanOrEqualTo(2));
  });
}
