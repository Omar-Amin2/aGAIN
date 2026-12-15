import 'dart:convert';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../app_routes.dart';
import '../l10n/l10n.dart';
import '../models/body_measurement.dart';
import '../models/inbody_scan.dart';
import '../services/inbody/inbody_sheet_parser.dart';
import '../services/inbody/sheet_text_reader.dart';
import '../services/photo_service.dart';
import '../services/upsell_policy.dart';
import '../state/body_store.dart';
import '../state/pro_controller.dart';
import '../state/settings_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../utils/units.dart';
import '../utils/validators.dart';
import '../widgets/adaptive.dart';
import '../widgets/buttons.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../widgets/pro_gate.dart';
import 'progress_photos_screen.dart';

/// Reads the photos' text; tests put a fake in.
@visibleForTesting
SheetTextReader sheetTextReader = const MethodChannelSheetTextReader();

/// Reading an InBody sheet is Pro's from the day it ships (decisions,
/// 18 Oct): offered once Pro is on sale, usable with Pro.
bool inBodyScanUsable(ProController p) => p.salesOpen && p.isPro;

/// "Scan a sheet" (Pro): a photo of an InBody result sheet from the camera
/// or the library, read on the phone, then the check screen, where the
/// lifter corrects every value before anything is saved. Without Pro it
/// opens the Pro screen, except [forCheckin]: a check-in a coach asked for
/// is free (coach-4), its body fat % included. Returns the scan saved; null
/// when they backed out.
Future<InBodyScan?> scanInBodySheet(BuildContext context, {bool forCheckin = false, double? initialWeightKg}) async {
  if (!forCheckin && !inBodyScanUsable(context.read<ProController>())) {
    await ProGate.open(context, from: UpsellPlace.measures);
    return null;
  }
  final photos = context.read<PhotoService>();
  final source = await showAdaptiveChooser<ImageSource>(
    context,
    title: tr('Scan an InBody sheet'),
    message: tr('Lay the sheet flat in good light, with all of it in the photo. It is read on this phone.'),
    options: [
      if (photos.cameraSupported)
        ChooserOption(value: ImageSource.camera, label: tr('Take a photo'), icon: AppIcons.camera),
      ChooserOption(value: ImageSource.gallery, label: tr('Choose a photo'), icon: AppIcons.gallery),
    ],
  );
  if (source == null || !context.mounted) return null;
  final XFile? file;
  try {
    file = source == ImageSource.camera ? await photos.takeSheetPhoto() : await photos.chooseSheetPhoto();
  } on PhotoException catch (e) {
    if (context.mounted) await explainPhotoFailure(context, e.failure);
    return null;
  }
  if (file == null || !context.mounted) return null;
  final path = file.path;
  final read = await _whileReading(context, () async {
    try {
      final lines = await sheetTextReader.read(path);
      return (lines, InBodySheetParser.parse(lines, now: clock.now()), null);
    } on SheetReadException catch (e) {
      debugPrint('InBody: reading failed: $e');
      return (const <OcrLine>[], null, e.failure);
    }
  });
  if (!context.mounted) return null;
  final (lines, reading, failure) = read;
  return Navigator.of(context).push<InBodyScan>(adaptiveFullscreenRoute(
    builder: (_) => InBodyScanScreen.read(
        photoPath: path,
        lines: lines,
        reading: reading,
        failure: failure,
        forCheckin: forCheckin,
        initialWeightKg: initialWeightKg),
  ));
}

/// "Type in a scan" (free): the check screen with nothing read; [forCheckin]
/// and [initialWeightKg] as [scanInBodySheet]'s.
Future<InBodyScan?> typeInBodyScan(BuildContext context, {bool forCheckin = false, double? initialWeightKg}) =>
    Navigator.of(context).push<InBodyScan>(adaptiveFullscreenRoute(
        builder: (_) => InBodyScanScreen.typed(forCheckin: forCheckin, initialWeightKg: initialWeightKg)));

/// Corrects or deletes a saved scan.
Future<void> editInBodyScan(BuildContext context, InBodyScan scan) => Navigator.of(context)
    .push<InBodyScan>(adaptiveFullscreenRoute(builder: (_) => InBodyScanScreen.edit(scan)));

/// "Reading the sheet…" over the screen while [read] runs: a second or two.
Future<T> _whileReading<T>(BuildContext context, Future<T> Function() read) async {
  final nav = Navigator.of(context, rootNavigator: true);
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => PopScope(
      canPop: false,
      child: AlertDialog(
        content: Row(children: [
          const SizedBox.square(dimension: 24, child: CircularProgressIndicator(strokeWidth: 3)),
          const SizedBox(width: AppSpacing.lg),
          Expanded(child: Text(tr('Reading the sheet…'))),
        ]),
      ),
    ),
  );
  try {
    return await read();
  } finally {
    nav.pop();
  }
}

