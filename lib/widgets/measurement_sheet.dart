import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../config/pro_features.dart';
import '../models/body_measurement.dart';
import '../models/progress_photo.dart';
import '../state/body_store.dart';
import '../screens/pro_screen.dart';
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
import 'progress_photo_image.dart';
import 'undo_snack.dart';
import '../l10n/l10n.dart';

/// What [showMeasurementSheet] did: saved [measurement] (new or corrected),
/// or, with [deleted], asked for it to be deleted (the caller deletes it,
/// with Undo: [deleteMeasurementWithUndo]).
class MeasurementSheetResult {
  const MeasurementSheetResult.saved(this.measurement, {this.unlinkedPhotoId}) : deleted = false;
  const MeasurementSheetResult.deleted(this.measurement)
      : deleted = true,
        unlinkedPhotoId = null;

  final BodyMeasurement measurement;
  final bool deleted;

  /// The progress photo a corrected entry was linked to and no longer is
  /// (its Remove photo): the save's snackbar offers Undo, which links it
  /// again ([announceMeasurementSaved]).
  final String? unlinkedPhotoId;
}

/// "Log measurement" (logging.md §16.2), or "Edit measurement" for
/// [editing]: the kind as chips, the value in Settings' unit (kg or lb,
/// cm or in; stored metric, §16.4), the day ([showDatePicker], today at
/// the latest), a note and, when there are progress photos, the photo it
/// was taken with (H21). Every kind is free.
///
/// Null when the sheet is closed without saving.
Future<MeasurementSheetResult?> showMeasurementSheet(
  BuildContext context, {
  MeasurementKind kind = MeasurementKind.weight,
  BodyMeasurement? editing,
}) =>
    showGlassSheet<MeasurementSheetResult>(
      context,
      builder: (_) => MeasurementForm(kind: editing?.kind ?? kind, editing: editing),
    );

/// What a snackbar says after the sheet saved [m]: "Body weight logged".
String measurementSavedMessage(BodyMeasurement m, {required bool edited}) =>
    '${m.kind.label} ${edited ? 'saved' : 'logged'}';

