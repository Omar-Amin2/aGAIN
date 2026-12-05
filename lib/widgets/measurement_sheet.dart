import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../config/pro_features.dart';
import '../models/body_measurement.dart';
import '../models/progress_photo.dart';
import '../state/body_store.dart';
import '../services/upsell_policy.dart';
import 'pro_gate.dart';
import '../screens/progress_photos_screen.dart';
import '../services/photo_service.dart';
import '../state/pro_controller.dart';
import '../state/progress_photo_store.dart';
import '../state/settings_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../utils/units.dart';
import '../utils/validators.dart';
import 'adaptive.dart';
import 'buttons.dart';
import 'common.dart';
import 'keyboard_dismiss.dart';
import 'progress_photo_image.dart';
import 'undo_snack.dart';
import '../l10n/l10n.dart';

/// What [showMeasurementSheet] did: saved [measurement] (new or corrected),
/// or, with [deleted], asked for it to be deleted (the caller deletes it,
/// with Undo: [deleteMeasurementWithUndo]).
class MeasurementSheetResult {
  const MeasurementSheetResult.saved(this.measurement, {this.unlinkedPhotoId, this.earlier = const []})
      : deleted = false;
  const MeasurementSheetResult.deleted(this.measurement)
      : deleted = true,
        unlinkedPhotoId = null,
        earlier = const [];

  final BodyMeasurement measurement;
  final bool deleted;

  /// Logged before [measurement] in the same sheet ("Save and add another"),
  /// oldest first.
  final List<BodyMeasurement> earlier;

  /// The progress photo a corrected entry was linked to and no longer is
  /// (its Remove photo): the save's snackbar offers Undo, which links it
  /// again ([announceMeasurementSaved]).
  final String? unlinkedPhotoId;
}

/// "Log measurement" (logging.md §16.2), or "Edit measurement" for
/// [editing]: the kind as chips, the value in Settings' unit (kg or lb,
/// cm or in; stored metric, §16.4), the day ([showDatePicker], today at
/// the latest), a note and the progress photo it was taken with (H21): one
/// already in the app, or a new one from the camera or the library, saved
/// with the entry. Once Pro is on sale a free lifter logs body weight
/// and waist; the other kinds' chips open Pro ([EarlyAccess]).
///
/// With [allowAnother] (Measures' own Log, not the weigh-in shortcuts in
/// Trends and Settings), a new entry also offers "Save and add another",
/// which keeps the day and the photo and moves on to the next kind: a
/// check-in of several tape measurements in one sheet (hevy-reference §4.5).
///
/// Null when the sheet is closed without saving; closed after "Save and add
/// another", the last of those, with the rest in `earlier`.
Future<MeasurementSheetResult?> showMeasurementSheet(
  BuildContext context, {
  MeasurementKind kind = MeasurementKind.weight,
  BodyMeasurement? editing,
  bool allowAnother = false,
}) async {
  // The X, the barrier, a drag down and Back all pop null: what was logged
  // meanwhile is kept here.
  final logged = <BodyMeasurement>[];
  final popped = await showGlassSheet<MeasurementSheetResult>(
    context,
    builder: (_) => MeasurementForm(
      kind: editing?.kind ?? kind,
      editing: editing,
      onAnother: allowAnother && editing == null ? logged.add : null,
    ),
  );
  if (popped != null || logged.isEmpty) return popped;
  return MeasurementSheetResult.saved(logged.last, earlier: logged.sublist(0, logged.length - 1));
}

/// What a snackbar says after the sheet saved [m]: "Body weight logged".
String measurementSavedMessage(BodyMeasurement m, {required bool edited}) =>
    edited ? tr('{0} saved', [m.kind.label]) : tr('{0} logged', [m.kind.label]);

