import 'dart:io';

/// What reaches an upsell, by name, over every Dart file under a folder
/// (lib/): a crude call graph of its top-level declarations and class
/// members, comments and strings left out. pro_gate_test runs it over the
/// places upsells never show (roadmap §5.3 item 1), so a Pro screen opened
/// two calls away is caught too, as the summary's Cycle done line's was
/// (D1: CycleDoneLine › reviewTrainingMaxes › openTrainingMaxRaise ›
/// ProScreen.push).
///
/// It errs towards finding one: `Class.member` reaches that member, but a
/// class named alone (built, or a variable's type) reaches all of it, and a
/// name declared in several files reaches each of them. It doesn't follow a
/// way out to another full screen (a class named `…Screen`, the route
/// table, the shell): that screen shows its own things, not the place's.
class UpsellReach {
  UpsellReach._(this._bodies, this._members, this._public) {
    final refs = {for (final k in _bodies.keys) k: _refs(k).toSet()};
    for (var changed = true; changed;) {
      changed = false;
      refs.forEach((k, out) {
        if (_next.containsKey(k)) return;
        final via = out.where((r) => r.startsWith('ROOT ') || (_next.containsKey(r) && !_isWayOut(r))).firstOrNull;
        if (via != null) {
          _next[k] = via;
          changed = true;
        }
      });
    }
  }

  /// The upsells: the Pro screen, and what shows Pro in place.
  static const roots = {'ProScreen', 'ProGate', 'ProLockedPanel', 'ProBadge', 'EarlyAccessBadge'};

  /// Ways out to everywhere, besides the screens.
  static const _hubs = {'AppRoutes', 'MainShell', 'main', 'WorkoutTrackerApp'};

  /// Each declaration (`path#Name`, a member `path#Class.member`) and its code.
  final Map<String, String> _bodies;

  /// A class's members' keys, by name.
  final Map<String, Map<String, String>> _members;

  /// The keys declaring a public name.
  final Map<String, List<String>> _public;

  /// The next step from a declaration towards an upsell, when it reaches one.
  final _next = <String, String>{};

  static final _top = RegExp(r'^(?:(?:abstract|final|base|interface|sealed|mixin|const|late|var|external)\s+)*'
      r'(?:(class|enum|mixin|extension(?:\s+type)?|typedef)\s+([A-Za-z_]\w*)|'
      r'(?:[\w<>?,.\[\]() ]+?\s+)?([A-Za-z_]\w*)\s*(?:<[^>]*>)?\s*[(=;])');
  static final _member = RegExp(r'^  (?!\s)(?:(?:static|final|const|late|external|factory|covariant)\s+)*'
      r'(?:[\w<>?,.\[\]() ]+?\s+)?(?:(?:get|set|operator)\s+)?([A-Za-z_]\w*)\s*(?:<[^>]*>)?\s*(?:[(=;{]|=>)');
  static final _notCode = RegExp(r'[\s})\]@]|import |export |part |library');

  /// Reads every Dart file under [folder].
  factory UpsellReach.of(Directory folder) {
    final bodies = <String, String>{};
    final members = <String, Map<String, String>>{};
    final public = <String, List<String>>{};
    for (final f in folder.listSync(recursive: true).whereType<File>()) {
      final filePath = f.path.replaceAll(r'\', '/');
      if (!filePath.endsWith('.dart')) continue;
      String? top;
      String? member;
      var isClass = false;
      // A declaration starts at the line's start; a member two spaces in.
      for (final line in code(f.readAsStringSync().replaceAll('\r\n', '\n')).split('\n')) {
        final m = line.startsWith(_notCode) ? null : _top.firstMatch(line);
        if (m != null) {
          final name = m[2] ?? m[3]!;
          top = '$filePath#$name';
          member = null;
          isClass = m[1] != null && m[1] != 'typedef';
          bodies[top] = '';
          if (!name.startsWith('_')) (public[name] ??= []).add(top);
        }
        if (top == null) continue;
        final mm = isClass && m == null ? _member.firstMatch(line) : null;
        if (mm != null) {
          member = '$top.${mm[1]}';
          (members[top] ??= {})[mm[1]!] = member;
          bodies[member] = '';
        }
        bodies[top] = '${bodies[top]}$line\n';
        if (member != null) bodies[member] = '${bodies[member]}$line\n';
      }
    }
    return UpsellReach._(bodies, members, public);
  }

  /// [src] without its comments, and its string literals emptied.
  static String code(String src) {
    final out = StringBuffer();
    var i = 0;
    while (i < src.length) {
      final c = src[i];
      if (src.startsWith('//', i)) {
        while (i < src.length && src[i] != '\n') {
          i++;
        }
      } else if (src.startsWith('/*', i)) {
        final end = src.indexOf('*/', i + 2);
        i = end < 0 ? src.length : end + 2;
      } else if (c == "'" || c == '"') {
        final raw = i > 0 && src[i - 1] == 'r';
        final q = src.startsWith(c * 3, i) ? c * 3 : c;
        for (i += q.length; i < src.length && !src.startsWith(q, i); i++) {
          if (!raw && src[i] == '\\') i++;
          if (q.length == 1 && i < src.length && src[i] == '\n') break;
        }
        i += q.length;
        out.write("''");
      } else {
        out.write(c);
        i++;
      }
    }
    return out.toString();
  }

  static final _ref = RegExp(r'\b([A-Za-z_]\w*)(?:\s*\.\s*([A-Za-z_]\w*))?');

  /// What [key]'s code names: upsells, and declarations.
  Iterable<String> _refs(String key) sync* {
    final file = key.substring(0, key.indexOf('#'));
    for (final m in _ref.allMatches(_bodies[key]!)) {
      final name = m[1]!;
      if (roots.contains(name)) yield 'ROOT $name';
      final targets = name.startsWith('_') ? ['$file#$name'] : _public[name] ?? const <String>[];
      for (final t in targets) {
        if (t == key || !_bodies.containsKey(t)) continue;
        yield (m[2] == null ? null : _members[t]?[m[2]]) ?? t;
      }
    }
  }

  static bool _isWayOut(String key) {
    final name = key.substring(key.indexOf('#') + 1).split('.').first;
    return name.endsWith('Screen') || _hubs.contains(name);
  }

  /// Each declaration of the file at [path] (as listed: `lib/…`) that
  /// reaches an upsell, as the names on the way: "WorkoutSummaryScreen →
  /// CycleDoneLine → … → ProScreen".
  List<String> upsellsIn(String path) {
    final normalized = path.replaceAll(r'\', '/');
    return [
      for (final k in _next.keys)
        if (k.startsWith('$normalized#') && !k.substring(normalized.length).contains('.'))
          [
            for (String? at = k; at != null; at = at.startsWith('ROOT ') ? null : _next[at])
              at.startsWith('ROOT ') ? at.substring(5) : at.substring(at.indexOf('#') + 1),
          ].join(' → '),
    ];
  }
}