/// The check screen (decisions, 18 Oct): an InBody result's main table, one
/// row a value, read from its photo ([InBodyScanScreen.read]), typed in
/// ([InBodyScanScreen.typed]) or saved before ([InBodyScanScreen.edit]).
/// Nothing is saved until the lifter taps Save scan here: a read value is
/// only a suggestion, marked as read, and one the parser couldn't find (or
/// found disagreeing with the others) says so. The sheet's photo is shown
/// above, to check against, and kept with the scan on this phone.
///
/// Typing a scan in is free; body fat % keeps its own rule (Pro to log
/// once Pro is on sale), so without Pro its row says Pro, unless the scan is
/// for a check-in ([forCheckin]). Masses show in Settings' unit and are
/// stored in kg.
class InBodyScanScreen extends StatefulWidget {
  const InBodyScanScreen.read({
    super.key,
    required String this.photoPath,
    required List<OcrLine> this.lines,
    required this.reading,
    this.failure,
    this.forCheckin = false,
    this.initialWeightKg,
  }) : editing = null;

  const InBodyScanScreen.typed({super.key, this.forCheckin = false, this.initialWeightKg})
      : photoPath = null,
        lines = null,
        reading = null,
        failure = null,
        editing = null;

  const InBodyScanScreen.edit(InBodyScan this.editing, {super.key})
      : photoPath = null,
        lines = null,
        reading = null,
        failure = null,
        initialWeightKg = null,
        forCheckin = false;

  /// The photo just taken or chosen.
  final String? photoPath;

  /// What text recognition found on it (for a fixture, in debug builds).
  final List<OcrLine>? lines;

  /// What was read from it; null when it couldn't be read ([failure]).
  final InBodyReading? reading;
  final SheetReadFailure? failure;
  final InBodyScan? editing;

  /// Saved for a coach's check-in: body fat % is free here.
  final bool forCheckin;

  /// A weight already typed on the check-in, for the weight row when the
  /// sheet gave none: the lifter doesn't enter it twice.
  final double? initialWeightKg;

  bool get isRead => photoPath != null;

  @override
  State<InBodyScanScreen> createState() => _InBodyScanScreenState();
}

class _InBodyScanScreenState extends State<InBodyScanScreen> {
  late final WeightUnit _unit = context.read<SettingsController>().bodyWeightUnit;
  late final Map<MeasurementKind, TextEditingController> _fields = {
    for (final k in MeasurementKind.scan) k: TextEditingController(text: _initial(k)),
  };
  late final TextEditingController _note = TextEditingController(text: widget.editing?.note ?? '');
  late DateTime _takenAt = widget.editing?.measuredAt ?? widget.reading?.measuredAt ?? clock.now();
  final _errors = <MeasurementKind, String>{};
  String? _error;
  bool _saving = false;

  /// Body fat % is Pro to log once Pro is on sale; one already saved stays
  /// editable (nothing you made is locked).
  late final bool _fatLocked = !widget.forCheckin &&
      !context.read<ProController>().earlyAccessUsable &&
      widget.editing?.values[MeasurementKind.bodyFat] == null;

  String _initial(MeasurementKind k) {
    final v = widget.editing?.valueOf(k) ??
        widget.reading?.values[k] ??
        (k == MeasurementKind.weight ? widget.initialWeightKg : null);
    return v == null ? '' : formatNumber(k.toDisplay(v, _unit));
  }

  @override
  void dispose() {
    for (final c in _fields.values) {
      c.dispose();
    }
    _note.dispose();
    super.dispose();
  }

  File? get _photo {
    if (widget.photoPath case final path?) return File(path);
    final editing = widget.editing;
    return editing == null ? null : context.read<PhotoService>().sheetPhotoOf(editing.id);
  }

