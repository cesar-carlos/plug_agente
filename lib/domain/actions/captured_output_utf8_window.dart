import 'dart:convert';
import 'dart:typed_data';

/// UTF-8 slice of captured stdout/stderr for paging (RPC or UI).
typedef CapturedOutputUtf8Window = ({
  String text,
  int nextOffset,
  int totalBytes,
  bool responseTruncated,
  int effectiveStart,
});

/// Offsets refer to a valid UTF-8 stream. Align both edges without decoding a
/// partial character or repeatedly copying a slice to find a valid boundary.
int capturedOutputBoundary(Uint8List bytes, int offset) {
  var index = offset.clamp(0, bytes.length);
  while (index > 0 && index < bytes.length && (bytes[index] & 0xC0) == 0x80) {
    index--;
  }
  return index;
}

/// A page or storage chunk is part of an existing text, not a new file.
/// Dart's decoder consumes an initial UTF-8 BOM, even at a nonzero offset.
String decodeCapturedOutput(Uint8List bytes, int start, int end) {
  final text = utf8.decoder.convert(bytes, start, end);
  if (end - start >= 3 && bytes[start] == 0xEF && bytes[start + 1] == 0xBB && bytes[start + 2] == 0xBF) {
    return '\uFEFF$text';
  }
  return text;
}

CapturedOutputUtf8Window capturedOutputWindow(
  Uint8List bytes, {
  required int offsetUtf8,
  required int maxBytes,
  required int totalBytes,
  int baseOffset = 0,
}) {
  final start = capturedOutputBoundary(bytes, offsetUtf8 - baseOffset);
  final size = maxBytes.clamp(0, bytes.length - start);
  final end = capturedOutputBoundary(bytes, start + size);
  return (
    text: decodeCapturedOutput(bytes, start, end),
    effectiveStart: baseOffset + start,
    nextOffset: baseOffset + end,
    totalBytes: totalBytes,
    responseTruncated: baseOffset + end < totalBytes,
  );
}
