// Wraps the app's English UI strings in `tr()` and lists every key for the
// Arabic catalog (P8 l10n). A dev tool: run from tool/l10n,
//
//   dart run bin/wrap.dart ../..            (dry run: counts and the key list)
//   dart run bin/wrap.dart ../.. --write    (rewrites lib/, then lists keys)
//
// A string is wrapped when it reads as UI text (a space in it, or a capital
// first letter) and sits where UI text goes: not a key, a SQL or prefs name,
// a map entry, a pattern, a debug or error message, a default value or a
// const declaration. 'Rest ${time} left' becomes tr('Rest {0} left', [time]).
// Each pass wraps the outermost strings only; strings inside the arguments
// of a new tr() are wrapped by the next pass, until a pass changes nothing.
// `const` above a wrapped string is removed (a local const becomes final).
//
// Keys go to tool/l10n/strings.json with where they are, for translation
// into lib/l10n/ar_catalog.dart; a test keeps the catalog complete.
import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/features.dart';
import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';

/// Files and folders under lib/ left alone: data formats, storage, the
/// catalog itself.
const _skipPaths = [
  'db/',
  'l10n/',
  'firebase_options.dart',
  'services/backup/',
  'services/import/workout_csv_parser.dart',
  'services/import/csv',
  'services/csv_export_service.dart',
  'services/cloud/sync_schema.dart',
  'services/cloud/firestore_sync_remote.dart',
  'config/app_info.dart',
  'data/exercise_media.dart',
  // Names that are matched or stored, not shown, and dev-only messages.
  'services/import/exercise_matcher.dart',
  'services/cloud/fake_sync_remote.dart',
  'services/cloud/sync_engine.dart',
  'services/demo_media.dart',
  // The prompt for a chat AI stays English (owner, 12 Oct); CSV columns are a format.
  'services/ai_routine_prompt.dart',
  'services/export/',
];

/// Calls whose string arguments are names, not text.
const _skipCalls = {
  'debugPrint', 'print', 'log', 'plural', 'tr',
  'getString', 'setString', 'getBool', 'setBool', 'getInt', 'setInt', 'getDouble', 'setDouble',
  'getStringList', 'setStringList', 'remove', 'containsKey', 'get', 'put', 'delete',
  'query', 'rawQuery', 'execute', 'insert', 'update', 'rawInsert', 'rawUpdate', 'rawDelete',
  'contains', 'startsWith', 'endsWith', 'split', 'replaceAll', 'replaceFirst', 'indexOf',
  'lastIndexOf', 'matchAsPrefix', 'invokeMethod', 'invokeListMethod', 'invokeMapMethod',
  'parse', 'tryParse', 'https', 'http', 'join', 'loadString', 'load', 'openBox', 'box',
  'doc', 'collection', 'collectionGroup', 'where', 'orderBy', 'child', 'ref', 'jm', 'Hms',
  'pushNamed', 'pushReplacementNamed', 'popAndPushNamed', 'restorablePushNamed', 'byKey',
  'firstWhere', 'jsonDecode', 'jsonEncode', 'fromEnvironment', 'fromMap', 'fromJson',
  'ValueKey', 'Key', 'GlobalObjectKey', 'ObjectKey', 'PageStorageKey', 'GlobalKey', 'RegExp',
  'DateFormat', 'NumberFormat', 'MethodChannel', 'EventChannel', 'BasicMessageChannel', 'Uri',
  'File', 'Directory', 'AssetImage', 'Locale', 'StateError', 'ArgumentError', 'Exception',
  'FormatException', 'UnsupportedError', 'UnimplementedError', 'FlutterError', 'RangeError',
  'TimeoutException', 'PlatformException', 'Symbol', 'FontFeature', 'AssetBundle', 'Image',
};

