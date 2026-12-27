import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:plug_agente/core/constants/agent_action_captured_output_constants.dart';
import 'package:plug_agente/domain/actions/agent_action_captured_output_chunker.dart';

void main() {
  group('AgentActionCapturedOutputChunker', () {
    test('should not spill when utf8 size is within inline max', () {
      final text = 'a' * (AgentActionCapturedOutputConstants.inlineMaxUtf8Bytes ~/ 2);
      expect(AgentActionCapturedOutputChunker.shouldSpillToChunks(text), isFalse);
    });

    test('uses the UTF-8 byte limit for ASCII, accents and surrogate pairs', () {
      final limit = AgentActionCapturedOutputConstants.inlineMaxUtf8Bytes;
      for (final value in ['x', 'ç', '€', '😀']) {
        final width = utf8.encode(value).length;
        final exact = value * (limit ~/ width) + 'a' * (limit % width);
        expect(AgentActionCapturedOutputChunker.shouldSpillToChunks(exact), isFalse);
        expect(AgentActionCapturedOutputChunker.shouldSpillToChunks('${exact}x'), isTrue);
      }
    });

    test('keeps byte offsets and internal U+FEFF at a chunk boundary', () {
      final size = AgentActionCapturedOutputConstants.chunkPayloadUtf8Bytes;
      final text = '${'x' * size}\uFEFF${'y' * (size - 4)}😀z';
      final slices = AgentActionCapturedOutputChunker.split(text);
      expect(slices.map((s) => s.utf8Offset), [0, size, 2 * size - 1]);
      expect(slices[1].payload.startsWith('\uFEFF'), isTrue);
      expect(slices.last.payload, '😀z');
      expect(slices.map((s) => s.payload).join(), text);
    });

    test('should spill and round-trip utf8 text across chunk boundaries', () {
      final text = 'line\n' * 6000;
      expect(AgentActionCapturedOutputChunker.shouldSpillToChunks(text), isTrue);

      final slices = AgentActionCapturedOutputChunker.split(text);
      expect(slices.length, greaterThanOrEqualTo(1));
      if (utf8.encode(text).length > AgentActionCapturedOutputConstants.chunkPayloadUtf8Bytes) {
        expect(slices.length, greaterThan(1));
      }

      final rebuilt = StringBuffer();
      for (final slice in slices) {
        expect(slice.chunkIndex, slices.indexOf(slice));
        rebuilt.write(slice.payload);
      }
      expect(rebuilt.toString(), text);
      expect(utf8.encode(rebuilt.toString()).length, utf8.encode(text).length);
    });
  });
}