/// After the sheet saved [result]: "Body weight logged", or, when the save
/// took the entry's progress photo off it, the app's Undo snackbar
/// ([showUndoSnack], UX round 1: "an undo for removing anything"), whose
/// Undo links the photo again.
void announceMeasurementSaved(BuildContext context, MeasurementSheetResult result, {required bool edited}) {
  final m = result.measurement;
  final unlinked = result.unlinkedPhotoId;
  final count = result.earlier.length + 1;
  final saved =
      count > 1 ? tr('{0} logged', [plural(count, 'measurement')]) : measurementSavedMessage(m, edited: edited);
  if (unlinked == null) {
    showSnack(context, saved);
    return;
  }
  final photos = context.read<ProgressPhotoStore>();
  showUndoSnack(
    ScaffoldMessenger.of(context),
    tr('{0}. Its photo was unlinked.', [saved]),
    undo: () async {
      // A link made since (another photo picked) wins; a photo deleted
      // since has nothing to link.
      if (photos.photoForMeasurement(m.id) != null || photos.find(unlinked) == null) return;
      await photos.linkMeasurement(m.id, unlinked);
    },
    failed: tr('Couldn\'t link the photo again. Try again.'),
  );
}

/// Deletes [m] with the app's Undo snackbar ([showUndoSnack]: one look,
/// 5 s or until dismissed with a screen reader on), whose Undo puts it back
/// with its id, so a photo linked to it is linked again ("put it back
/// exactly"). When its delete reached the account first, it comes back
/// under a new id ([BodyStore.restore]), and the photo follows it.
Future<void> deleteMeasurementWithUndo(BuildContext context, BodyMeasurement m) async {
  final body = context.read<BodyStore>();
  final photos = context.read<ProgressPhotoStore>();
  final messenger = ScaffoldMessenger.of(context);
  try {
    await body.delete(m.id);
  } catch (e) {
    debugPrint('Measures: delete failed: $e');
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(tr('Couldn\'t delete the measurement. Try again.'))));
    return;
  }
  if (!messenger.mounted) return;
  showUndoSnack(
    messenger,
    tr('{0} entry deleted', [m.kind.label]),
    undo: () async {
      final back = await body.restore(m);
      final photo = back.id == m.id ? null : photos.photoForMeasurement(m.id);
      if (photo == null || !photos.canSave) return;
      try {
        await photos.linkMeasurement(m.id, null);
        await photos.linkMeasurement(back.id, photo.id);
      } catch (e) {
        // The measurement is back; only its photo link is lost.
        debugPrint('Measures: photo not linked to the restored entry: $e');
      }
    },
    failed: tr('Couldn\'t put the measurement back. Try again.'),
  );
}

/// A new entry typed and closed without Save (in memory only, one per
/// [BodyStore]), brought back when the sheet opens again on its kind:
/// closing never drops what was typed, and never logs it either (the sheet
/// starts empty "so Save can't log a copy by accident").
final _logDrafts = Expando<({MeasurementKind kind, String value, String note, DateTime day})>('measurement drafts');

/// The sheet's form. Public for the tests; open it with
/// [showMeasurementSheet].
class MeasurementForm extends StatefulWidget {
  const MeasurementForm({super.key, required this.kind, this.editing, this.onAnother});

  final MeasurementKind kind;
  final BodyMeasurement? editing;

  /// Offers "Save and add another", told each entry it logs.
  final ValueChanged<BodyMeasurement>? onAnother;

  @override
  State<MeasurementForm> createState() => _MeasurementFormState();
}

class _MeasurementFormState extends State<MeasurementForm> {
  /// Once Pro is on sale, a free lifter logs only body weight and waist;
  /// what they logged before stays editable, in its own kind ([EarlyAccess]).
  late final bool _proLocked = !context.read<ProController>().earlyAccessUsable;

  /// Opened on a kind it can't log: it logs body weight instead, says so,
  /// and doesn't put the keyboard up before the label is read.
  late final bool _fellBack = _proLocked && !_editing && EarlyAccess.isProMeasurement(widget.kind);

  late MeasurementKind _kind = _fellBack ? MeasurementKind.weight : widget.kind;
  late final SettingsController _settings = context.read<SettingsController>();
  late final WeightUnit _unit = _settings.bodyWeightUnit;
  late final LengthUnit _length = _settings.tapeUnit;

  /// The value as the sheet opened with it, to tell an untouched value
  /// (saved exactly as stored) from a typed one.
  late final String _initialText = widget.editing == null
      ? ''
      : formatNumber(widget.editing!.kind.toDisplay(widget.editing!.value, _unit, length: _length));
  late final _draft = widget.editing == null && _logDrafts[context.read<BodyStore>()]?.kind == _kind
      ? _logDrafts[context.read<BodyStore>()]
      : null;
  late final _value = TextEditingController(text: _draft?.value ?? _initialText);
  late final _note = TextEditingController(text: _draft?.note ?? widget.editing?.note ?? '');

