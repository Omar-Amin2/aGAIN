// The glass widgets are the Material widgets underneath (P2 #1, #2): the
// right widget, role and state, with the look coming from the theme.
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/theme/app_palette.dart';
import 'package:workout_tracker/theme/app_theme.dart';
import 'package:workout_tracker/widgets/buttons.dart';
import 'package:workout_tracker/widgets/common.dart';
import 'package:workout_tracker/widgets/glass.dart';

const _p = AppPalettes.competition;

Future<void> pumpOn(WidgetTester tester, Widget child, {bool highContrast = false}) =>
    tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(_p),
      home: MediaQuery(
        data: MediaQueryData(highContrast: highContrast),
        child: Scaffold(body: Center(child: child)),
      ),
    ));

void main() {
  group('GlassPanel', () {
    testWidgets('is a transparent, flat Card under the blur', (tester) async {
      await pumpOn(tester, const GlassPanel(child: Text('Panel')));
      final card = tester.widget<Card>(find.byType(Card));
      expect(card.color, _p.glassFill);
      expect(card.elevation, 0);
      expect((card.shape! as RoundedRectangleBorder).side.color, _p.glassBorder);
      expect(find.ancestor(of: find.byType(Card), matching: find.byType(BackdropFilter)),
          findsOneWidget);
    });

    testWidgets('blur: false, or the system asking for more contrast, makes it solid',
        (tester) async {
      for (final (blur, highContrast) in [(false, false), (true, true)]) {
        await pumpOn(tester, GlassPanel(blur: blur, child: const Text('Panel')),
            highContrast: highContrast);
        expect(tester.widget<Card>(find.byType(Card)).color, Color.alphaBlend(_p.glassFill, _p.base));
        expect(find.byType(BackdropFilter), findsNothing);
      }
    });

    testWidgets('a tappable panel is one button that reads its content', (tester) async {
      final semantics = tester.ensureSemantics();
      var taps = 0;
      await pumpOn(tester, GlassPanel(onTap: () => taps++, child: const Text('Push Day')));
      expect(tester.getSemantics(find.text('Push Day')),
          isSemantics(label: 'Push Day', isButton: true, hasTapAction: true));
      await tester.tap(find.text('Push Day'));
      expect(taps, 1);
      semantics.dispose();
    });
  });

  group('PrimaryButton', () {
    testWidgets('is an ElevatedButton in the plate colours, with the lower lip', (tester) async {
      var taps = 0;
      await pumpOn(tester, PrimaryButton(label: 'Start workout', onPressed: () => taps++));
      final button = find.byType(ElevatedButton);
      expect(button, findsOneWidget);
      final theme = Theme.of(tester.element(button)).elevatedButtonTheme.style!;
      expect(theme.backgroundBuilder, isNotNull, reason: 'the lip');
      expect(theme.shape!.resolve({}), isA<RoundedRectangleBorder>());
      final material = tester.widget<Material>(
          find.descendant(of: button, matching: find.byType(Material)).first);
      expect(material.color, _p.primary);
      expect(tester.getSize(button).height, 54);
      await tester.tap(button);
      expect(taps, 1);
    });

    testWidgets('loading or without an action it is disabled and dimmed', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpOn(tester, PrimaryButton(label: 'Save', loading: true, onPressed: () {}));
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(tester.widget<ElevatedButton>(find.byType(ElevatedButton)).onPressed, isNull);
      expect(tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity, 0.5);

      await pumpOn(tester, const PrimaryButton(label: 'Save', onPressed: null));
      expect(tester.getSemantics(find.byType(ElevatedButton)),
          isSemantics(isButton: true, hasEnabledState: true, isEnabled: false));
      semantics.dispose();
    });
  });

  testWidgets('GlassButton is an OutlinedButton on glass, in its own colour', (tester) async {
    await pumpOn(tester,
        GlassButton(label: 'Discard', color: _p.dangerText, icon: Icons.delete, onPressed: () {}));
    final button = tester.widget<OutlinedButton>(find.byType(OutlinedButton));
    expect(button.style!.foregroundColor!.resolve({}), _p.dangerText);
    expect(
        Theme.of(tester.element(find.byType(OutlinedButton)))
            .outlinedButtonTheme
            .style!
            .backgroundColor!
            .resolve({}),
        _p.glassFill);
    expect(find.ancestor(of: find.byType(OutlinedButton), matching: find.byType(BackdropFilter)),
        findsOneWidget);
  });

  testWidgets('GlassIconButton is an IconButton: a 44 dp circle in a 48 dp named target',
      (tester) async {
    final semantics = tester.ensureSemantics();
    var taps = 0;
    await pumpOn(tester,
        GlassIconButton(icon: Icons.close, tooltip: 'Leave workout', onPressed: () => taps++));
    expect(find.byType(IconButton), findsOneWidget);
    final target = find.byTooltip('Leave workout');
    expect(tester.getSize(target), const Size.square(48));
    expect(
        tester.getSize(find.descendant(of: find.byType(IconButton), matching: find.byType(Material))),
        const Size.square(44));
    expect(tester.getSemantics(target),
        isSemantics(tooltip: 'Leave workout', isButton: true, hasTapAction: true, isEnabled: true));
    await tester.tapAt(tester.getTopLeft(target) + const Offset(1, 1));
    expect(taps, 1, reason: 'the margin outside the circle counts');
    semantics.dispose();
  });

  testWidgets('GlassSegmented is a SegmentedButton with 48 dp segments', (tester) async {
    final semantics = tester.ensureSemantics();
    var picked = 'Day';
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(_p),
      home: Scaffold(
        body: StatefulBuilder(
          builder: (context, setState) => GlassSegmented<String>(
            values: const ['Day', 'Week', 'Month'],
            selected: picked,
            labelOf: (v) => v,
            onChanged: (v) => setState(() => picked = v),
          ),
        ),
      ),
    ));
    expect(find.byType(SegmentedButton<String>), findsOneWidget);
    expect(tester.getSemantics(find.text('Day')), isSemantics(label: 'Day', isSelected: true));
    for (final label in ['Day', 'Week', 'Month']) {
      expect(tester.getSemantics(find.text(label)).rect.height, greaterThanOrEqualTo(48));
    }
    await tester.tap(find.text('Week'));
    await tester.pumpAndSettle();
    expect(picked, 'Week');
    expect(tester.getSemantics(find.text('Week')), isSemantics(label: 'Week', isSelected: true));
    semantics.dispose();
  });

  testWidgets("GlassSegmented never cuts a label: its short labels, then one row each (F123)", (tester) async {
    Future<SegmentedButton<String>> pumpAt(double width, {bool short = false}) async {
      await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(_p),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: width,
              child: GlassSegmented<String>(
                values: const ['Beginner', 'Intermediate', 'Advanced'],
                selected: 'Beginner',
                labelOf: (v) => v,
                shortLabelOf: short ? (v) => v.substring(0, 3) : null,
                onChanged: (_) {},
              ),
            ),
          ),
        ),
      ));
      // Measured at its own width a frame after the first.
      await tester.pumpAndSettle();
      return tester.widget<SegmentedButton<String>>(find.byType(SegmentedButton<String>));
    }

    expect((await pumpAt(1000)).direction, Axis.horizontal, reason: 'room for all three');
    expect(find.text('Intermediate'), findsOneWidget);
    expect((await pumpAt(300, short: true)).direction, Axis.horizontal);
    expect(find.text('Int'), findsOneWidget, reason: 'the short labels fit');
    expect((await pumpAt(300)).direction, Axis.vertical, reason: 'no short labels: one row each');
    final texts = find.descendant(of: find.byType(SegmentedButton<String>), matching: find.byType(RichText));
    for (final e in texts.evaluate()) {
      expect((e.renderObject! as RenderParagraph).didExceedMaxLines, isFalse);
    }
  });

  // SegmentedButton lays out from its last segment in right-to-left text,
  // stacked too: an Arabic stack read bottom to top.
  testWidgets('GlassSegmented stacked right to left still reads top to bottom, each tap its own value',
      (tester) async {
    final semantics = tester.ensureSemantics();
    const values = ['Beginner', 'Intermediate', 'Advanced'];
    var picked = 'Intermediate';
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(_p),
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          body: Center(
            child: SizedBox(
              width: 300,
              child: StatefulBuilder(
                builder: (context, setState) => GlassSegmented<String>(
                  values: values,
                  selected: picked,
                  labelOf: (v) => v,
                  onChanged: (v) => setState(() => picked = v),
                ),
              ),
            ),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(tester.widget<SegmentedButton<String>>(find.byType(SegmentedButton<String>)).direction, Axis.vertical);
    final tops = [for (final v in values) tester.getTopLeft(find.text(v)).dy];
    expect(tops[0], lessThan(tops[1]));
    expect(tops[1], lessThan(tops[2]));
    expect(tester.getSemantics(find.text('Intermediate')), isSemantics(label: 'Intermediate', isSelected: true));
    expect(tester.getSemantics(find.text('Beginner')), isSemantics(label: 'Beginner', isSelected: false));

    // A screen reader goes top to bottom too.
    final read = <String>[];
    void visit(SemanticsNode node) {
      if (values.contains(node.label)) read.add(node.label);
      for (final child in node.debugListChildrenInOrder(DebugSemanticsDumpOrder.traversalOrder)) {
        visit(child);
      }
    }

    visit(tester.binding.renderViews.first.owner!.semanticsOwner!.rootSemanticsNode!);
    expect(read, values);

    for (final v in [values.first, values.last]) {
      await tester.tap(find.text(v));
      await tester.pumpAndSettle();
      expect(picked, v);
      expect(tester.getSemantics(find.text(v)), isSemantics(label: v, isSelected: true));
    }
    semantics.dispose();
  });

  testWidgets('GlassChip is a ChoiceChip, FilterChip or ActionChip with a 48 dp target',
      (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpOn(
      tester,
      Wrap(children: [
        GlassChip(label: '1:30', selected: true, onTap: () {}),
        GlassChip.filter(label: 'Legs', selected: false, onTap: () {}),
        GlassChip.action(label: '+ Slow negatives', onTap: () {}),
      ]),
    );
    expect(find.widgetWithText(ChoiceChip, '1:30'), findsOneWidget);
    expect(find.widgetWithText(FilterChip, 'Legs'), findsOneWidget);
    expect(find.widgetWithText(ActionChip, '+ Slow negatives'), findsOneWidget);
    expect(tester.getSemantics(find.text('1:30')), isSemantics(isSelected: true, isButton: true));
    for (final label in ['1:30', 'Legs', '+ Slow negatives']) {
      expect(tester.getSemantics(find.text(label)).rect.height, greaterThanOrEqualTo(48));
    }
    semantics.dispose();
  });

  group('GlassScaffold', () {
    testWidgets('passes its slots to the Scaffold; the backdrop runs behind the app bar',
        (tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(_p),
        home: GlassScaffold(
          appBar: AppBar(title: const Text('Library')),
          floatingActionButton: FloatingActionButton.extended(
              onPressed: () {}, label: const Text('New routine')),
          endDrawer: const Drawer(child: Text('Drawer')),
          body: const Text('Body'),
        ),
      ));
      final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
      expect(scaffold.appBar, isA<AppBar>());
      expect(scaffold.extendBodyBehindAppBar, isTrue);
      expect(scaffold.floatingActionButtonLocation, FloatingActionButtonLocation.endFloat);
      expect(scaffold.endDrawerEnableOpenDragGesture, isFalse,
          reason: "the right-edge swipe is Android's back gesture");
      expect(find.text('New routine'), findsOneWidget);

      tester.state<ScaffoldState>(find.byType(Scaffold)).openEndDrawer();
      await tester.pumpAndSettle();
      expect(find.text('Drawer'), findsOneWidget);
    });

    testWidgets('without an app bar it lays out as before', (tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(_p),
        home: const GlassScaffold(body: Text('Body')),
      ));
      final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
      expect(scaffold.appBar, isNull);
      expect(scaffold.extendBodyBehindAppBar, isFalse);
      expect(scaffold.floatingActionButton, isNull);
    });
  });
}
