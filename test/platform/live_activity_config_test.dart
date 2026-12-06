import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/config/rest_limits.dart';
import 'package:workout_tracker/firebase_options.dart';
import 'package:workout_tracker/services/live_activity_service.dart';
import 'package:workout_tracker/services/rest_alert_service.dart';
import 'package:workout_tracker/state/rest_store.dart';

/// The iOS Live Activity's native half (roadmap P8, part 4), which no Dart
/// test runs: read from the project's files, so a merge, a `flutter create`
/// or an Xcode edit that drops a line fails here rather than on a phone.
void main() {
  String read(String path) => File(path).readAsStringSync().replaceAll('\r\n', '\n');

  final project = read('ios/Runner.xcodeproj/project.pbxproj');
  final runnerInfo = read('ios/Runner/Info.plist');
  final cardInfo = read('ios/RestTimerLive/Info.plist');
  final channel = read('ios/Runner/LiveActivityChannel.swift');
  final attributes = read('ios/RestTimerLive/WorkoutActivityAttributes.swift');
  // The widget's configuration, and the views it shares with RunnerTests.
  final views = read('ios/RestTimerLive/RestTimerLiveActivity.swift') + read('ios/RestTimerLive/WorkoutCardViews.swift');
  final buttons = read('ios/RestTimerLive/WorkoutCardButtons.swift');
  final nativeTests = read('ios/RunnerTests/RunnerTests.swift');

  /// The build configurations of target [name], each as its settings' text.
  List<String> configsOf(String name) {
    final list = RegExp('/\\* Build configuration list for PBXNativeTarget "$name" \\*/ = \\{(.*?)\\};', dotAll: true)
        .firstMatch(project)!
        .group(1)!;
    final ids = RegExp(r'(\w{24}) /\* \w+ \*/').allMatches(list).map((m) => m.group(1)!);
    return [
      for (final id in ids)
        RegExp('$id /\\* \\w+ \\*/ = \\{\\s*isa = XCBuildConfiguration;(.*?)\\n\\t\\t\\};', dotAll: true)
            .firstMatch(project)!
            .group(1)!,
    ];
  }

  /// Target [name]'s build phases, in order, by name.
  List<String> phasesOf(String name) {
    final target = RegExp('/\\* $name \\*/ = \\{\\s*isa = PBXNativeTarget;(.*?)\\n\\t\\t\\};', dotAll: true)
        .firstMatch(project)!
        .group(1)!;
    final phases = RegExp(r'buildPhases = \((.*?)\);', dotAll: true).firstMatch(target)!.group(1)!;
    return [for (final m in RegExp(r'/\* (.+?) \*/').allMatches(phases)) m.group(1)!];
  }

  test("every id comes from AppIdentity.xcconfig's one APP_BUNDLE_ID", () {
    final identity = read('ios/AppIdentity.xcconfig');
    final id = RegExp(r'^APP_BUNDLE_ID = ([\w.]+)$', multiLine: true).firstMatch(identity)!.group(1);
    expect(id, DefaultFirebaseOptions.ios.iosBundleId, reason: "the Firebase iOS app's id");
    // The project's own three configurations are based on it.
    expect(RegExp(r'baseConfigurationReference = \w+ /\* AppIdentity\.xcconfig \*/').allMatches(project), hasLength(3));
    for (final c in configsOf('Runner')) {
      expect(c, contains('PRODUCT_BUNDLE_IDENTIFIER = "\$(APP_BUNDLE_ID)";'));
    }
    for (final c in configsOf('RestTimerLive')) {
      expect(c, contains('PRODUCT_BUNDLE_IDENTIFIER = "\$(APP_BUNDLE_ID).RestTimerLive";'));
    }
    for (final file in ['ios/Runner/Runner.entitlements', 'ios/RestTimerLive/RestTimerLive.entitlements']) {
      expect(read(file), contains('<key>com.apple.security.application-groups</key>'), reason: file);
      expect(read(file), contains(r'<string>group.$(APP_BUNDLE_ID)</string>'), reason: file);
    }
    expect(runnerInfo, contains(r'<string>$(APP_BUNDLE_ID)</string>'), reason: 'the URL scheme');
  });

  test('RestTimerLive: a widget extension on iOS 16.1, signed by the team, its version the app\'s', () {
    expect(project, contains('productType = "com.apple.product-type.app-extension";'));
    final configs = configsOf('RestTimerLive');
    expect(configs, hasLength(3), reason: 'Debug, Release and Profile, as Runner has');
    for (final c in configs) {
      expect(c, contains('IPHONEOS_DEPLOYMENT_TARGET = 16.1;'));
      expect(c, contains('DEVELOPMENT_TEAM = 7CSS4WLJ7Y;'));
      expect(c, contains('CODE_SIGN_STYLE = Automatic;'));
      expect(c, contains('CODE_SIGN_ENTITLEMENTS = RestTimerLive/RestTimerLive.entitlements;'));
      expect(c, contains('INFOPLIST_FILE = RestTimerLive/Info.plist;'));
      expect(c, contains('baseConfigurationReference = '), reason: 'RestTimerLive.xcconfig, for the version');
    }
    expect(read('ios/RestTimerLive/RestTimerLive.xcconfig'), contains('#include? "../Flutter/Generated.xcconfig"'));
    expect(cardInfo, contains('<string>com.apple.widgetkit-extension</string>'));
    expect(cardInfo, contains(r'<string>$(FLUTTER_BUILD_NAME)</string>'));
    expect(cardInfo, contains(r'<string>$(FLUTTER_BUILD_NUMBER)</string>'));
    expect(RegExp(r'<key>NSSupportsLiveActivities</key>\s*<true/>').hasMatch(cardInfo), isTrue);
  });

  test('Runner: still iOS 15, ActivityKit weakly linked, Live Activities on, the card embedded before Thin Binary', () {
    expect(RegExp(r'IPHONEOS_DEPLOYMENT_TARGET = 15\.0;').allMatches(project), hasLength(3),
        reason: "the project's own: Runner keeps iOS 15");
    expect(read('ios/Podfile'), contains("platform :ios, '15.0'"));
    for (final c in configsOf('Runner')) {
      expect(c, contains('CODE_SIGN_ENTITLEMENTS = Runner/Runner.entitlements;'));
      expect(c, contains('"-weak_framework",\n\t\t\t\t\tActivityKit,'));
    }
    expect(RegExp(r'<key>NSSupportsLiveActivities</key>\s*<true/>').hasMatch(runnerInfo), isTrue);
    final phases = phasesOf('Runner');
    expect(phases, contains('Embed Foundation Extensions'));
    expect(phases.indexOf('Embed Foundation Extensions'), lessThan(phases.indexOf('Thin Binary')),
        reason: "after Flutter's Thin Binary, Xcode reports a dependency cycle");
    expect(project, contains('RestTimerLive.appex in Embed Foundation Extensions'));
    expect(project, contains('dstSubfolderSpec = 13;'), reason: 'PlugIns');
    expect(RegExp(r'PBXTargetDependency;\s*name = RestTimerLive;').hasMatch(project), isTrue);
    // The attributes are built into both: Runner starts the card, the
    // extension draws it.
    expect(RegExp(r'/\* WorkoutActivityAttributes\.swift in Sources \*/ = \{isa = PBXBuildFile').allMatches(project),
        hasLength(2));
    expect(project, contains('/* LiveActivityChannel.swift in Sources */ = {isa = PBXBuildFile'));
    // The views too, so RunnerTests lays them out.
    expect(RegExp(r'/\* WorkoutCardViews\.swift in Sources \*/ = \{isa = PBXBuildFile').allMatches(project),
        hasLength(2));
  });

  test("the channel and the card's state agree with Dart", () {
    expect(channel, contains('name: "${MethodChannelLiveActivityGateway.channel.name}"'));
    expect(channel, contains('"${MethodChannelLiveActivityGateway.openLinkMethod}"'));
    for (final method in ['supported', 'enabled', 'start', 'update', 'end', 'running', 'takeLink', 'openSettings']) {
      expect(channel, contains('"$method"'), reason: method);
    }
    final card = WorkoutCard(
        sessionId: 's', workout: 'w', headline: 'h', clockStart: DateTime(2026), colors: WorkoutCardColors.of('blue'));
    final swiftKeys = {for (final m in RegExp(r'map\["(\w+)"\]').allMatches(channel)) m.group(1)!};
    expect(swiftKeys, card.stateMap().keys.toSet(), reason: 'every field Dart sends is read, and only those');
    for (final key in card.stateMap().keys) {
      expect(attributes, contains('var $key'), reason: key);
    }
    // Started only in front; one card per workout.
    expect(channel, contains('UIApplication.shared.applicationState != .background'));
    expect(channel, contains(r'$0.attributes.sessionId == attributes.sessionId'));
    expect(channel, contains('dismissalPolicy: .immediate'));
  });

  test('the card ticks by itself, goes stale at the end of the rest, and opens the workout', () {
    expect(views, contains('ActivityConfiguration(for: WorkoutActivityAttributes.self)'));
    expect(views, contains('Text(timerInterval: range, countsDown: true)'));
    expect(views, contains('countsDown: false'), reason: "the workout's clock counts up");
    expect(views, contains('pauseTime: card.state.clockPausedAt'));
    expect(attributes, contains('var staleDate: Date? { isResting ? restEnd : nil }'));
    expect(channel, contains('staleDate: state.staleDate'));
    expect(views, contains('context.isStale'));
    expect(views, contains('"Rest over"'));
    for (final region in ['compactLeading', 'compactTrailing', 'minimal', 'DynamicIslandExpandedRegion(.bottom)']) {
      expect(views, contains(region), reason: region);
    }
    expect(RegExp(r'\.widgetURL\(').allMatches(views), hasLength(2), reason: 'the lock screen and the island');
    final scene = read('ios/Runner/SceneDelegate.swift');
    expect(RegExp(r'if appDelegate\.liveActivities\.receive\(context\.url\) \{ continue \}').allMatches(scene),
        hasLength(2),
        reason: "the card's link opens the workout, at launch and later; anything else is a file");
    expect(read('ios/Runner/AppDelegate.swift'),
        contains('LiveActivityChannel(messenger: flutterEngine.binaryMessenger)'));
  });

  test("the buttons: a LiveActivityIntent built into both targets, iOS 17 only, AppIntents weakly linked", () {
    expect(RegExp(r'/\* WorkoutCardButtons\.swift in Sources \*/ = \{isa = PBXBuildFile').allMatches(project),
        hasLength(2),
        reason: 'iOS runs the intent in the app, and the extension draws its buttons');
    for (final c in configsOf('Runner')) {
      expect(c, contains('"-weak_framework",\n\t\t\t\t\tAppIntents,'), reason: 'Runner still runs on iOS 15');
    }
    expect(buttons, contains('@available(iOS 17.0, *)\nstruct WorkoutCardButtonIntent: LiveActivityIntent {'));
    expect(RegExp(r'openAppWhenRun(: Bool)? *= *true').hasMatch(buttons), isFalse,
        reason: 'a button never opens the app');
    expect(buttons, contains('static let isDiscoverable = false'), reason: 'not offered in Shortcuts');
    expect(views, contains('Button(intent: WorkoutCardButtonIntent(action: button.action, rest: button.rest))'));
    expect(RegExp(r'if #available\(iOS 17\.0, \*\), (card\.showsButtons|buttons) \{').allMatches(views), hasLength(2),
        reason: 'the lock screen and the expanded island; display-only on iOS 16');
  });

  test("the buttons agree with Dart: actions, words, ids, limits, the queue's shape, the channel", () {
    for (final kind in RestActionKind.values) {
      expect(buttons, contains('  case ${kind.id}\n'), reason: kind.id);
      expect(buttons, contains('label: "${kind.label}"'), reason: kind.label);
    }
    expect(buttons, contains('label: "Done"'), reason: "Skip once the rest is over, as Android's countdown says it");
    // The card's own words come from Dart (WorkoutCardWords), by key, with
    // the same English as the extension's fallback.
    for (final MapEntry(:key, :value) in WorkoutCardWords.english.entries) {
      expect('$views\n$buttons', contains('"$key"'), reason: key);
      expect('$views\n$buttons', contains('"$value"'), reason: value);
    }
    expect(views, contains(r'.environment(\.layoutDirection, card.direction)'), reason: 'right to left in Arabic');
    expect(views, isNot(contains(r'\.locale')), reason: "never the locale: the timers' digits stay Western");
    expect(buttons, contains('static let alertId = "${RestAlertService.endId}"'), reason: 'the rest-over alert');
    expect(buttons, contains('static let restMost: TimeInterval = ${RestLimits.max}'));
    expect(buttons, contains('static let most = ${RestStore.maxQueuedActions}'));
    expect(buttons, contains('forInfoDictionaryKey: "WTAppGroup"'));
    expect(read('ios/RestTimerLive/Info.plist'), contains(r'<string>group.$(APP_BUNDLE_ID)</string>'));
    // A tap as Swift hands it over and keeps it is a RestAction's JSON.
    final tap = RestAction(
        kind: RestActionKind.skip,
        target: const RestActionTarget(sessionId: 's', generation: 1),
        at: DateTime(2026),
        id: 'i');
    for (final key in tap.toJson().keys) {
      expect(buttons, contains('"$key": '), reason: key);
    }
    expect(channel, contains('channel.invokeMethod("${MethodChannelLiveActivityGateway.tapMethod}"'));
    for (final method in ['listenTaps', 'pendingTaps', 'removeTaps']) {
      expect(channel, contains('case "$method":'), reason: method);
    }
    final swiftWait =
        double.parse(RegExp(r'static let tapAnswerWithin: TimeInterval = ([\d.]+)').firstMatch(channel)!.group(1)!);
    expect(swiftWait, greaterThan(LiveActivityService.tapAnswerWithin.inSeconds),
        reason: 'the app answers before the button gives up on it');
    expect(channel, contains('WorkoutCardTaps.deliver = '));
  });

  test('the native rules and layout have tests of their own (RunnerTests, on a simulator, unsigned)', () {
    expect(nativeTests, contains('@testable import Runner'));
    expect(read('ios/Runner.xcodeproj/xcshareddata/xcschemes/Runner.xcscheme'), contains('BlueprintName = "RunnerTests"'));
    for (final c in configsOf('RunnerTests')) {
      expect(c, contains('IPHONEOS_DEPLOYMENT_TARGET = 17.0;'), reason: 'the buttons are iOS 17; Runner stays on 15');
    }
    // The buttons' rules, the fallback's steps, the alert, the state's map.
    for (final rule in ['buttons(at:', 'following(', 'alertChange(', 'movedAlert(', 'State(map:']) {
      expect(nativeTests, contains(rule), reason: rule);
    }
    // The layout: the lock screen's 160 pt and the 48 dp tap target.
    expect(views, contains('static let heightLimit: CGFloat = 160'));
    expect(views, contains('static let minHeight: CGFloat = 48'));
    expect(views, contains('.dynamicTypeSize(...Self.largestText(buttons: buttons))'));
    expect(nativeTests, contains('DynamicTypeSize.allCases'));
  });

  test('Android stays as it is: no Live Activity package, no new receiver or service', () {
    expect(read('pubspec.yaml'), isNot(contains('live_activities')));
    final manifest = read('android/app/src/main/AndroidManifest.xml');
    expect(manifest, isNot(contains('MESSAGING_EVENT')));
    expect(manifest, isNot(contains('live_activities')));
  });
}
