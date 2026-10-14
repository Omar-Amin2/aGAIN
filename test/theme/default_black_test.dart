// The default look is black, as the icon is (owner, 15 Oct), and the native
// launch screens match it so the app doesn't open on a white flash.
import 'dart:io';

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/theme/app_palette.dart';

void main() {
  test('Competition, the default look, is near-black', () {
    expect(AppPalettes.competition.base, const Color(0xFF0A0A0B));
    expect(AppPalettes.competition.base.computeLuminance(), lessThan(0.005));
  });

  test('Android launches on the same black', () {
    expect(File('android/app/src/main/res/values/colors.xml').readAsStringSync(),
        contains('<color name="app_black">#0A0A0B</color>'));
    for (final path in [
      'android/app/src/main/res/drawable/launch_background.xml',
      'android/app/src/main/res/drawable-v21/launch_background.xml',
      'android/app/src/main/res/values/styles.xml',
      'android/app/src/main/res/values-night/styles.xml',
    ]) {
      final xml = File(path).readAsStringSync();
      expect(xml, contains('@color/app_black'), reason: path);
      expect(xml, isNot(contains('@android:color/white')), reason: path);
    }
  });

  test('iOS launches on the same black', () {
    final board = File('ios/Runner/Base.lproj/LaunchScreen.storyboard').readAsStringSync();
    expect(board, contains('red="0.0392" green="0.0392" blue="0.0431"'));
  });
}
