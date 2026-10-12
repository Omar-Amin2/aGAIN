// Makes the app's left/right layout follow the reading direction (P8 l10n,
// Arabic is right to left). A dev tool: run from tool/l10n,
//
//   dart run bin/rtl.dart ../.. [--write]
//
// EdgeInsets.only(left:, right:) and fromLTRB with different sides become
// EdgeInsetsDirectional (start/end); Alignment.*Left/Right become
// AlignmentDirectional.*Start/End; TextAlign.left/right become start/end;
// Positioned(left:/right:) becomes PositionedDirectional(start:/end:);
// BorderRadius.only(topLeft…) becomes BorderRadiusDirectional. Symmetric
// insets are left as they are. Where a value must stay a plain EdgeInsets
// or Alignment (arithmetic, .left), the analyzer says so and it is put back
// by hand.
import 'dart:io';

import 'package:analyzer/dart/analysis/features.dart';
import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

class _Edit {
  _Edit(this.offset, this.length, this.text);
  final int offset;
  final int length;
  final String text;
}

/// Left alone: drawings measured on the screen (plates, charts, the body
/// map), where left is left in any language.
const _skipFiles = ['widgets/barbell.dart', 'widgets/muscle_map.dart', 'widgets/charts/', 'l10n/'];

const _alignments = {
  'topLeft': 'topStart',
  'centerLeft': 'centerStart',
  'bottomLeft': 'bottomStart',
  'topRight': 'topEnd',
  'centerRight': 'centerEnd',
  'bottomRight': 'bottomEnd',
};

const _corners = {'topLeft': 'topStart', 'topRight': 'topEnd', 'bottomLeft': 'bottomStart', 'bottomRight': 'bottomEnd'};

class _Visitor extends RecursiveAstVisitor<void> {
  _Visitor(this.source);
  final String source;
  final edits = <_Edit>[];

  String _src(AstNode n) => source.substring(n.offset, n.end);

  /// `Type.ctor(args)` written either way, as (type, ctor, args, typeNode).
  (String, String, ArgumentList, AstNode)? _call(AstNode node) {
    if (node is MethodInvocation && node.target is SimpleIdentifier) {
      return ((node.target as SimpleIdentifier).name, node.methodName.name, node.argumentList, node.target!);
    }
    if (node is InstanceCreationExpression) {
      final ctor = node.constructorName;
      if (ctor.name != null) return (ctor.type.name.lexeme, ctor.name!.name, node.argumentList, ctor.type);
      return (ctor.type.name.lexeme, '', node.argumentList, ctor.type);
    }
    return null;
  }

  void _rename(ArgumentList args, Map<String, String> names) {
    for (final a in args.arguments) {
      if (a is NamedExpression && names.containsKey(a.name.label.name)) {
        final label = a.name.label;
        edits.add(_Edit(label.offset, label.length, names[label.name]!));
      }
    }
  }

  void _handle(AstNode node) {
    final call = _call(node);
    if (call == null) return;
    final (type, ctor, args, typeNode) = call;
    if (type == 'EdgeInsets' && ctor == 'only') {
      final named = {for (final a in args.arguments.whereType<NamedExpression>()) a.name.label.name: _src(a.expression)};
      if (!named.containsKey('left') && !named.containsKey('right')) return;
      if (named['left'] == named['right']) return;
      edits.add(_Edit(typeNode.offset, typeNode.length, 'EdgeInsetsDirectional'));
      _rename(args, {'left': 'start', 'right': 'end'});
    } else if (type == 'EdgeInsets' && ctor == 'fromLTRB' && args.arguments.length == 4) {
      if (_src(args.arguments[0]) == _src(args.arguments[2])) return;
      final dot = source.indexOf('fromLTRB', typeNode.end);
      edits.add(_Edit(typeNode.offset, typeNode.length, 'EdgeInsetsDirectional'));
      edits.add(_Edit(dot, 'fromLTRB'.length, 'fromSTEB'));
    } else if (type == 'Positioned' && ctor == '') {
      final names = {for (final a in args.arguments.whereType<NamedExpression>()) a.name.label.name};
      if (!names.contains('left') && !names.contains('right')) return;
      edits.add(_Edit(typeNode.offset, typeNode.length, 'PositionedDirectional'));
      _rename(args, {'left': 'start', 'right': 'end'});
    } else if (type == 'BorderRadius' && ctor == 'only') {
      final names = {for (final a in args.arguments.whereType<NamedExpression>()) a.name.label.name};
      if (!names.any(_corners.containsKey)) return;
      edits.add(_Edit(typeNode.offset, typeNode.length, 'BorderRadiusDirectional'));
      _rename(args, _corners);
    }
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    _handle(node);
    super.visitMethodInvocation(node);
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    _handle(node);
    super.visitInstanceCreationExpression(node);
  }

  @override
  void visitPrefixedIdentifier(PrefixedIdentifier node) {
    final prefix = node.prefix.name;
    final id = node.identifier.name;
    if (prefix == 'Alignment' && _alignments.containsKey(id)) {
      edits.add(_Edit(node.offset, node.length, 'AlignmentDirectional.${_alignments[id]}'));
    } else if (prefix == 'TextAlign' && (id == 'left' || id == 'right')) {
      edits.add(_Edit(node.offset, node.length, 'TextAlign.${id == 'left' ? 'start' : 'end'}'));
    }
    super.visitPrefixedIdentifier(node);
  }
}

void main(List<String> argv) {
  final root = Directory(argv.isEmpty ? '../..' : argv.first).absolute.path;
  final write = argv.contains('--write');
  final lib = Directory('$root/lib');
  var total = 0;
  for (final f in lib.listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
    final rel = f.path.substring(lib.path.length + 1);
    if (_skipFiles.any(rel.startsWith)) continue;
    final source = f.readAsStringSync();
    final unit = parseString(content: source, featureSet: FeatureSet.latestLanguageVersion(), throwIfDiagnostics: false).unit;
    final v = _Visitor(source);
    unit.accept(v);
    if (v.edits.isEmpty) continue;
    final ordered = {for (final e in v.edits) e.offset: e}.values.toList()..sort((a, b) => b.offset.compareTo(a.offset));
    var out = source;
    for (final e in ordered) {
      out = out.replaceRange(e.offset, e.offset + e.length, e.text);
    }
    total += ordered.length;
    stdout.writeln('lib/$rel: ${ordered.length}');
    if (write) f.writeAsStringSync(out);
  }
  stdout.writeln('$total edits${write ? '' : ' (dry run)'}');
}
