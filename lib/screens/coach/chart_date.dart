import 'package:clock/clock.dart';
import 'package:intl/intl.dart' show DateFormat;

/// "Oct 5", or "Oct 5, 2025" from another year: a date under a client's chart.
String chartDate(DateTime d) =>
    d.year == clock.now().year ? DateFormat.MMMd().format(d) : DateFormat.yMMMd().format(d);
