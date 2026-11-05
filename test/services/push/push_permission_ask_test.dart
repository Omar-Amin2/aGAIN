import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/services/push/push_messaging.dart';
import 'package:workout_tracker/services/push/push_permission_ask.dart';

void main() {
  late FakePushMessaging messaging;
  late SharedPreferences prefs;
  late PushPermissionAsk ask;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    messaging = FakePushMessaging()..canAsk = true;
    ask = PushPermissionAsk(prefs, messaging);
  });

  test('askOnce asks when never asked', () async {
    expect(await ask.askOnce(), PushPermission.granted);
    expect(messaging.log, ['requestPermission']);
    expect(prefs.getBool(PushMessaging.permissionAskedKey), isTrue);
  });

  test('askOnce never asks twice', () async {
    await ask.askOnce();
    messaging.canAsk = true;
    messaging.state = PushPermission.denied;
    expect(await ask.askOnce(), PushPermission.denied);
    expect(messaging.log, ['requestPermission']);
  });

  test('two calls at once ask once', () async {
    await Future.wait([ask.askOnce(), ask.askOnce()]);
    expect(messaging.log, ['requestPermission']);
  });

  test('already granted: no prompt', () async {
    messaging
      ..state = PushPermission.granted
      ..canAsk = false;
    expect(await ask.askOnce(), PushPermission.granted);
    expect(messaging.log, isEmpty);
  });

  test('not askable (denied for good): no prompt, the state comes back', () async {
    messaging
      ..state = PushPermission.denied
      ..canAsk = false;
    expect(await ask.askOnce(), PushPermission.denied);
    expect(messaging.log, isEmpty);
  });
}