/// Named arguments that carry names, not text.
const _skipNames = {
  'key', 'restorationId', 'heroTag', 'tag', 'fontFamily', 'package', 'name', 'id', 'routeName',
  'where', 'orderBy', 'groupBy', 'having', 'table', 'columns', 'debugLabel', 'identifier',
  'path', 'collection', 'field', 'uid', 'docId', 'channel', 'method', 'sessionId', 'exerciseId',
  'routineId', 'itemId', 'source', 'locale', 'pattern', 'scheme', 'host', 'mimeType', 'type',
  'fileName', 'filename', 'extension', 'templateId', 'code', 'prefix', 'storageKey', 'prefsKey',
  'importKey', 'externalName', 'deviceId', 'email', 'url', 'semanticsIdentifier', 'asset',
  'muscleGroup', 'equipmentType', 'equipment', 'category', 'note',
};

/// Methods whose bodies build data, not text.
final _skipMethods = RegExp(r'^(to|from)(Map|Json|Row|Csv|Args|Arguments)|^toString$|^encode|^decode|Sql$|^sql');

final _technical = RegExp(r'^[A-Za-z0-9_.:/\\#@+\-]*$');
final _letters = RegExp(r'[A-Za-z]');

class _Edit {
  _Edit(this.offset, this.length, this.text);
  final int offset;
  final int length;
  final String text;
}

class _Candidate {
  _Candidate(this.node, this.key, this.args);
  final StringLiteral node;
  final String key;
  final List<String> args;
}

/// [node]'s text with `{0}`, `{1}`… for its interpolations, and their
/// sources; null when it can't be a key (a brace in its text).
(String, List<String>)? _template(StringLiteral node, String source) {
  final buf = StringBuffer();
  final args = <String>[];
  bool add(StringLiteral s) {
    switch (s) {
      case SimpleStringLiteral(:final value):
        if (value.contains('{') || value.contains('}')) return false;
        buf.write(value);
      case StringInterpolation(:final elements):
        for (final e in elements) {
          switch (e) {
            case InterpolationString(:final value):
              if (value.contains('{') || value.contains('}')) return false;
              buf.write(value);
            case InterpolationExpression(:final expression):
              buf.write('{${args.length}}');
              args.add(source.substring(expression.offset, expression.end));
          }
        }
      case AdjacentStrings(:final strings):
        for (final part in strings) {
          if (!add(part)) return false;
        }
    }
    return true;
  }

  return add(node) ? (buf.toString(), args) : null;
}

/// The literal parts of [key], without its placeholders.
String _words(String key) => key.replaceAll(RegExp(r'\{\d+\}'), '');

class _Finder extends RecursiveAstVisitor<void> {
  _Finder(this.source);
  final String source;
  final found = <_Candidate>[];
  final consts = <String>{};

  @override
  void visitAdjacentStrings(AdjacentStrings node) => _consider(node);

  @override
  void visitSimpleStringLiteral(SimpleStringLiteral node) => _consider(node);

  @override
  void visitStringInterpolation(StringInterpolation node) {
    _consider(node);
    // Strings inside its interpolations wait for the next pass.
  }

  void _consider(StringLiteral node) {
    final parent = node.parent;
    if (parent is AdjacentStrings) return; // taken whole by its parent
    final t = _template(node, source);
    if (t == null) {
      node.visitChildren(this);
      return;
    }
    final (key, args) = t;
    final words = _words(key).trim();
    if (!_letters.hasMatch(words)) return;
    final reason = _excluded(node);
    if (reason == 'const') {
      if (_looksLikeText(words, inUiArg: false)) consts.add(key);
      return;
    }
    if (reason != null) return;
    if (!_looksLikeText(words, inUiArg: _inUiArgument(node))) return;
    found.add(_Candidate(node, key, args));
  }

  static bool _looksLikeText(String words, {required bool inUiArg}) {
    if (words.contains('://') || words.startsWith('mailto:') || words.startsWith('assets/')) return false;
    if (RegExp(r'\.(png|jpe?g|json|csv|svg|webp|mp4|db|txt|caf|wav)$').hasMatch(words)) return false;
    if (words.contains(' ')) return true;
    if (_technical.hasMatch(words) && RegExp(r'[._/:]').hasMatch(words)) return false;
    final first = words.codeUnitAt(0);
    final capital = first >= 65 && first <= 90;
    return capital || inUiArg;
  }

