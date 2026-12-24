# Dart feature rules

Apply the [SDK and style requirements](../coding_style.mdc#version-aware-usage) and read only the feature in use.

## Pattern Matching

- Use patterns quando simplificarem leitura e eliminarem casts
- Use `if case` para validar e destructurar ao mesmo tempo quando isso substituir
  casts ou null checks ruidosos
- Use destructuring em records e objetos quando os nomes extraidos ficarem mais
  claros que acessos repetidos
- Evite patterns muito densos; se a leitura exigir decodificar a sintaxe, extraia
  uma funcao ou valor intermediario

```dart
switch (result) {
  case Success(value: final rows):
    return rows.length;
  case Failure():
    return 0;
}
```

## Dot Shorthand

- Prefira dot shorthand quando o tipo estiver obvio pelo contexto e isso reduzir
  ruido visual
- Bons usos: enum values em atribuicoes, argumentos tipados e `switch`; named
  constructors/factories; static members; `.new()` em inicializadores cujo tipo
  ja esta explicito
- Use com mais cuidado quando a origem do simbolo puder ficar ambigua
- Evite dot shorthand com `var`, chains longas ou expressoes sem contexto de
  tipo evidente
- Evite dot shorthand se ele dificultar a navegacao ou a leitura fora do contexto

```dart
enum ConnectionPhase { ready, pending }

final phase = ConnectionPhase.ready;
final isReady = phase == .ready;
```

## Tear-offs

- Use tear-offs quando eles deixarem callbacks e construtores mais diretos,
  legiveis e idiomaticos
- Prefira tear-off a lambda trivial que apenas repassa a mesma assinatura para
  funcao, metodo, named constructor ou unnamed constructor
- Evite tear-off quando ele esconder parametros relevantes, dificultar leitura
  ou tornar o fluxo menos obvio
- Quando uma closure precisar de nome e corpo proprio, prefira declaracao de
  funcao local em vez de variavel recebendo lambda

```dart
items.map(UserTile.new);
onPressed: controller.refresh;
```

## Records

- Use records para retornos pequenos e coesos, quando uma classe dedicada
  seria excesso
- Prefira named fields em records publicos ou retornos que precisam ser lidos
  fora de um escopo pequeno
- Destructure records perto do ponto de uso quando isso deixar o fluxo mais
  explicito
- Nao use records para entidades de dominio, estados ricos ou dados que precisam
  de invariantes, comportamento, documentacao propria ou evolucao de API

```dart
({int rows, Duration elapsed}) summarize(QueryMetrics metrics) {
  return (
    rows: metrics.rows,
    elapsed: metrics.elapsed,
  );
}
```

## Switch Expressions

- Prefira `switch` exaustivo para enums e sealed types
- Em `switch expression`, use `_` para fallback apenas quando o dominio for
  realmente aberto; para enums e sealed types, prefira deixar o analyzer apontar
  variantes faltantes
- Use guard clauses (`when`) quando a condicao complementar pertencer ao proprio
  case e mantiver o `switch` legivel

```dart
final icon = switch (status) {
  ConnectionStatus.connected => Icons.check_circle,
  ConnectionStatus.connecting => Icons.sync,
  ConnectionStatus.disconnected => Icons.error,
};
```

## Sealed Classes

- Use `sealed class` para modelar variantes fixas, como estados de UI, eventos,
  failures tipados e respostas de dominio
- Prefira sealed classes a enums quando cada variante precisar carregar dados
- Em `switch` sobre sealed types, evite `default`; deixe o compilador sinalizar
  variantes faltantes
- Mantenha subtipos diretos de uma sealed class no mesmo arquivo ou biblioteca
  quando isso ajudar a preservar a visao completa do conjunto fechado

```dart
sealed class QueryState {}

class QueryLoading extends QueryState {}

class QueryLoaded extends QueryState {
  QueryLoaded(this.rows);

  final List<String> rows;
}

class QueryError extends QueryState {
  QueryError(this.failure);

  final AppFailure failure;
}
```

## Class Modifiers

- Use `sealed` para hierarquias fechadas que devem ser exaustivas em `switch`
- Use `interface` quando a classe define um contrato para implementacoes externas
  sem expor heranca de implementacao
- Use `base` ou `final` quando a classe precisa controlar como pode ser
  estendida fora da biblioteca
- Evite modifiers por reflexo; escolha o modifier pela promessa de API que o
  tipo precisa fazer

```dart
sealed class ConnectionState {}

final class Connected extends ConnectionState {}

final class Disconnected extends ConnectionState {}
```

## Extension Methods

- Use extensions quando o comportamento fizer sentido semantico no tipo receptor
- Prefira extensoes em `BuildContext` para helpers de tema, layout e acesso a
  tokens. Neste repositorio o acesso vigente e `FluentTheme` via
  `AppThemeColorsContext` em `lib/core/theme/app_colors.dart`
- Evite colocar regra de negocio ou side effects em extensoes de tipos
  primitivos
- Se o receiver nao melhorar a leitura no ponto de uso, prefira funcao nomeada

## Extension Types

- Considere extension types para wrappers leves com semantica forte sobre um
  valor existente, quando uma classe completa seria excesso
- Use com parcimonia em fronteiras de dominio ou IDs tipados; confirme que a
  semantica estatica melhora a seguranca sem confundir runtime e serializacao
- Prefira value objects normais quando precisar de invariantes complexas,
  comportamento rico ou compatibilidade clara com frameworks/codegen