  /// The day picked, at the moment it is stored ([_moment]).
  late DateTime _day = _draft?.day ?? widget.editing?.measuredAt ?? clock.now();

  /// The photo it is linked to; [_photoTouched] once the lifter changed it.
  late String? _photoId =
      widget.editing == null ? null : context.read<ProgressPhotoStore>().photoForMeasurement(widget.editing!.id)?.id;
  bool _photoTouched = false;

  /// A new photo taken or chosen here, added to the photos only on Save, so
  /// a sheet closed unsaved leaves none behind. [_pendingAt] is the camera
  /// shot's moment (a photo's date can't move with the entry's); null for
  /// one from the library, dated by the entry's day as it is saved.
  XFile? _pending;
  DateTime? _pendingAt;

  String? _valueError;
  String? _error;
  bool _saving = false;

  /// Logged by "Save and add another", oldest first.
  final _another = <BodyMeasurement>[];

  bool get _editing => widget.editing != null;

  /// The value field's focus. While it has it, iOS's bar over the decimal
  /// pad (which has no return key) says Save and saves, as Android's done
  /// key does, rather than only closing the keyboard over the Save button.
  final _valueFocus = FocusNode();
  late final VoidCallback _unbindDone;

  @override
  void initState() {
    super.initState();
    _unbindDone = bindKeyboardDone([_valueFocus], KeyboardDoneAction(tr('Save'), _save));
  }

  /// Save or Delete entry closed the sheet: nothing is left to keep.
  bool _closed = false;