/// After the sheet saved [result]: "Body weight logged", or, when the save
/// took the entry's progress photo off it, the app's Undo snackbar
/// ([showUndoSnack], UX round 1: "an undo for removing anything"), whose
/// Undo links the photo again.
void announceMeasurementSaved(BuildContext context, MeasurementSheetResult result, {required bool edited}) {
  final m = result.measurement;
  final unlinked = result.unlinkedPhotoId;
  final saved = measurementSavedMessage(m, edited: edited);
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
/// exactly").
Future<void> deleteMeasurementWithUndo(BuildContext context, BodyMeasurement m) async {
  final body = context.read<BodyStore>();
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
    undo: () => body.restore(m),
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
  const MeasurementForm({super.key, required this.kind, this.editing});

  final MeasurementKind kind;
  final BodyMeasurement? editing;

  @override
  State<MeasurementForm> createState() => _MeasurementFormState();
}

class _MeasurementFormState extends State<MeasurementForm> {
  /// Once Pro is on sale, a free lifter logs only body weight and waist;
  /// what they logged before stays editable ([EarlyAccess]).
  late final bool _proLocked = !context.read<ProController>().earlyAccessUsable;

  late MeasurementKind _kind =
      _proLocked && !_editing && EarlyAccess.isProMeasurement(widget.kind) ? MeasurementKind.weight : widget.kind;
  late final WeightUnit _unit = context.read<SettingsController>().unit;

  /// The value as the sheet opened with it, to tell an untouched value
  /// (saved exactly as stored) from a typed one.
  late final String _initialText = widget.editing == null
      ? ''
      : formatNumber(widget.editing!.kind.toDisplay(widget.editing!.value, _unit));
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

  String? _valueError;
  String? _error;
  bool _saving = false;

  bool get _editing => widget.editing != null;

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
    final stored = _kind.fromDisplay(shown, _unit);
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

  Future<void> _pickPhoto() async {
    final store = context.read<ProgressPhotoStore>();
    final picked = await showGlassSheet<String>(
      context,
      builder: (_) => _PhotoPicker(photos: store.photos, day: _day, selectedId: _photoId),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _photoId = picked;
      _photoTouched = true;
    });
  }

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    setState(() {
      _valueError = null;
      _error = null;
    });
    final value = _parse();
    if (value == null) {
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
      if (mounted) {
        setState(() {
          _saving = false;
          _error = tr('Couldn\'t save the measurement. Try again.');
        });
      }
      return;
    }
    if (_photoTouched && photos.canSave) {
      try {
        await photos.linkMeasurement(saved.id, _photoId);
        if (_photoId == null && linkedBefore != null) unlinked = linkedBefore;
      } catch (e) {
        // The measurement is saved; only the photo link is missing.
        debugPrint('Measures: photo link failed: $e');
      }
    }
    _closed = true;
    if (widget.editing == null) _logDrafts[_body] = null;
    nav.pop(MeasurementSheetResult.saved(saved, unlinkedPhotoId: unlinked));
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final body = context.read<BodyStore>();
    final photos = context.read<ProgressPhotoStore>();
    final last = body.latest(_kind);
    final unitLabel = _kind.displayUnit(_unit);
    final offerPhoto = photos.canSave && photos.length > 0 && !_proLocked;
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(_editing ? tr('Edit measurement') : tr('Log measurement'), style: t.titleLarge),
          const SizedBox(height: AppSpacing.md),
          Wrap(
            spacing: AppSpacing.sm,
            children: [
              for (final k in MeasurementKind.values)
                if (_proLocked && !_editing && EarlyAccess.isProMeasurement(k))
                  GlassChip(
                    label: tr('{0} · Pro', [k.label]),
                    selected: false,
                    onTap: _saving ? null : () => ProScreen.push(context),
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
          const SizedBox(height: AppSpacing.md),
          TextField(
            controller: _value,
            autofocus: !_editing,
            enabled: !_saving,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
            textInputAction: TextInputAction.done,
            decoration: InputDecoration(
              labelText: '${_kind.label} ($unitLabel)',
              suffixText: unitLabel,
              hintText: last == null || _editing ? null : 'Last: ${formatNumber(_kind.toDisplay(last.value, _unit))}',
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
              onChoose: _saving ? null : _pickPhoto,
              onRemove: _saving || _photoId == null
                  ? null
                  : () => setState(() {
                        _photoId = null;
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
/// none, with Choose and Remove.
class _PhotoRow extends StatelessWidget {
  const _PhotoRow({required this.photo, required this.onChoose, required this.onRemove});

  final ProgressPhoto? photo;
  final VoidCallback? onChoose;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final photo = this.photo;
    final info = Row(
      children: [
        if (photo != null) ...[
          ClipRRect(
            borderRadius: BorderRadius.circular(AppRadii.sm),
            child: SizedBox(
              width: 40,
              height: 52,
              child: ProgressPhotoImage(
                photo: photo,
                cacheWidth: (40 * MediaQuery.devicePixelRatioOf(context)).ceil(),
              ),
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
                  photo == null ? tr('None') : DateFormat.yMMMd().format(photo.takenAt),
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
        if (photo != null) AdaptiveTextButton(label: tr('Remove photo'), onPressed: onRemove),
        AdaptiveTextButton(label: photo == null ? tr('Add photo') : tr('Change photo'), onPressed: onChoose),
      ],
    );
    if (isLargeText(context)) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [info, buttons]);
    }
    return Row(children: [Expanded(child: info), buttons]);
  }
}

/// Picks one of the lifter's progress photos, newest first; the ones taken
/// on the measurement's [day] are marked. Returns the photo's id.
class _PhotoPicker extends StatelessWidget {
  const _PhotoPicker({required this.photos, required this.day, required this.selectedId});

  final List<ProgressPhoto> photos;
  final DateTime day;
  final String? selectedId;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = Theme.of(context).textTheme;
    const columns = 3;
    const spacing = AppSpacing.sm;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(tr('Choose a progress photo'), style: t.titleLarge),
        const SizedBox(height: AppSpacing.md),
        Flexible(
          child: LayoutBuilder(builder: (context, constraints) {
            final tile = (constraints.maxWidth - (columns - 1) * spacing) / columns;
            final cacheWidth = (tile * MediaQuery.devicePixelRatioOf(context)).ceil();
            return GridView.builder(
              shrinkWrap: true,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: columns,
                mainAxisSpacing: spacing,
                crossAxisSpacing: spacing,
                childAspectRatio: 3 / 4,
              ),
              itemCount: photos.length,
              itemBuilder: (context, i) {
                final photo = photos[i];
                final date = DateFormat.yMMMd().format(photo.takenAt);
                final sameDay = DateUtils.isSameDay(photo.takenAt, day);
                final selected = photo.id == selectedId;
                return Semantics(
                  button: true,
                  selected: selected,
                  label: tr('Progress photo, {0}{1}', [date, sameDay ? ', the same day' : '']),
                  onTap: () => Navigator.of(context).pop(photo.id),
                  excludeSemantics: true,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(AppRadii.md),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        ProgressPhotoImage(photo: photo, cacheWidth: cacheWidth),
                        PhotoDateCaption(sameDay ? tr('Same day') : date),
                        if (selected)
                          DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(AppRadii.md),
                              border: Border.all(color: p.selectionEdge, width: 3),
                            ),
                          ),
                        Material(
                          type: MaterialType.transparency,
                          child: InkWell(onTap: () => Navigator.of(context).pop(photo.id)),
                        ),
                      ],
                    ),
                  ),
                );
              },
            );
          }),
        ),
      ],
    );
  }
}
