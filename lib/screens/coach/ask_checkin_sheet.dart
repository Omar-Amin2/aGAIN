import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:provider/provider.dart';

import '../../l10n/l10n.dart';
import '../../models/checkin.dart';
import '../../models/public_profile.dart' show ProfileLimits;
import '../../services/cloud/coach_api.dart';
import '../../state/client_coach_controller.dart' show messageFor;
import '../../state/coach_controller.dart';
import '../../state/coach_streams.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../widgets/buttons.dart';
import '../../widgets/common.dart';

/// What a check-in asks for, in the words of the switches and the lists.
String checkinPartName(CheckinPart part) => switch (part) {
  CheckinPart.inbody => tr('InBody'),
  CheckinPart.photos => tr('Photos'),
  CheckinPart.weight => tr('Weight'),
  CheckinPart.note => tr('Note'),
};

/// "Photos, Weight": [parts] in the order the switches have them.
String checkinPartsLine(Set<CheckinPart> parts) =>
    [for (final p in CheckinPart.values) if (parts.contains(p)) checkinPartName(p)].join(tr(', '));

/// "Friday", for [weekday] 1 = Monday … 7 = Sunday.
String weekdayName(int weekday, {bool short = false}) {
  // 1 January 2024 was a Monday.
  final day = DateTime(2024, 1, weekday);
  return (short ? DateFormat.E() : DateFormat.EEEE()).format(day);
}

/// "6:00 PM", for [minute] of the day, in the phone's 12 or 24 hour style.
String minuteOfDayLabel(BuildContext context, int minute) => MaterialLocalizations.of(context).formatTimeOfDay(
  TimeOfDay(hour: minute ~/ 60, minute: minute % 60),
  alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
);

/// Whose clock a repeat's time is read on (Ruling R8): the client's, when
/// their profile says which zone that is ("in Mona's time (Africa/Cairo)"),
/// otherwise the coach's own, which the server then uses
/// ("in your time (Europe/Berlin)"). [clientTz] is the profile's, [coachTz]
/// the zone that goes up when the profile has none.
String repeatZoneLine(String name, {required String? clientTz, required String coachTz}) =>
    clientTz != null ? tr("in {0}'s time ({1})", [name, clientTz]) : tr('in your time ({0})', [coachTz]);

/// This phone's time zone, or null when it can't be read.
Future<String?> phoneTimeZone() async {
  try {
    return (await FlutterTimezone.getLocalTimezone()).identifier;
  } catch (e) {
    debugPrint('No time zone for the repeat: $e');
    return null;
  }
}

/// Asking [client] for a check-in: what to include, then Ask now, or a
/// weekly Repeat at a time on their clock.
Future<void> showAskCheckinSheet(BuildContext context, ClientSummary client) =>
    showGlassSheet<void>(context, builder: (_) => AskCheckinSheet(client: client));

class AskCheckinSheet extends StatefulWidget {
  const AskCheckinSheet({super.key, required this.client});

  final ClientSummary client;

  @override
  State<AskCheckinSheet> createState() => _AskCheckinSheetState();
}

class _AskCheckinSheetState extends State<AskCheckinSheet> {
  late final CoachController _controller;
  final _parts = {CheckinPart.photos, CheckinPart.weight};
  late int _weekday = clock.now().weekday;
  int _minute = 18 * 60;
  String? _phoneTz;

  /// The client's name for "in {0}'s time".
  String get _name {
    final name = (widget.client.profile?.name ?? '').trim();
    return name.isEmpty ? tr('Lifter') : name;
  }

  /// The profile's zone when it is one the server accepts; an odd one counts
  /// as unknown (Ruling R8: the label and the zone sent stay together).
  String? get _clientTz {
    final tz = widget.client.profile?.tz;
    return tz != null && ProfileLimits.tz.hasMatch(tz) ? tz : null;
  }

  @override
  void initState() {
    super.initState();
    _controller = CoachController(api: context.read<CoachApi>());
    if (_clientTz == null) {
      phoneTimeZone().then((tz) {
        if (mounted) setState(() => _phoneTz = tz ?? 'UTC');
      });
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String get _clientUid => widget.client.link.clientUid;

  Future<void> _ask() async {
    final r = await _controller.requestCheckin(_clientUid, parts: {..._parts}, now: true);
    if (r != null && mounted) Navigator.of(context).pop();
  }

  Future<void> _repeat() async {
    final tz = _clientTz ?? _phoneTz;
    if (tz == null) return;
    final r = await _controller.requestCheckin(
      _clientUid,
      parts: {..._parts},
      repeat: (weekday: _weekday, minute: _minute, tz: tz),
    );
    if (r != null && mounted) Navigator.of(context).pop();
  }

  Future<void> _pickTime() async {
    final t = await showTimePicker(context: context, initialTime: TimeOfDay(hour: _minute ~/ 60, minute: _minute % 60));
    if (t != null && mounted) setState(() => _minute = t.hour * 60 + t.minute);
  }

  Widget _partSwitch(CheckinPart part, String title) {
    final p = context.palette;
    return SwitchListTile.adaptive(
      contentPadding: EdgeInsets.zero,
      activeTrackColor: p.success,
      title: Text(title),
      value: _parts.contains(part),
      onChanged: (on) => setState(() => on ? _parts.add(part) : _parts.remove(part)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return SingleChildScrollView(
      child: Material(
        type: MaterialType.transparency,
        child: ListenableBuilder(
          listenable: _controller,
          builder: (context, _) {
            final canAsk = _parts.isNotEmpty && !_controller.busy;
            final tz = _clientTz ?? _phoneTz;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(tr('Ask for a check-in'), style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: AppSpacing.sm),
                _partSwitch(CheckinPart.inbody, tr('InBody')),
                _partSwitch(CheckinPart.photos, tr('Photos: front, side and back')),
                _partSwitch(CheckinPart.weight, tr('Weight')),
                _partSwitch(CheckinPart.note, tr('Note')),
                const SizedBox(height: AppSpacing.sm),
                PrimaryButton(
                  label: tr('Ask now'),
                  icon: Icons.send_rounded,
                  loading: _controller.busy,
                  onPressed: canAsk ? _ask : null,
                  wrap: true,
                ),
                if (_controller.error case final e?) ...[
                  const SizedBox(height: AppSpacing.sm),
                  InlineError(messageFor(e)),
                ],
                const SizedBox(height: AppSpacing.lg),
                Text(tr('Repeat every week'), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                const SizedBox(height: AppSpacing.sm),
                Wrap(
                  spacing: AppSpacing.sm,
                  children: [
                    for (var d = 1; d <= 7; d++)
                      ChoiceChip(
                        label: Text(weekdayName(d, short: true)),
                        selected: _weekday == d,
                        onSelected: (_) => setState(() => _weekday = d),
                      ),
                  ],
                ),
                const SizedBox(height: AppSpacing.sm),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: GlassButton(
                    label: minuteOfDayLabel(context, _minute),
                    icon: Icons.schedule_rounded,
                    onPressed: _pickTime,
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
                if (tz != null)
                  Text(
                    repeatZoneLine(_name, clientTz: _clientTz, coachTz: tz),
                    style: TextStyle(color: p.textSecondary),
                  ),
                const SizedBox(height: AppSpacing.sm),
                GlassButton(
                  label: tr('Repeat'),
                  icon: Icons.repeat_rounded,
                  expand: true,
                  onPressed: canAsk && tz != null ? _repeat : null,
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
