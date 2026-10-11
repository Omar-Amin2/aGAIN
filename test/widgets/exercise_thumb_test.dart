// ExerciseThumb: what it shows, in order (the lifter's machine photo, the
// demo pack's still, the first demo frame bundled with the app, the same
// frame downloaded before, the pictogram), that a list never waits for the
// network (offline it stays the pictogram and stops asking), that a frame
// landing replaces the pictogram, and what a screen reader hears.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/services/demo_media.dart';
import 'package:workout_tracker/services/demo_service.dart';
import 'package:workout_tracker/services/photo_service.dart';
import 'package:workout_tracker/theme/app_palette.dart';
import 'package:workout_tracker/theme/app_theme.dart';
import 'package:workout_tracker/widgets/exercise_thumb.dart';
import 'package:workout_tracker/widgets/first_frame_image.dart';
import 'package:workout_tracker/widgets/muscle_pictogram.dart';

/// A 1 × 1 PNG, so files decode.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);

/// A starter exercise: its frames ship with the app.
const _backSquat = Exercise(
  id: 'seed-back-squat',
  name: 'Back Squat',
  muscleGroup: MuscleGroups.legs,
  equipmentType: 'Barbell',
  demoImages: ['Barbell_Squat/0.jpg', 'Barbell_Squat/1.jpg'],
  primaryMuscles: ['quadriceps'],
);

/// A library exercise whose frames are downloaded when needed.
const _shrug = Exercise(
  id: 'fedb-Barbell_Shrug',
  name: 'Barbell Shrug',
  muscleGroup: MuscleGroups.back,
  equipmentType: 'Barbell',
  demoImages: ['Barbell_Shrug/0.jpg', 'Barbell_Shrug/1.jpg'],
  primaryMuscles: ['traps'],
);

/// The image providers on screen, through their ResizeImage.
List<ImageProvider> _images(WidgetTester tester) => [
      for (final i in tester.widgetList<Image>(find.byType(Image)))
        i.image is ResizeImage ? (i.image as ResizeImage).imageProvider : i.image,
    ];

