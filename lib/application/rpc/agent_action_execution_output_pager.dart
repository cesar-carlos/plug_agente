import 'dart:convert';

import 'package:plug_agente/core/constants/agent_action_rpc_constants.dart';
import 'package:plug_agente/domain/actions/captured_output_utf8_window.dart';

/// Per-stream UTF-8 window for redacted stdout/stderr in JSON-RPC results.
final class AgentActionExecutionOutputPaging {
  const AgentActionExecutionOutputPaging({
    this.stdoutOffsetUtf8 = 0,
    this.stderrOffsetUtf8 = 0,
    this.maxOutputBytesPerStream = AgentActionRpcConstants.defaultMaxOutputBytesPerStream,
  });

  final int stdoutOffsetUtf8;
  final int stderrOffsetUtf8;
  final int maxOutputBytesPerStream;
}

CapturedOutputUtf8Window sliceUtf8TextWindow(
  String fullText,
  int offsetUtf8,
  int maxBytes,
) {
  final bytes = utf8.encode(fullText);
  return capturedOutputWindow(bytes, offsetUtf8: offsetUtf8, maxBytes: maxBytes, totalBytes: bytes.length);
}

Map<String, dynamic> buildCapturedOutputRpcMap({
  required bool captured,
  required bool storageTruncated,
  required String? fullText,
  required int offsetUtf8,
  required int maxBytes,
  CapturedOutputUtf8Window? precomputedWindow,
}) {
  if (!captured) {
    return <String, dynamic>{
      'captured': false,
      'truncated': storageTruncated,
      'utf8_total_bytes': 0,
      'offset': 0,
      'next_offset': 0,
      'response_truncated': false,
    };
  }
  final CapturedOutputUtf8Window window;
  if (precomputedWindow != null) {
    window = precomputedWindow;
  } else if (fullText != null) {
    window = sliceUtf8TextWindow(fullText, offsetUtf8, maxBytes);
  } else {
    return <String, dynamic>{
      'captured': true,
      'truncated': storageTruncated,
      'utf8_total_bytes': 0,
      'offset': offsetUtf8,
      'next_offset': offsetUtf8,
      'response_truncated': false,
    };
  }
  return <String, dynamic>{
    'captured': true,
    'truncated': storageTruncated,
    'text': window.text,
    'utf8_total_bytes': window.totalBytes,
    'offset': window.effectiveStart,
    'next_offset': window.nextOffset,
    'response_truncated': window.responseTruncated,
  };
}