  static const _uiNames = {
    'label', 'title', 'message', 'tooltip', 'hintText', 'labelText', 'helperText', 'errorText',
    'semanticLabel', 'semanticsLabel', 'confirmLabel', 'cancelLabel', 'subtitle', 'description',
    'text', 'hint', 'onTapHint', 'actionLabel', 'placeholder', 'counterText', 'suffixText',
    'prefixText', 'detail', 'caption', 'body', 'heading', 'emptyText', 'line',
  };

  static bool _inUiArgument(AstNode node) {
    final p = node.parent;
    if (p is NamedExpression) return _uiNames.contains(p.name.label.name);
    return false;
  }

  /// Why [node] stays as it is, or null to wrap it. 'const' for a
  /// declaration that must stay constant.
  String? _excluded(StringLiteral node) {
    AstNode child = node;
    for (var p = node.parent; p != null; child = p, p = p.parent) {
      switch (p) {
        case Directive() || Annotation() || ThrowExpression() || AssertStatement() || AssertInitializer():
          return 'context';
        case IndexExpression(:final index) when identical(index, child):
          return 'index';
        case MapLiteralEntry():
          return 'map';
        case ConstantPattern() || SwitchCase() || DefaultFormalParameter() || EnumConstantArguments():
          return 'constant';
        case BinaryExpression(:final operator)
            when operator.type == TokenType.EQ_EQ || operator.type == TokenType.BANG_EQ:
          return 'compare';
        case NamedExpression(:final name) when identical(p, node.parent) && _skipNames.contains(name.label.name):
          return 'name';
        case MethodInvocation(:final methodName, :final argumentList)
            when identical(argumentList, child) && _skipCalls.contains(methodName.name):
          return 'call';
        case InstanceCreationExpression(:final constructorName, :final argumentList)
            when identical(argumentList, child) &&
                (_skipCalls.contains(constructorName.type.name.lexeme) ||
                    _skipCalls.contains(constructorName.name?.name)):
          return 'call';
        case FunctionExpressionInvocation(:final argumentList) when identical(argumentList, child):
          break;
        case VariableDeclarationList(:final isConst) when isConst:
          return 'const';
        case FieldDeclaration(:final isStatic, :final fields) when isStatic && fields.isConst:
          return 'const';
        case MethodDeclaration(:final name):
          if (_skipMethods.hasMatch(name.lexeme)) return 'method';
          return null;
        case FunctionDeclaration(:final name) when p.parent is CompilationUnit:
          if (_skipMethods.hasMatch(name.lexeme)) return 'method';
          return null;
        case ConstructorDeclaration():
          return null;
        default:
          break;
      }
    }
    return null;
  }
}

/// The edits that remove `const` above [node]: a const creation or
/// literal, or a local const declaration (made final).
Iterable<_Edit> _unconst(AstNode node, String source) sync* {
  for (var p = node.parent; p != null; p = p.parent) {
    switch (p) {
      case InstanceCreationExpression(:final keyword?) when keyword.type == Keyword.CONST:
        yield _Edit(keyword.offset, _withSpace(keyword, source), '');
      case TypedLiteral(:final constKeyword?):
        yield _Edit(constKeyword.offset, _withSpace(constKeyword, source), '');
      case VariableDeclarationList(:final keyword?) when keyword.type == Keyword.CONST:
        yield _Edit(keyword.offset, keyword.length, 'final');
      case FunctionBody() || ClassMember() || CompilationUnit():
        return;
      default:
        break;
    }
  }
}

int _withSpace(Token t, String source) {
  var end = t.end;
  while (end < source.length && (source[end] == ' ' || source[end] == '\n')) {
    end++;
    if (source[end - 1] == '\n') break;
  }
  return end - t.offset;
}

