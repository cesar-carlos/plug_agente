import 'dart:convert';

import 'package:plug_agente/core/constants/agent_action_captured_output_constants.dart';
import 'package:plug_agente/domain/actions/captured_output_utf8_window.dart';

/// One persisted UTF-8 chunk of captured stdout/stderr.
final class AgentActionCapturedOutputChunkSlice {
  const AgentActionCapturedOutputChunkSlice({
    required this.chunkIndex,
    required this.utf8Offset,
    required this.payload,
  });

  final int chunkIndex;
  final int utf8Offset;
  final String payload;
}

/// Splits redacted captured text into bounded Drift chunk rows.
abstract final class AgentActionCapturedOutputChunker {
  static bool shouldSpillToChunks(String text) {
    final limit = AgentActionCapturedOutputConstants.inlineMaxUtf8Bytes;
    // A UTF-16 code unit needs between one and three UTF-8 bytes.
    if (text.length > limit) return true;
    if (text.length * 3 <= limit) return false;
    return utf8.encode(text).length > limit;
  }

  static List<AgentActionCapturedOutputChunkSlice> split(String text) {
    final bytes = utf8.encode(text);
    if (bytes.isEmpty) {
      return const <AgentActionCapturedOutputChunkSlice>[];
    }

    final chunkSize = AgentActionCapturedOutputConstants.chunkPayloadUtf8Bytes;
    final slices = <AgentActionCapturedOutputChunkSlice>[];
    var offset = 0;
    var index = 0;
    while (offset < bytes.length) {
      final end = capturedOutputBoundary(bytes, offset + chunkSize);
      slices.add(
        AgentActionCapturedOutputChunkSlice(
          chunkIndex: index,
          utf8Offset: offset,
          payload: decodeCapturedOutput(bytes, offset, end),
        ),
      );
      offset = end;
      index++;
    }
    return slices;
  }
}
