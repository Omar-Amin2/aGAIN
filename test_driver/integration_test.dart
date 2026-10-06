// Host side of `flutter drive`: writes what a test reports (the frame
// timings of `integration_test/session_perf_test.dart`) to
// build/integration_response_data.json.
import 'package:integration_test/integration_test_driver.dart';

Future<void> main() => integrationDriver();
