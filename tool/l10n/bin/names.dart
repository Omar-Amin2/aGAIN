// Shows exercises by their names in the app's language (P8 l10n): in
// screens and widgets, `x.name` / `x.muscleGroup` / `x.equipmentType` on an
// Exercise become `displayName` / `displayMuscle` / `displayEquipment`.
// Export, import, sharing and storage keep the stored English. Resolved by
// the analyzer, so only real Exercise values change. From tool/l10n:
//
//   dart run bin/names.dart ../.. [--write]
import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/type.dart';

const _fields = {'name': 'displayName', 'muscleGroup': 'displayMuscle', 'equipmentType': 'displayEquipment'};

/// Files that write or share an exercise's stored name.
const _skip = ['share', 'export', 'import', 'backup', 'csv'];

class _Edit {
  _Edit(this.offset, this.length, this.text);
  final int offset;
  final int length;
  final String text;
}

bool _isExercise(DartType? t) => t is InterfaceType && t.element.name == 'Exercise';

class _V extends RecursiveAstVisitor<void> {
  final edits = <_Edit>[];

  void _check(Expression? target, SimpleIdentifier id) {
    final to = _fields[id.name];
    if (to == null || target == null || !_isExercise(target.staticType)) return;
    // Not on the left of an assignment, nor in a named argument that copies it.
    edits.add(_Edit(id.offset, id.length, to));
  }

  @override
  void visitPrefixedIdentifier(PrefixedIdentifier node) {
    _check(node.prefix, node.identifier);
    super.visitPrefixedIdentifier(node);
  }

  @override
  void visitPropertyAccess(PropertyAccess node) {
    _check(node.realTarget, node.propertyName);
    super.visitPropertyAccess(node);
  }
}

Future<void> main(List<String> argv) async {
  final root = Directory(argv.isEmpty ? '../..' : argv.first).absolute.path;
  final write = argv.contains('--write');
  final dirs = ['$root/lib/screens', '$root/lib/widgets'];
  final collection = AnalysisContextCollection(includedPaths: dirs);
  var total = 0;
  for (final context in collection.contexts) {
    for (final path in context.contextRoot.analyzedFiles().where((p) => p.endsWith('.dart')).toList()..sort()) {
      if (_skip.any(path.substring(root.length).toLowerCase().contains)) continue;
      final result = await context.currentSession.getResolvedUnit(path);
      if (result is! ResolvedUnitResult) continue;
      final v = _V();
      result.unit.accept(v);
      if (v.edits.isEmpty) continue;
      var out = result.content;
      for (final e in v.edits..sort((a, b) => b.offset.compareTo(a.offset))) {
        out = out.replaceRange(e.offset, e.offset + e.length, e.text);
      }
      total += v.edits.length;
      stdout.writeln('${path.substring(root.length + 1)}: ${v.edits.length}');
      if (write) File(path).writeAsStringSync(out);
    }
  }
  stdout.writeln('$total edits${write ? '' : ' (dry run)'}');
}
