# Selected Dart and Flutter examples

## Explicit types

[Rule](../coding_style.mdc#tipos-e-legibilidade)

```dart
String formatUserName(User user) {
  if (user.firstName.isEmpty && user.lastName.isEmpty) {
    return 'Anonymous';
  }

  return '${user.firstName} ${user.lastName}'.trim();
}
```

## Small functions

[Rule](../coding_style.mdc#funcoes-metodos-e-classes)

```dart
bool get isReady => _status == Status.ready;

Future<Result<User>> execute({
  required String id,
  bool forceRefresh = false,
}) async {
  if (id.isEmpty) {
    return Failure(ValidationFailure('ID cannot be empty'));
  }

  return repository.getById(id, forceRefresh: forceRefresh);
}
```

## Naming

[Rule](../coding_style.mdc#naming-conventions)

```dart
class QueryExecutor {}

const defaultTimeout = Duration(seconds: 30);

bool get isConnected => _connection != null;
```

## Imports

[Rule](../coding_style.mdc#imports-e-bibliotecas)

```dart
import 'dart:async';
import 'dart:developer' as developer;

import 'package:flutter/material.dart';
import 'package:result_dart/result_dart.dart';

import '../models/query_result.dart';
```

## Constants

[Rule](../coding_style.mdc#const-final-e-literais)

```dart
const retryLimit = 3;

final String message = 'Query ${request.id} finished in ${metrics.elapsedMs}ms';
```

## Collections

[Rule](../coding_style.mdc#collections)

```dart
final List<String> activeIds = users
    .where((User user) => user.isActive)
    .map((User user) => user.id)
    .toList();
```

## Async errors

[Rule](../coding_style.mdc#async-erros-e-logging)

```dart
import 'dart:developer' as developer;

Future<User> loadUser(String id) async {
  try {
    final Map<String, Object?> json = await api.fetchUser(id);
    return User.fromJson(json);
  } on SocketException catch (error, stackTrace) {
    developer.log(
      'Network error while loading user',
      name: 'app.user_service',
      error: error,
      stackTrace: stackTrace,
    );
    rethrow;
  }
}
```

## Widget state

[Rule](../flutter_widgets.mdc#stateless-vs-stateful)

```dart
class CounterPanel extends StatefulWidget {
  const CounterPanel({super.key});

  @override
  State<CounterPanel> createState() => _CounterPanelState();
}

class _CounterPanelState extends State<CounterPanel> {
  final FocusNode _focusNode = FocusNode();
  int _counter = 0;

  void _increment() {
    setState(() {
      _counter++;
    });
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text('Counter: $_counter'),
        ElevatedButton(
          onPressed: _increment,
          child: const Text('Increment'),
        ),
      ],
    );
  }
}
```

## Composition

[Rule](../flutter_widgets.mdc#composicao-e-estrutura)

```dart
class UserListPage extends StatelessWidget {
  final List<User> users;

  const UserListPage({
    super.key,
    required this.users,
  });

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      itemCount: users.length,
      itemBuilder: (BuildContext context, int index) {
        return _UserListItem(user: users[index]);
      },
    );
  }
}

class _UserListItem extends StatelessWidget {
  final User user;

  const _UserListItem({
    required this.user,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      title: Text(user.name),
      subtitle: Text(user.email),
    );
  }
}
```

## Layout

[Rule](../flutter_widgets.mdc#layout)

```dart
Row(
  children: [
    const Expanded(
      child: Text('Query result'),
    ),
    const SizedBox(width: 8),
    Flexible(
      child: ElevatedButton(
        onPressed: () {},
        child: const Text('Retry'),
      ),
    ),
  ],
)
```

## Rebuilds

[Rule](../flutter_widgets.mdc#performance-de-build)

```dart
Future<List<int>> _process(List<int> values) async {
  return compute(_squareValues, values);
}

List<int> _squareValues(List<int> values) {
  return values.map((int value) => value * value).toList();
}
```

## Inputs

[Rule](../flutter_widgets.mdc#inputs-imagens-e-acessibilidade-no-codigo)

```dart
TextField(
  textCapitalization: TextCapitalization.none,
  keyboardType: TextInputType.emailAddress,
  textInputAction: TextInputAction.next,
  onSubmitted: (_) => FocusScope.of(context).nextFocus(),
)
```
