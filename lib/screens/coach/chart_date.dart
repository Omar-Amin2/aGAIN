import 'package:clock/clock.dart';
import 'package:intl/intl.dart' show DateFormat;

/// "Oct 5", or "Oct 5, 2025" from another year: a date on the coach's and
/// client's screens.
String shortDate(DateTime d) =>
    d.year == clock.now().year ? DateFormat.MMMd().format(d) : DateFormat.yMMMd().format(d);

/// A date under a client's chart: [shortDate].
String chartDate(DateTime d) => shortDate(d);
