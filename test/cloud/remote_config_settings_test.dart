import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/services/cloud/remote_config_settings.dart';

void main() {
  test('release builds fetch at most every five minutes, other builds every time', () {
    expect(RemoteConfigFetch.interval(release: true), const Duration(minutes: 5));
    expect(RemoteConfigFetch.interval(release: false), Duration.zero);
  });
}
