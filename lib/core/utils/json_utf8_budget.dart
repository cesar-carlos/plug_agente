import 'dart:convert';

/// Exact JSON byte count without retaining the encoded document. Returns null
/// at the first over-budget chunk. Other encoding errors propagate to callers.
int? jsonUtf8BytesWithinBudget(Object? value, int budgetBytes) {
  if (budgetBytes <= 0) return null;
  final sink = _Utf8BudgetSink(budgetBytes);
  try {
    final jsonSink = JsonUtf8Encoder().startChunkedConversion(sink);
    jsonSink.add(value);
    jsonSink.close();
    return sink._total;
  } on _PayloadUtf8BudgetExceeded {
    return null;
  }
}

class _PayloadUtf8BudgetExceeded implements Exception {
  const _PayloadUtf8BudgetExceeded();
}

class _Utf8BudgetSink extends ByteConversionSinkBase {
  _Utf8BudgetSink(this.budgetBytes);

  final int budgetBytes;
  int _total = 0;

  @override
  void add(List<int> chunk) {
    _total += chunk.length;
    if (_total > budgetBytes) {
      throw const _PayloadUtf8BudgetExceeded();
    }
  }

  @override
  void close() {}
}
