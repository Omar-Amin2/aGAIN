// pro_gate_test's reach scan (test/support/upsell_reach.dart) on made-up
// files: an upsell two calls away from a place is found, as the summary's
// Cycle done line's was (D1), and what isn't one is left alone.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../support/upsell_reach.dart';

void main() {
  late Directory lib;

  setUp(() => lib = Directory.systemTemp.createTempSync('upsell_reach'));
  tearDown(() => lib.deleteSync(recursive: true));

  void write(String name, String code) => File('${lib.path}/$name').writeAsStringSync(code);
  List<String> upsells(String name) => UpsellReach.of(lib).upsellsIn('${lib.path}/$name');

  test('a Pro screen two calls away from the place is found, with the way there', () {
    write('raise.dart', '''
/// Opens [ProScreen] without Pro.
Future<void> openRaise(BuildContext context) async {
  if (!isPro) {
    await ProScreen.push(context);
    return;
  }
  await showRaise(context);
}

Future<void> review(BuildContext context) => openRaise(context);

class CycleLine extends StatelessWidget {
  const CycleLine({super.key});

  @override
  Widget build(BuildContext context) => TextButton(onPressed: () => review(context), child: const Text('Review'));
}
''');
    write('summary.dart', '''
class SummaryScreen extends StatefulWidget {
  @override
  State<SummaryScreen> createState() => _SummaryState();
}

class _SummaryState extends State<SummaryScreen> {
  @override
  Widget build(BuildContext context) => const CycleLine();
}
''');
    expect(upsells('summary.dart'), contains('SummaryScreen → _SummaryState → CycleLine → review → openRaise → ProScreen'));
  });

  test("a member named on its class is that member alone; a comment, a string, another screen aren't upsells", () {
    write('parts.dart', '''
class Parts {
  const Parts();

  static String shortDate(DateTime d) => '\${d.day}';

  Widget body() => const ProBadge();
}

class SettingsScreen extends StatelessWidget {
  @override
  Widget build(BuildContext context) => const ProBadge();
}
''');
    write('summary.dart', '''
/// Not [ProScreen]: a comment.
String date(DateTime d) => Parts.shortDate(d);

String words() => 'ProScreen opens from Settings';

void settings(BuildContext context) => Navigator.push(context, MaterialPageRoute(builder: (_) => SettingsScreen()));
''');
    expect(upsells('summary.dart'), isEmpty);

    write('summary.dart', 'Widget parts() => const Parts().body();');
    expect(upsells('summary.dart'), ['parts → Parts → ProBadge'], reason: 'the class built: all of it');
  });
}