  /// The values to save, in stored units, or null with [_errors] set.
  Map<MeasurementKind, double>? _values() {
    _errors.clear();
    final out = <MeasurementKind, double>{};
    for (final MapEntry(key: kind, value: field) in _fields.entries) {
      if (kind == MeasurementKind.bodyFat && _fatLocked) continue;
      final text = field.text.trim();
      if (text.isEmpty) continue;
      final shown = Validators.parseDouble(text);
      if (shown == null) {
        _errors[kind] = tr('Enter a number');
        continue;
      }
      if (shown <= 0) {
        _errors[kind] = tr('Must be above 0');
        continue;
      }
      final stored = kind.fromDisplay(shown, _unit);
      if (!kind.accepts(stored)) {
        _errors[kind] = tr('Too high for {0}', [kind.label.toLowerCase()]);
        continue;
      }
      out[kind] = stored;
    }
    return _errors.isEmpty ? out : null;
  }

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    final values = _values();
    if (values == null) {
      setState(() => _error = null);
      return;
    }
    if (values.isEmpty) {
      setState(() => _error = tr('Enter at least one value from the sheet.'));
      return;
    }
    final body = context.read<BodyStore>();
    final photos = context.read<PhotoService>();
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      _saving = true;
      _error = null;
    });
    final InBodyScan saved;
    try {
      saved = await body.saveScan(
          values: values, measuredAt: _takenAt, note: _note.text, editing: widget.editing);
    } catch (e) {
      debugPrint('InBody: save failed: $e');
      if (mounted) {
        setState(() {
          _saving = false;
          _error = tr("Couldn't save the scan. Try again.");
        });
      }
      return;
    }
    if (widget.photoPath case final path?) {
      try {
        photos.keepSheetPhoto(saved.id, path);
      } catch (e) {
        // The values are saved; only the photo to look back at is missing.
        debugPrint('InBody: keeping the sheet photo failed: $e');
      }
    }
    nav.pop(saved);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(tr('Scan saved: {0}', [plural(values.length, 'value')]))));
  }

  Future<void> _delete() async {
    final scan = widget.editing!;
    final ok = await confirmDialog(
      context,
      title: tr('Delete this scan?'),
      message: tr('Its values and its sheet photo on this phone go. This can\'t be undone.'),
      confirmLabel: tr('Delete scan'),
    );
    if (!ok || !mounted) return;
    final body = context.read<BodyStore>();
    final photos = context.read<PhotoService>();
    final messenger = ScaffoldMessenger.of(context);
    final nav = Navigator.of(context);
    try {
      await body.deleteScan(scan.id);
      photos.deleteSheetPhoto(scan.id);
    } catch (e) {
      debugPrint('InBody: delete failed: $e');
      if (mounted) setState(() => _error = tr("Couldn't delete the scan. Try again."));
      return;
    }
    nav.pop();
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(tr('Scan deleted'))));
  }

  Future<void> _pickDay() async {
    final day = await showDatePicker(
      context: context,
      initialDate: _takenAt,
      firstDate: DateTime(2000),
      lastDate: clock.now(),
    );
    if (day == null) return;
    setState(() => _takenAt = DateTime(day.year, day.month, day.day, _takenAt.hour, _takenAt.minute));
  }

  /// A fixture for test/fixtures/inbody/photos (its README): debug builds.
  Future<void> _copyDump() async {
    final values = _values() ?? const {};
    final reading = widget.reading;
    await Clipboard.setData(ClipboardData(
      text: const JsonEncoder.withIndent(' ').convert({
        'note': 'Real photo, ${DateFormat.yMMMd().format(clock.now())}',
        'expect': {
          'model': reading?.model,
          'date': reading?.measuredAt?.toIso8601String().substring(0, 16),
          'heightCm': reading?.heightCm,
          'inPounds': reading?.inPounds ?? false,
          'values': {for (final MapEntry(:key, :value) in values.entries) key.dbName: value},
          'flagged': const [],
        },
        'lines': [for (final l in widget.lines!) l.toJson()],
      }),
    ));
    if (mounted) showSnack(context, tr('Copied the text-recognition dump'));
  }

  String get _title => widget.editing != null
      ? tr('Edit scan')
      : widget.isRead
          ? tr('Check your scan')
          : tr('Type in a scan');

  /// What the read found, in a line.
  String? get _summary {
    if (!widget.isRead) return null;
    final reading = widget.reading;
    if (reading == null || reading.isEmpty) {
      return widget.failure == SheetReadFailure.unavailable
          ? tr("This phone can't read photos yet (Google Play is still setting it up). Type the values from the sheet below, or try again later.")
          : tr("Couldn't read this photo. Type the values from the sheet below, or try a sharper photo of the whole sheet.");
    }
    final read = reading.values.length;
    final from = reading.model == null ? tr('the sheet') : reading.model!;
    return tr('Read {0} of {1} values from {2}. Check each one against the sheet before saving.',
        [read, MeasurementKind.scan.length, from]);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = Theme.of(context).textTheme;
    final photo = _photo;
    final summary = _summary;
    final reading = widget.reading;
    return GlassScaffold(
      appBar: AppBar(
        title: Text(_title),
        actions: [
          if (kDebugMode && (widget.lines?.isNotEmpty ?? false))
            IconButton(icon: const Icon(Icons.data_object), tooltip: 'Copy text-recognition dump', onPressed: _copyDump),
          if (widget.editing != null)
            IconButton(icon: Icon(AppIcons.delete), tooltip: tr('Delete scan'), onPressed: _saving ? null : _delete),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.xl * 2),
        children: [
          if (photo != null) ...[
            Semantics(
              button: true,
              label: tr('The sheet photo. Opens it larger.'),
              child: GestureDetector(
                onTap: () => Navigator.of(context).push(adaptiveFullscreenRoute<void>(
                  builder: (_) => _SheetPhotoPage(photo),
                )),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(AppRadii.md),
                  child: Image.file(photo,
                      height: 180,
                      fit: BoxFit.cover,
                      excludeFromSemantics: true,
                      errorBuilder: (_, _, _) => const SizedBox(height: 180)),
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
          ],
          if (summary != null) ...[
            Text(summary, style: context.secondaryText),
            const SizedBox(height: AppSpacing.md),
          ],
          GlassPanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final kind in MeasurementKind.scan) ...[
                  _ValueRow(
                    kind: kind,
                    controller: _fields[kind]!,
                    unit: _unit,
                    error: _errors[kind],
                    locked: kind == MeasurementKind.bodyFat && _fatLocked,
                    status: reading == null
                        ? null
                        : reading.flagged.contains(kind)
                            ? _Status.check
                            : reading.values.containsKey(kind)
                                ? _Status.read
                                : _Status.missing,
                    enabled: !_saving,
                  ),
                  if (kind != MeasurementKind.scan.last) const SizedBox(height: AppSpacing.md),
                ],
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          GlassPanel(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.sm),
            onTap: _saving ? null : _pickDay,
            // At large text the date wraps under its own half, not off the edge.
            child: Row(children: [
              Expanded(child: Text(tr('Taken'), style: t.bodyLarge)),
              Flexible(
                child: Text(
                  DateFormat.yMMMd().add_jm().format(_takenAt),
                  textAlign: TextAlign.end,
                  style: TextStyle(color: p.accentText, fontWeight: FontWeight.w600),
                ),
              ),
            ]),
          ),
          const SizedBox(height: AppSpacing.md),
          TextField(
            controller: _note,
            enabled: !_saving,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(labelText: tr('Note (optional)'), hintText: tr('Gym, time of day, fasted…')),
          ),
          if (_error != null) ...[
            const SizedBox(height: AppSpacing.md),
            InlineError(_error!),
          ],
          const SizedBox(height: AppSpacing.lg),
          PrimaryButton(label: tr('Save scan'), loading: _saving, onPressed: _saving ? null : _save),
        ],
      ),
    );
  }
}