  /// Read while the sheet is up, for what closing it keeps.
  late BodyStore _body;
  late ProgressPhotoStore _photos;
  ScaffoldMessengerState? _messenger;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _body = context.read<BodyStore>();
    _photos = context.read<ProgressPhotoStore>();
    _messenger = ScaffoldMessenger.maybeOf(context);
  }

  /// Closed with the X, a drag or a tap outside: an entry's correction is
  /// saved, with Undo, as the workout's keypad and notes keep theirs (one
  /// rule for closing a sheet); a new entry's typing is kept for the next
  /// time the sheet opens ([_logDrafts]).
  @override
  void dispose() {
    final editing = widget.editing;
    if (!_closed) {
      if (editing == null) {
        _logDrafts[_body] = _value.text.trim().isEmpty && _note.text.trim().isEmpty
            ? null
            : (kind: _kind, value: _value.text, note: _note.text, day: _day);
      } else {
        _keepCorrection(editing);
      }
    }
    _unbindDone();
    _valueFocus.dispose();
    _value.dispose();
    _note.dispose();
    super.dispose();
  }

  /// Saves [editing] as the fields left it, when they changed it, and says
  /// so with Undo; or, when the value can't be saved, says why.
  void _keepCorrection(BodyMeasurement editing) {
    final changed = _value.text != _initialText ||
        _kind != editing.kind ||
        _note.text != (editing.note ?? '') ||
        !DateUtils.isSameDay(_day, editing.measuredAt) ||
        _photoTouched;
    final messenger = _messenger;
    if (!changed || messenger == null) return;
    final value = _parse();
    if (value == null) {
      final message = tr('{0} not changed: {1}', [editing.kind.label, _valueError]);
      // After this frame: the tree is locked while the sheet goes.
      Future.microtask(() {
        if (!messenger.mounted) return;
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(message)));
      });
      return;
    }
    final saved = editing.copyWith(kind: _kind, value: value, measuredAt: _moment, note: () => _note.text);
    final body = _body;
    final photos = _photos;
    final touched = _photoTouched && photos.canSave;
    // Read only once touched: before that it is read from the tree, gone now.
    final photoId = touched ? _photoId : null;
    final linkedBefore = photos.photoForMeasurement(editing.id)?.id;
    // After this frame: the tree is locked while the sheet goes.
    Future.microtask(() async {
      try {
        await body.update(saved);
        if (touched) await photos.linkMeasurement(saved.id, photoId);
      } catch (e) {
        debugPrint('Measures: save on close failed: $e');
        if (!messenger.mounted) return;
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(tr('Couldn\'t save the measurement. Try again.'))));
        return;
      }
      if (!messenger.mounted) return;
      showUndoSnack(
        messenger,
        measurementSavedMessage(saved, edited: true),
        undo: () async {
          await body.update(editing);
          if (touched) await photos.linkMeasurement(editing.id, linkedBefore);
        },
        failed: tr('Couldn\'t put the measurement back. Try again.'),
      );
    });
  }

  /// The value to store, or null with [_valueError] set.
  double? _parse() {
    final text = _value.text.trim();
    final editing = widget.editing;
    if (editing != null && editing.kind == _kind && text == _initialText) return editing.value;
    if (text.isEmpty) {
      _valueError = tr('Enter the {0}', [_kind.label.toLowerCase()]);
      return null;
    }
    final shown = Validators.parseDouble(text);
    if (shown == null) {
      _valueError = tr('Enter a number');
      return null;
    }
    if (shown <= 0) {
      _valueError = tr('Must be above 0');
      return null;
    }
    final stored = _kind.fromDisplay(shown, _unit, length: _length);
    if (_kind == MeasurementKind.bodyFat && stored > MeasurementKind.maxBodyFat) {
      _valueError = tr('Body fat is at most {0}%', [formatNumber(MeasurementKind.maxBodyFat)]);
      return null;
    }
    if (!_kind.accepts(stored)) {
      _valueError = tr('Too large');
      return null;
    }
    return stored;
  }

  /// When the measurement is stored: its own time when the day didn't
  /// change, now for today, else midday (clear of either midnight).
  DateTime get _moment {
    final editing = widget.editing;
    if (editing != null && DateUtils.isSameDay(editing.measuredAt, _day)) return editing.measuredAt;
    final now = clock.now();
    if (DateUtils.isSameDay(_day, now)) return now;
    return DateTime(_day.year, _day.month, _day.day, 12);
  }

  Future<void> _pickDay() async {
    final now = clock.now();
    final today = DateUtils.dateOnly(now);
    final picked = await showDatePicker(
      context: context,
      initialDate: DateUtils.dateOnly(_day).isAfter(today) ? today : DateUtils.dateOnly(_day),
      firstDate: DateTime(2000),
      lastDate: today,
      currentDate: now,
      helpText: tr('When was it measured?'),
    );
    if (picked == null || !mounted) return;
    setState(() => _day = picked);
  }

  /// Add photo: one of the photos in the app, or a new one from the camera
  /// or the library (straight to that choice while there are none).
  Future<void> _pickPhoto() async {
    final store = context.read<ProgressPhotoStore>();
    final service = context.read<PhotoService>();
    final camera = service.cameraSupported;
    final Object? picked;
    if (store.length > 0) {
      picked = await showGlassSheet<Object>(
        context,
        builder: (_) => ProgressPhotoPicker(
          photos: store.photos,
          day: _day,
          selectedId: _photoId,
          header: Builder(
            builder: (sheet) => Wrap(
              spacing: AppSpacing.sm,
              children: [
                if (camera)
                  AdaptiveTextButton(
                    label: tr('Take a photo'),
                    onPressed: () => Navigator.of(sheet).pop(ImageSource.camera),
                  ),
                AdaptiveTextButton(
                  label: tr('Choose from library'),
                  onPressed: () => Navigator.of(sheet).pop(ImageSource.gallery),
                ),
              ],
            ),
          ),
        ),
      );
    } else if (camera) {
      picked = await showAdaptiveChooser<ImageSource>(
        context,
        title: tr('Add photo'),
        options: [
          ChooserOption(value: ImageSource.camera, label: tr('Take a photo'), icon: AppIcons.camera),
          ChooserOption(value: ImageSource.gallery, label: tr('Choose from library'), icon: AppIcons.gallery),
        ],
      );
    } else {
      picked = ImageSource.gallery;
    }
    if (picked == null || !mounted) return;
    if (picked case final String id) {
      setState(() {
        _photoId = id;
        _pending = null;
        _photoTouched = true;
      });
      return;
    }
    // Run here, on the form's context: the picker's sheet is gone.
    final fromCamera = picked == ImageSource.camera;
    try {
      final file = fromCamera ? await service.takeProgressPhoto() : await service.chooseProgressPhoto();
      if (file == null || !mounted) return;
      setState(() {
        _pending = file;
        _pendingAt = fromCamera ? clock.now() : null;
        _photoId = null;
        _photoTouched = true;
      });
    } on PhotoException catch (e) {
      if (mounted) await explainPhotoFailure(context, e.failure);
    } catch (e) {
      debugPrint('Measures: photo pick failed: $e');
      if (mounted) setState(() => _error = tr('Couldn\'t add the photo. Try again.'));
    }
  }

  /// The kind "Save and add another" moves on to: one logged before, then
  /// any, in the chips' order, with no entry on the day and none from this
  /// sheet. Never one that is Pro for this lifter: setting [_kind] here
  /// skips the chip's Pro screen. Null when none is left.
  MeasurementKind? _nextKind() {
    final body = context.read<BodyStore>();
    bool open(MeasurementKind k) =>
        k != _kind &&
        !(_proLocked && EarlyAccess.isProMeasurement(k)) &&
        !_another.any((m) => m.kind == k) &&
        !body.history(k).any((m) => DateUtils.isSameDay(m.measuredAt, _day));
    final left = MeasurementKind.everyday.where(open);
    return left.where((k) => body.latest(k) != null).firstOrNull ?? left.firstOrNull;
  }

  /// "Logged for Sun, Jan 4: Body weight 82.4 kg · Waist 86 cm", a line a
  /// day: the date, not "today", since the point is often back-dating.
  String _anotherLine() {
    final byDay = <DateTime, List<BodyMeasurement>>{};
    for (final m in _another) {
      byDay.putIfAbsent(DateUtils.dateOnly(m.measuredAt), () => []).add(m);
    }
    return [
      for (final MapEntry(key: day, value: list) in byDay.entries)
        tr('Logged for {0}: {1}', [
          DateFormat.MMMEd().format(day),
          list.map((m) => '${m.kind.label} ${m.kind.format(m.value, _unit)}').join(' · '),
        ]),
    ].join('\n');
  }

  /// [another]: "Save and add another", which stays open for the next kind.
  Future<void> _save({bool another = false}) async {
    FocusScope.of(context).unfocus();
    setState(() {
      _valueError = null;
      _error = null;
    });
    final value = _parse();
    if (value == null) {
      // A rejected value keeps the keyboard up, reselected (§B2's rule), as
      // a Save from the keyboard would otherwise close it.
      _valueFocus.requestFocus();
      _value.selection = TextSelection(baseOffset: 0, extentOffset: _value.text.length);
      setState(() {});
      return;
    }
    final body = context.read<BodyStore>();
    final photos = context.read<ProgressPhotoStore>();
    final nav = Navigator.of(context);
    // The photo it was linked to as the sheet saves, for the Undo of its
    // Remove photo.
    final linkedBefore = widget.editing == null ? null : photos.photoForMeasurement(widget.editing!.id)?.id;
    String? unlinked;
    setState(() => _saving = true);
    // A new photo first, so the entry can be linked to it; taken back out
    // if the entry then fails.
    String? added;
    if (_pending != null) {
      try {
        added = (await photos.add([_pending!.path], takenAt: _pendingAt ?? _moment)).single.id;
      } catch (e) {
        debugPrint('Measures: photo save failed: $e');
        if (mounted) {
          setState(() {
            _saving = false;
            _error = tr('Couldn\'t add the photo. Try again.');
          });
        }
        return;
      }
    }
    BodyMeasurement saved;
    try {
      final editing = widget.editing;
      if (editing == null) {
        saved = await body.add(kind: _kind, value: value, measuredAt: _moment, note: _note.text);
      } else {
        saved = editing.copyWith(kind: _kind, value: value, measuredAt: _moment, note: () => _note.text);
        await body.update(saved);
      }
    } catch (e) {
      debugPrint('Measures: save failed: $e');
      if (added != null) await photos.delete(added);
      if (mounted) {
        setState(() {
          _saving = false;
          _error = tr('Couldn\'t save the measurement. Try again.');
        });
      }
      return;
    }
    final photoId = added ?? _photoId;
    if (_photoTouched && photos.canSave) {
      try {
        await photos.linkMeasurement(saved.id, photoId);
        if (_photoId == null && linkedBefore != null) unlinked = linkedBefore;
      } catch (e) {
        // The measurement is saved; only the photo link is missing.
        debugPrint('Measures: photo link failed: $e');
      }
    }
    if (another) {
      widget.onAnother!(saved);
      _another.add(saved);
      final next = _nextKind();
      // The day and the photo stay (one photo may hold several entries,
      // P8c1); the value and the note start empty, so Save can't log a copy.
      setState(() {
        _saving = false;
        _value.clear();
        _note.clear();
        _valueError = null;
        if (next != null) _kind = next;
        // A new photo is in the app now: the next entry links the same one.
        _photoId = photoId;
        _pending = null;
      });
      // Autofocus fired once, and the save unfocused it.
      _valueFocus.requestFocus();
      return;
    }
    _closed = true;
    if (widget.editing == null) _logDrafts[_body] = null;
    nav.pop(MeasurementSheetResult.saved(saved, unlinkedPhotoId: unlinked, earlier: [..._another]));
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final body = context.read<BodyStore>();
    final photos = context.read<ProgressPhotoStore>();
    final last = body.latest(_kind);
    final unitLabel = _kind.displayUnit(_unit, length: _length);
    // Offered with no photos yet too: Add photo then takes or chooses one.
    final offerPhoto = photos.canSave && !_proLocked;
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(_editing ? tr('Edit measurement') : tr('Log measurement'), style: t.titleLarge),
          const SizedBox(height: AppSpacing.md),
          Wrap(
            spacing: AppSpacing.sm,
            children: [
              // A scan's own kinds are logged on its check screen; one of
              // them edited here keeps its chip.
              for (final k in [...MeasurementKind.everyday, if (widget.editing?.kind.scanOnly ?? false) widget.editing!.kind])
                // Editing, the entry's own kind stays open even when it is
                // Pro (the pledge: nothing you made is locked); switching it
                // to another Pro kind would log that kind, so that opens Pro.
                if (_proLocked && k != widget.editing?.kind && EarlyAccess.isProMeasurement(k))
                  GlassChip(
                    label: tr('{0} · Pro', [k.label]),
                    selected: false,
                    onTap: _saving ? null : () => ProGate.open(context, from: UpsellPlace.measures),
                  )
                else
                  GlassChip(
                    label: k.label,
                    selected: k == _kind,
                    onTap: _saving ? null : () => setState(() {
                      _kind = k;
                      _valueError = null;
                    }),
                  ),
            ],
          ),
          if (_another.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.sm),
            // Read as it changes, so each save is heard.
            Semantics(liveRegion: true, child: Text(_anotherLine(), style: context.secondaryText)),
          ],
          const SizedBox(height: AppSpacing.md),
          if (_fellBack && _kind == MeasurementKind.weight) ...[
            Text(tr('{0} is Pro; this logs body weight.', [widget.kind.label]), style: context.secondaryText),
            const SizedBox(height: AppSpacing.sm),
          ],
          TextField(
            controller: _value,
            focusNode: _valueFocus,
            autofocus: !_editing && !_fellBack,
            enabled: !_saving,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
            textInputAction: TextInputAction.done,
            decoration: InputDecoration(
              labelText: '${_kind.label} ($unitLabel)',
              suffixText: unitLabel,
              hintText: last == null || _editing
                  ? null
                  : tr('Last: {0}', [formatNumber(_kind.toDisplay(last.value, _unit, length: _length))]),
              errorText: _valueError,
            ),
            onSubmitted: (_) => _save(),
          ),
          const SizedBox(height: AppSpacing.sm),
          _ChangeRow(
            label: tr('Date'),
            value: DateFormat.yMMMd().format(_day),
            action: tr('Change date'),
            onPressed: _saving ? null : _pickDay,
          ),
          if (offerPhoto) ...[
            const SizedBox(height: AppSpacing.xs),
            _PhotoRow(
              photo: _photoId == null ? null : photos.find(_photoId!),
              pending: _pending == null ? null : File(_pending!.path),
              pendingDate: _pendingAt ?? _day,
              onChoose: _saving ? null : _pickPhoto,
              onRemove: _saving || (_photoId == null && _pending == null)
                  ? null
                  : () => setState(() {
                        _photoId = null;
                        _pending = null;
                        _photoTouched = true;
                      }),
            ),
          ],
          const SizedBox(height: AppSpacing.sm),
          TextField(
            controller: _note,
            enabled: !_saving,
            maxLength: 140,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
              labelText: tr('Note (optional)'),
              hintText: tr('e.g. Morning, before breakfast'),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: AppSpacing.sm),
            InlineError(_error!),
          ],
          const SizedBox(height: AppSpacing.md),
          PrimaryButton(
            label: _editing ? tr('Save changes') : tr('Save'),
            loading: _saving,
            onPressed: _save,
          ),
          if (widget.onAnother != null && !_editing && _nextKind() != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Center(
              child: AdaptiveTextButton(
                label: tr('Save and add another'),
                onPressed: _saving ? null : () => _save(another: true),
              ),
            ),
          ],
          if (_editing) ...[
            const SizedBox(height: AppSpacing.sm),
            Center(
              child: AdaptiveTextButton(
                label: tr('Delete entry'),
                isDestructiveAction: true,
                onPressed: _saving
                    ? null
                    : () {
                        _closed = true;
                        Navigator.of(context).pop(MeasurementSheetResult.deleted(widget.editing!));
                      },
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// "Date   Oct 10, 2026   Change date": a value with its change button,
/// the button under it at large text.
class _ChangeRow extends StatelessWidget {
  const _ChangeRow({required this.label, required this.value, required this.action, this.onPressed});

  final String label;
  final String value;
  final String action;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final text = MergeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(color: p.textSecondary, fontSize: 13)),
          Text(value, style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w600, fontSize: 16)),
        ],
      ),
    );
    final button = AdaptiveTextButton(label: action, onPressed: onPressed);
    if (isLargeText(context)) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [text, button]);
    }
    return Row(children: [Expanded(child: text), button]);
  }
}