String _quote(String key) {
  final escaped = key.replaceAll(r'\', r'\\').replaceAll("'", r"\'").replaceAll(r'$', r'\$').replaceAll('\n', r'\n');
  return "'$escaped'";
}

/// One pass over [path]: the new source, and how many strings it wrapped.
(String, int, Set<String>) _pass(String path, String source) {
  final unit = parseString(content: source, featureSet: FeatureSet.latestLanguageVersion(), path: path,
      throwIfDiagnostics: false).unit;
  final finder = _Finder(source);
  unit.accept(finder);
  // Outermost only: a candidate inside another's span waits.
  final spans = finder.found.toList()..sort((a, b) => a.node.offset.compareTo(b.node.offset));
  final outer = <_Candidate>[];
  var end = -1;
  for (final c in spans) {
    if (c.node.offset < end) continue;
    outer.add(c);
    end = c.node.end;
  }
  final edits = <_Edit>[];
  for (final c in outer) {
    final args = c.args.isEmpty ? '' : ', [${c.args.join(', ')}]';
    edits.add(_Edit(c.node.offset, c.node.length, 'tr(${_quote(c.key)}$args)'));
    edits.addAll(_unconst(c.node, source));
  }
  // Each offset once (two strings under one const), last first.
  final byOffset = <int, _Edit>{for (final e in edits) e.offset: e};
  final ordered = byOffset.values.toList()..sort((a, b) => b.offset.compareTo(a.offset));
  var out = source;
  for (final e in ordered) {
    out = out.replaceRange(e.offset, e.offset + e.length, e.text);
  }
  return (out, outer.length, finder.consts);
}

final _trKey = RegExp(r"""\btr\(\s*'((?:[^'\\]|\\.)*)'""");

void main(List<String> argv) {
  final root = Directory(argv.isEmpty ? '../..' : argv.first).absolute.path;
  final write = argv.contains('--write');
  final lib = Directory('$root/lib');
  final files = lib
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'))
      .where((f) {
        final rel = f.path.substring(lib.path.length + 1);
        return !_skipPaths.any(rel.startsWith);
      })
      .toList()
    ..sort((a, b) => a.path.compareTo(b.path));
  var total = 0;
  final consts = <String>{};
  for (final f in files) {
    var source = f.readAsStringSync();
    var count = 0;
    for (var i = 0; i < 6; i++) {
      final (next, n, c) = _pass(f.path, source);
      consts.addAll(c);
      if (n == 0) break;
      count += n;
      source = next;
    }
    if (count > 0) {
      total += count;
      stdout.writeln('${f.path.substring(root.length + 1)}: $count');
      if (write) {
        if (!source.contains("l10n/l10n.dart")) source = _addImport(source, f.path, lib.path);
        f.writeAsStringSync(source);
      }
    }
  }
  stdout.writeln('wrapped $total strings in ${files.length} files${write ? '' : ' (dry run)'}');
  // Every key in lib/ now, wrapped before or by this run.
  final keys = <String, List<String>>{};
  for (final f in lib.listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
    final rel = f.path.substring(root.length + 1);
    final text = write ? f.readAsStringSync() : f.readAsStringSync();
    for (final m in _trKey.allMatches(text)) {
      final key = m[1]!.replaceAll(r"\'", "'").replaceAll(r'\$', r'$').replaceAll(r'\n', '\n').replaceAll(r'\\', r'\');
      final line = text.substring(0, m.start).split('\n').length;
      (keys[key] ??= []).add('$rel:$line');
    }
  }
  final out = File('$root/tool/l10n/strings.json');
  out.writeAsStringSync(const JsonEncoder.withIndent('  ').convert({
    'keys': {for (final k in keys.keys.toList()..sort()) k: keys[k]},
    'constStrings': consts.toList()..sort(),
  }));
  stdout.writeln('${keys.length} keys, ${consts.length} const strings -> tool/l10n/strings.json');
}

String _addImport(String source, String path, String libPath) {
  final depth = path.substring(libPath.length + 1).split('/').length - 1;
  final rel = depth == 0 ? 'l10n/l10n.dart' : '${'../' * depth}l10n/l10n.dart';
  final imports = RegExp(r'^import .*;\n', multiLine: true).allMatches(source).toList();
  final line = "import '$rel';\n";
  if (imports.isEmpty) return line + source;
  final at = imports.last.end;
  return source.replaceRange(at, at, line);
}