enum _Status { read, missing, check }

/// One value: its label, its field in the unit shown, and what the read
/// made of it.
class _ValueRow extends StatelessWidget {
  const _ValueRow({
    required this.kind,
    required this.controller,
    required this.unit,
    required this.error,
    required this.locked,
    required this.status,
    required this.enabled,
  });

  final MeasurementKind kind;
  final TextEditingController controller;
  final WeightUnit unit;
  final String? error;
  final bool locked;
  final _Status? status;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final suffix = kind.displayUnit(unit);
    if (locked) {
      return MergeSemantics(
        child: Row(children: [
          Expanded(child: Text(kind.label)),
          TextButton(
            onPressed: () => ProGate.open(context, from: UpsellPlace.measures),
            child: Text(tr('{0} · Pro', [kind.label])),
          ),
        ]),
      );
    }
    final helper = switch (status) {
      _Status.read => tr('Read from the sheet'),
      _Status.missing => tr('Not found on the photo: type it from the sheet'),
      _Status.check => tr("Check this one: it doesn't add up with the others"),
      null => null,
    };
    return TextField(
      controller: controller,
      enabled: enabled,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
      textInputAction: TextInputAction.next,
      decoration: InputDecoration(
        labelText: kind.label,
        suffixText: suffix.isEmpty ? null : suffix,
        helperText: error == null ? helper : null,
        helperStyle: status == _Status.check ? TextStyle(color: p.warningText) : null,
        errorText: error,
      ),
    );
  }
}

/// The sheet photo, full screen, to pinch in on the small print.
class _SheetPhotoPage extends StatelessWidget {
  const _SheetPhotoPage(this.photo);
  final File photo;

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
          title: Text(tr('Sheet photo')),
        ),
        body: InteractiveViewer(
          maxScale: 6,
          child: Center(
              child: Image.file(photo,
                  semanticLabel: tr('The InBody sheet photo'), errorBuilder: (_, _, _) => const SizedBox.shrink())),
        ),
      );
}