/// The photo the measurement was taken with: a thumbnail and its date, or
/// none, with Choose and Remove. [pending] is a new one not saved yet, of
/// [pendingDate].
class _PhotoRow extends StatelessWidget {
  const _PhotoRow({
    required this.photo,
    required this.onChoose,
    required this.onRemove,
    this.pending,
    this.pendingDate,
  });

  final ProgressPhoto? photo;
  final File? pending;
  final DateTime? pendingDate;
  final VoidCallback? onChoose;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final photo = this.photo;
    final pending = this.pending;
    final cacheWidth = (40 * MediaQuery.devicePixelRatioOf(context)).ceil();
    final date = photo?.takenAt ?? (pending == null ? null : pendingDate);
    final info = Row(
      children: [
        if (photo != null || pending != null) ...[
          ClipRRect(
            borderRadius: BorderRadius.circular(AppRadii.sm),
            child: SizedBox(
              width: 40,
              height: 52,
              child: photo != null
                  ? ProgressPhotoImage(photo: photo, cacheWidth: cacheWidth)
                  : Image.file(pending!,
                      fit: BoxFit.cover, cacheWidth: cacheWidth, errorBuilder: (_, _, _) => const MissingPhoto()),
            ),
          ),
          const SizedBox(width: AppSpacing.md),
        ],
        Expanded(
          child: MergeSemantics(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr('Progress photo'), style: TextStyle(color: p.textSecondary, fontSize: 13)),
                Text(
                  date == null ? tr('None') : DateFormat.yMMMd().format(date),
                  style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w600, fontSize: 16),
                ),
              ],
            ),
          ),
        ),
      ],
    );
    final buttons = Wrap(
      children: [
        if (date != null) AdaptiveTextButton(label: tr('Remove photo'), onPressed: onRemove),
        AdaptiveTextButton(label: date == null ? tr('Add photo') : tr('Change photo'), onPressed: onChoose),
      ],
    );
    if (isLargeText(context)) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [info, buttons]);
    }
    return Row(children: [Expanded(child: info), buttons]);
  }
}