void main() {
  late Directory dir;
  late Directory documents;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('wt_thumb_demos');
    documents = Directory.systemTemp.createTempSync('wt_thumb_docs');
  });
  tearDown(() {
    dir.deleteSync(recursive: true);
    documents.deleteSync(recursive: true);
  });

  void cache(String path) => File('${dir.path}/$path')
    ..createSync(recursive: true)
    ..writeAsBytesSync(_png);

  String machinePhoto() {
    File('${documents.path}/machine_photos/rack.png')
      ..createSync(recursive: true)
      ..writeAsBytesSync(_png);
    return 'machine_photos/rack.png';
  }

  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    required DemoService demos,
    AppPalette palette = AppPalettes.competition,
  }) async {
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider.value(value: demos),
        Provider.value(value: PhotoService.forTesting(documents)),
      ],
      child: MaterialApp(
        theme: buildAppTheme(palette),
        home: Scaffold(body: Center(child: child)),
      ),
    ));
  }

  test('the order: machine photo, the pack\'s still, the bundled frame, the downloaded one, the pictogram',
      () {
    final photos = PhotoService.forTesting(documents);
    final pack = DemoPack.parse(jsonEncode({
      'baseUrl': 'https://cdn.example.com/',
      'exercises': {
        'seed-back-squat': {'file': 'back_squat.mp4', 'thumbnail': 'back_squat.png'},
      },
    }));
    final demos = DemoService.withOptions(dir, pack: pack);
    final withPhoto = _backSquat.withPhoto(machinePhoto());
    cache('pack/back_squat.png');

    expect(resolveThumbnail(withPhoto, photos: photos, demos: demos),
        isA<MachinePhotoThumbnail>().having((t) => t.file.path, 'file', endsWith('rack.png')));
    expect(resolveThumbnail(_backSquat, photos: photos, demos: demos),
        isA<DemoThumbnail>().having((t) => t.still.source, 'source', isA<DemoDownload>()),
        reason: 'the pack\'s still, downloaded');

    final noPack = DemoService(dir);
    expect(resolveThumbnail(_backSquat, photos: photos, demos: noPack),
        isA<DemoThumbnail>().having(
            (t) => t.still.source, 'source', const DemoAsset('assets/demos/Barbell_Squat_0.webp')));
    expect(resolveThumbnail(_shrug, photos: photos, demos: noPack), isA<PictogramThumbnail>(),
        reason: 'nothing on the phone, and a list never waits');
    cache('Barbell_Shrug/0.jpg');
    expect(resolveThumbnail(_shrug, photos: photos, demos: noPack),
        isA<DemoThumbnail>().having((t) => t.still.source, 'source',
            DemoDownload(url: DemoService.urlFor('Barbell_Shrug/0.jpg'), cachePath: 'Barbell_Shrug/0.jpg')));

    // A photo whose file is gone falls through to the demo.
    final lost = _backSquat.withPhoto('machine_photos/gone.png');
    expect(resolveThumbnail(lost, photos: photos, demos: noPack), isA<DemoThumbnail>());
    // A custom exercise, and no services at all.
    const mine = Exercise(id: 'c1', name: 'Mine', muscleGroup: MuscleGroups.core, equipmentType: 'Other');
    expect(resolveThumbnail(mine, photos: photos, demos: noPack), isA<PictogramThumbnail>());
    expect(resolveThumbnail(_backSquat), isA<PictogramThumbnail>());
  });

  testWidgets('a starter exercise shows its bundled start frame, cropped square, named for a screen reader',
      (tester) async {
    var requests = 0;
    final demos = DemoService.withOptions(dir, fetchThumbnails: true, client: MockClient((_) async {
      requests++;
      return http.Response('', 404);
    }));
    final semantics = tester.ensureSemantics();
    await pump(tester, const ExerciseThumb(exercise: _backSquat), demos: demos);
    await tester.pump();
    final image = tester.widget<Image>(find.byType(Image));
    expect(_images(tester).single, const AssetImage('assets/demos/Barbell_Squat_0.webp'));
    expect((image.image as ResizeImage).height, 48 * tester.view.devicePixelRatio,
        reason: 'decoded at the thumbnail\'s size');
    expect(image.fit, BoxFit.cover);
    expect(image.alignment, Alignment.center);
    expect(find.byType(MusclePictogram), findsNothing);
    expect(requests, 0, reason: 'nothing to download');
    expect(tester.getSemantics(find.byType(ExerciseThumb)),
        matchesSemantics(label: 'Back Squat', isImage: true));
    expect(tester.getSize(find.byType(ExerciseThumb)), const Size.square(48));
    semantics.dispose();
  });

  testWidgets('offline, it shows the pictogram at once, asks once, and stops asking', (tester) async {
    var requests = 0;
    final demos = DemoService.withOptions(dir, fetchThumbnails: true, client: MockClient((_) async {
      requests++;
      throw const SocketException('offline');
    }));
    await pump(tester, const ExerciseThumb(exercise: _shrug, size: 44), demos: demos);
    expect(find.byType(MusclePictogram), findsOneWidget, reason: 'never waits');
    expect(find.byType(Image), findsNothing);
    await tester.pump();
    expect(requests, 1, reason: 'the first frame, in the background');
    // Rebuilt, and another list's thumbnail of it: no new request.
    await pump(tester, const Column(children: [ExerciseThumb(exercise: _shrug), ExerciseThumb(exercise: _shrug, size: 32)]),
        demos: demos);
    await tester.pump();
    expect(requests, 1, reason: 'paused while offline');
    expect(find.byType(MusclePictogram), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('with no background downloads (tests, a fresh DemoService) it just shows the pictogram',
      (tester) async {
    var requests = 0;
    final demos = DemoService(dir, MockClient((_) async {
      requests++;
      return http.Response.bytes(_png, 200);
    }));
    await pump(tester, const ExerciseThumb(exercise: _shrug), demos: demos);
    await tester.pump();
    expect(find.byType(MusclePictogram), findsOneWidget);
    expect(requests, 0);
  });

  testWidgets('when the frame lands, the pictogram gives way to it', (tester) async {
    final gate = Completer<void>();
    final demos = DemoService.withOptions(dir, fetchThumbnails: true, client: MockClient((_) async {
      await gate.future;
      return http.Response.bytes(_png, 200, headers: {'content-type': 'image/jpeg'});
    }));
    await pump(tester, const ExerciseThumb(exercise: _shrug), demos: demos);
    await tester.pump();
    expect(find.byType(MusclePictogram), findsOneWidget);
    gate.complete();
    // Writing the file is real I/O, which only moves outside fake time.
    for (var i = 0; i < 50 && _images(tester).isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump();
    }
    expect(_images(tester).single, isA<FileImage>().having((f) => f.file.path, 'file', endsWith('Barbell_Shrug/0.jpg')));
    expect(find.byType(MusclePictogram), findsNothing);
  });

  testWidgets('the machine photo wins, with its badge', (tester) async {
    final demos = DemoService(dir);
    await pump(tester, ExerciseThumb(exercise: _backSquat.withPhoto(machinePhoto()), showCameraBadge: true),
        demos: demos);
    await tester.pump();
    expect(_images(tester).single, isA<FileImage>().having((f) => f.file.path, 'file', endsWith('rack.png')));
    expect(find.byIcon(Icons.photo_rounded), findsOneWidget, reason: 'the badge says a photo is there');
    await pump(tester, const ExerciseThumb(exercise: _backSquat, showCameraBadge: true), demos: demos);
    expect(find.byIcon(Icons.photo_camera_rounded), findsOneWidget, reason: 'or that one can be added');
  });

  testWidgets('a pack\'s animation shows only its first frame in a list', (tester) async {
    final pack = DemoPack.parse(jsonEncode({
      'baseUrl': 'https://cdn.example.com/',
      'exercises': {
        'fedb-Barbell_Shrug': {'file': 'shrug.gif', 'focus': [0, -0.5]},
      },
    }));
    cache('pack/shrug.gif');
    await pump(tester, const ExerciseThumb(exercise: _shrug), demos: DemoService.withOptions(dir, pack: pack));
    final image = tester.widget<Image>(find.byType(Image));
    expect(image.image, isA<FirstFrameImage>().having((f) => f.file!.path, 'file', endsWith('pack/shrug.gif')));
    expect((image.image as FirstFrameImage).height, 48 * tester.view.devicePixelRatio);
    expect(image.alignment, const Alignment(0, -0.5), reason: 'the pack\'s crop');
  });

  testWidgets('beside its name it stays out of the semantics tree', (tester) async {
    final semantics = tester.ensureSemantics();
    await pump(
      tester,
      const MergeSemantics(
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          ExerciseThumb(exercise: _backSquat, excludeFromSemantics: true),
          Text('Back Squat'),
        ]),
      ),
      demos: DemoService(dir),
    );
    expect(find.bySemanticsLabel('Back Squat'), findsOneWidget, reason: 'the name once, not twice');
    expect(tester.getSemantics(find.byType(Row)), matchesSemantics(label: 'Back Squat'));
    semantics.dispose();
  });

  testWidgets('without the services (a bare widget) it is the pictogram', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(AppPalettes.competitionChalk),
      home: const Scaffold(body: ExerciseThumb(exercise: _backSquat, size: 36)),
    ));
    expect(find.byType(MusclePictogram), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
