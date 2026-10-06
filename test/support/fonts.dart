import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Loads the app's bundled fonts (`pubspec.yaml`), so layout tests measure
/// real text. Without it, widget tests draw every glyph as a 1 em square,
/// which makes text far wider than on a device. Call from `setUpAll`.
Future<void> loadAppFonts() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  const families = {
    'Barlow': ['Barlow-Regular', 'Barlow-Medium', 'Barlow-SemiBold', 'Barlow-Bold'],
    'BigShoulders': ['BigShouldersDisplay-Bold', 'BigShouldersDisplay-ExtraBold'],
  };
  for (final MapEntry(key: family, value: files) in families.entries) {
    final loader = FontLoader(family);
    for (final f in files) {
      loader.addFont(File('assets/fonts/$f.ttf')
          .readAsBytes()
          .then((bytes) => ByteData.sublistView(bytes)));
    }
    await loader.load();
  }
}
