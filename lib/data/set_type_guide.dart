import '../models/set_type.dart';

/// The rows of the set-type sheet, in Hevy's order, each with the one-line
/// explanation its (?) shows. Plain data, rendered with `...map`.
const List<Map<String, Object>> setTypeGuide = [
  {
    'type': SetType.warmup,
    'title': 'Warm-up',
    'help': 'A lighter set before the work. It doesn\'t count toward volume, records '
        'or the target.',
  },
  {
    'type': SetType.normal,
    'title': 'Normal',
    'help': 'A working set. It counts toward the target, volume and records.',
  },
  {
    'type': SetType.failure,
    'title': 'Failure',
    'help': 'A working set taken to failure. Log the last full rep; it counts like a '
        'normal set.',
  },
  {
    'type': SetType.drop,
    'title': 'Drop set',
    'help': 'Lighter weight straight after a set, without rest. It counts toward '
        'volume, not records or the target.',
  },
];

/// The types the sheet offers when the full list is off (beginners, once
/// P5's `setTypePicker` flag exists): warm-up and normal.
const Set<SetType> basicSetTypes = {SetType.warmup, SetType.normal};
