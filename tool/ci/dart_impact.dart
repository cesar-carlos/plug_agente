import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';

/// Keep scanner tokens, including punctuation absent from childEntities.
/// Only discard commas in lists where the AST makes them optional.
class _Syntax {
  final _predicates = <Expression>{};
  final _logical = <BinaryExpression>[];
  final _roles = <int, String>{};
  final _markers = <int, String>{};
  final _strings = <int, String>{};
  final _commas = <int>{};

  // Never manufacture a type promotion or unwrap a failed Result.
  String? _guardBypass(Expression node) {
    if (node is IsExpression) return node.notOperator == null ? 'T' : 'F';
    if (node is MethodInvocation) {
      if (node.methodName.name == 'isSuccess') return 'T';
      if (node.methodName.name == 'isError') return 'F';
    }
    if (node is BinaryExpression &&
        (node.leftOperand.unParenthesized is NullLiteral || node.rightOperand.unParenthesized is NullLiteral)) {
      if (node.operator.lexeme == '!=') return 'T';
      if (node.operator.lexeme == '==') return 'F';
    }
    return null;
  }

  void _predicate(Expression expression) {
    final value = expression.unParenthesized;
    if (value.inConstantContext) return;
    // Logical groups are represented by their operands, never counted
    // again as one more condition on the first operand's line.
    if (value is BinaryExpression && const {'&&', '||'}.contains(value.operator.lexeme)) return;
    _predicates.add(value);
  }

  void _ignoreTrailingComma(Token close) {
    final comma = close.previous;
    if (comma != null && comma.lexeme == ',') _commas.add(comma.offset);
  }

  void _visit(AstNode node, String parent) {
    if (node is Comment) return;
    // Keep decision sites separate from the enclosing block. An argument
    // passed by a branch is not itself a condition.
    final condition = switch (node) {
      IfStatement() => node.expression,
      IfElement() => node.expression,
      WhileStatement() => node.condition,
      DoStatement() => node.condition,
      ConditionalExpression() => node.condition,
      SwitchStatement() => node.expression,
      SwitchExpression() => node.expression,
      ForParts() => node.condition,
      _ => null,
    };
    if (condition != null) {
      _markers[condition.offset] = 'condition';
      if (node is! SwitchStatement &&
          node is! SwitchExpression &&
          !(node is IfStatement && node.caseClause != null) &&
          !(node is IfElement && node.caseClause != null)) {
        _predicate(condition);
      }
    }
    if (node is BinaryExpression) {
      final operator = node.operator;
      if (const {'&&', '||'}.contains(operator.lexeme)) {
        _logical.add(node);
        _predicate(node.leftOperand);
        _predicate(node.rightOperand);
        _markers[node.leftOperand.offset] = 'condition';
        _markers[node.rightOperand.offset] = 'condition';
        _markers[operator.offset] = 'condition';
      } else if (operator.lexeme == '??') {
        _markers[operator.offset] = 'condition';
      } else if (const {'==', '!=', '<', '>', '<=', '>='}.contains(operator.lexeme)) {
        _predicate(node);
        _markers[operator.offset] = 'comparison';
      }
    }
    if (node is ArgumentList) {
      for (final argument in node.arguments) {
        _markers.putIfAbsent(argument.offset, () => 'argument');
      }
    }
    switch (node) {
      case SimpleStringLiteral():
        _strings[node.offset] = node.value;
      case ArgumentList():
        _ignoreTrailingComma(node.rightParenthesis);
      case FormalParameterList():
        _ignoreTrailingComma(node.rightDelimiter ?? node.rightParenthesis);
      case ListLiteral() || SetOrMapLiteral():
        _ignoreTrailingComma(node.endToken);
    }
    final role = switch (node) {
      MethodDeclaration() || FunctionDeclaration() || ConstructorDeclaration() || FormalParameterList() => 'signature',
      ReturnStatement() || ExpressionFunctionBody() => 'result',
      FunctionBody() => 'body',
      IfStatement() ||
      ConditionalExpression() ||
      SwitchStatement() ||
      SwitchExpression() ||
      WhileStatement() => 'branch',
      ThrowExpression() || RethrowExpression() || CatchClause() => 'failure',
      Directive() => 'directive',
      _ => parent,
    };
    for (final entity in node.childEntities) {
      if (entity is AstNode) {
        _visit(entity, role);
      } else if (entity is Token) {
        _roles[entity.offset] = role;
      }
    }
  }

  Map<String, Object> describe(String source, {bool probes = false}) {
    final parsed = parseString(content: source, throwIfDiagnostics: false);
    if (parsed.errors.isNotEmpty) return {'invalid': true};
    final unit = parsed.unit;
    _visit(unit, 'declaration');
    if (probes) {
      // Keep call arguments and closures as separate decisions. Only
      // parentheses and logical negation can join adjacent boolean groups.
      final consumed = <Expression>{};
      final decisions = <Map<String, Object>>[];
      for (final root in _logical) {
        if (root.inConstantContext || consumed.contains(root)) continue;
        final mutations = <List<Object>>[];
        final guardBypass = <String?>[];
        final leaves = <List<int>>[];
        final seen = <String>{};
        var coupled = false;
        Object tree(Expression expression) {
          final node = expression.unParenthesized;
          if (node is BinaryExpression && const {'&&', '||'}.contains(node.operator.lexeme)) {
            consumed.add(node);
            return [node.operator.lexeme, tree(node.leftOperand), tree(node.rightOperand)];
          }
          if (node is PrefixExpression && node.operator.lexeme == '!') {
            return ['!', tree(node.operand)];
          }
          final at = parsed.lineInfo.getLocation(node.offset);
          if (node is BinaryExpression && !node.inConstantContext) {
            final operator = node.operator;
            final numericEquality = const {'==', '!='}.contains(operator.lexeme) && node.rightOperand is IntegerLiteral;
            if (numericEquality || const {'<', '>', '<=', '>='}.contains(operator.lexeme)) {
              final location = parsed.lineInfo.getLocation(operator.offset);
              mutations.add([
                location.lineNumber,
                location.columnNumber,
                node.offset,
                node.end,
                operator.offset,
                operator.lexeme,
              ]);
            }
          }
          if (node is BooleanLiteral || !seen.add(node.toSource())) coupled = true;
          guardBypass.add(_guardBypass(node));
          leaves.add([at.lineNumber, at.columnNumber, node.offset, node.end]);
          return leaves.length - 1;
        }

        Expression outer = root;
        while (outer.parent is ParenthesizedExpression ||
            (outer.parent is PrefixExpression && (outer.parent! as PrefixExpression).operator.lexeme == '!')) {
          outer = outer.parent! as Expression;
        }
        final statement = outer.parent;
        decisions.add({
          if (statement is IfStatement && statement.parent is Block && statement.expression == outer)
            'scope': statement.offset,
          'tree': tree(outer),
          'mutations': mutations,
          'guardBypass': guardBypass,
          'coupled': coupled,
          'leaves': leaves,
          'start': outer.offset,
          'end': outer.end,
          'line': parsed.lineInfo.getLocation(outer.offset).lineNumber,
          'last': parsed.lineInfo.getLocation(outer.end - 1).lineNumber,
        });
      }
      final spans = <List<int>>[];
      for (final value in _predicates) {
        final start = parsed.lineInfo.getLocation(value.offset);
        final operatorLine = value is BinaryExpression
            ? parsed.lineInfo.getLocation(value.operator.offset).lineNumber
            : start.lineNumber;
        spans.add([start.lineNumber, start.columnNumber, value.offset, value.end, operatorLine]);
      }
      spans.sort((a, b) => a[2].compareTo(b[2]));
      final entry = unit.declarations.whereType<FunctionDeclaration>().where((f) => f.name.lexeme == 'main');
      final body = entry.length == 1 ? entry.single.functionExpression.body : null;
      return {
        'spans': spans,
        'decisions': decisions,
        if (body is BlockFunctionBody && !body.isGenerator && unit.directives.every((d) => d is! PartOfDirective))
          'testEntry': [
            if (unit.directives.isEmpty) unit.declarations.first.offset else unit.directives.last.end,
            body.block.leftBracket.end,
          ],
      };
    }
    final rows = <List<Object>>[];
    if (unit.languageVersionToken case final version?) {
      rows.add([version.lexeme, 1, 'language']);
    }
    for (var token = unit.beginToken; !token.isEof; token = token.next!) {
      if (_commas.contains(token.offset)) continue;
      final value = _strings[token.offset];
      rows.add([
        if (value == null) token.lexeme else jsonEncode(value),
        parsed.lineInfo.getLocation(token.offset).lineNumber,
        _roles[token.offset] ?? 'syntax',
        ?_markers[token.offset],
      ]);
    }
    return {
      'tokens': rows,
      'imports': [
        for (final directive in unit.directives.whereType<ImportDirective>()) ?directive.uri.stringValue,
      ],
    };
  }
}

Future<void> main(List<String> args) async {
  final input = await stdin.transform(utf8.decoder).join();
  final sources = (jsonDecode(input) as Map<String, dynamic>).cast<String, String>();
  stdout.encoding = utf8;
  stdout.writeln(
    jsonEncode({
      for (final entry in sources.entries)
        entry.key: _Syntax().describe(entry.value, probes: args.contains('--probes')),
    }),
  );
}
