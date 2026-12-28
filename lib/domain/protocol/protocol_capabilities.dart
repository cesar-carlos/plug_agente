import 'package:plug_agente/core/constants/connection_constants.dart';
import 'package:plug_agente/core/constants/protocol_version.dart';
import 'package:plug_agente/domain/protocol/transport_extension_negotiation.dart';

/// Protocol capabilities for negotiation between client and server.
///
/// Used during agent registration to determine which protocol version,
/// encoding, and compression methods are supported.
class ProtocolCapabilities {
  const ProtocolCapabilities({
    required this.protocols,
    required this.encodings,
    required this.compressions,
    this.extensions = const {},
    this.limits = const TransportLimits(),
  });

  factory ProtocolCapabilities.fromJson(Map<String, dynamic> json) {
    return ProtocolCapabilities(
      protocols: (json['protocols'] as List<dynamic>).cast<String>(),
      encodings: (json['encodings'] as List<dynamic>).cast<String>(),
      compressions: (json['compressions'] as List<dynamic>).cast<String>(),
      extensions: json['extensions'] as Map<String, dynamic>? ?? const {},
      limits: json['limits'] != null
          ? TransportLimits.fromJson(json['limits'] as Map<String, dynamic>)
          : const TransportLimits(),
    );
  }

  factory ProtocolCapabilities.defaultCapabilities({
    bool binaryPayload = true,
    List<String> compressions = const ['gzip', 'none'],
    // Default raised from 1024 to 4096 bytes: gzip frequently INCREASES size
    // for payloads under ~4 KiB due to header overhead. Threshold trades
    // bandwidth for CPU; tune via metrics if you observe regressions.
    int compressionThreshold = 4096,
    // Default lowered from 20x to 10x: realistic gzip ratios for JSON RPC
    // payloads rarely exceed 10x. Tighter bound is a stronger zip-bomb defense
    // without rejecting legitimate compressible payloads.
    double maxInflationRatio = 10,
    bool signatureRequired = false,
    List<String> signatureAlgorithms = const ['hmac-sha256'],
    bool streamingResults = false,
    int? recommendedStreamPullWindowSize,
    int? maxStreamPullWindowSize,
    bool sqlReadOnly = false,
    bool sqlDescribeQuery = false,
    Map<String, dynamic>? sqlOperations,
    Map<String, dynamic>? agentActions,
    Map<String, dynamic>? parallelBatchDispatch,
  }) {
    final extensions = <String, dynamic>{
      if (sqlReadOnly) 'sqlReadOnly': 1,
      if (sqlReadOnly) 'sqlGuardedPagination': 1,
      if (sqlDescribeQuery) 'sqlDescribeQuery': 1,
      if (sqlDescribeQuery) 'sqlDescribeQueryParams': 1,
      'sourceDiscovery': 1,
      'sourceIdentity': 1,
      'sourceSchema': 1,
      'sourceConstraints': 1,
      'batchSupport': true,
      'bulkInsert': true,
      'binaryPayload': binaryPayload,
      'compressionThreshold': compressionThreshold,
      'protocolReadyAck': true,
      'maxInflationRatio': maxInflationRatio,
      'signatureRequired': signatureRequired,
      'signatureScope': 'transport-frame',
      'signatureAlgorithms': signatureAlgorithms,
      'streamingResults': streamingResults,
      'plugProfile': ProtocolVersion.plugProfile,
      'orderedBatchResponses': true,
      'notificationNullIdCompatibility': true,
      'paginationModes': ['page-offset', 'cursor-keyset', 'cursor-offset'],
      'traceContext': ['w3c-trace-context', 'legacy-trace-id'],
      'errorFormat': 'structured-error-data',
      // Backpressure window hints communicate the agent's preferred and maximum
      // pull window sizes to the hub. The hub may pick a value <= max and
      // SHOULD start with `recommended`. See socket_communication_standard.md.
      'recommendedStreamPullWindowSize':
          recommendedStreamPullWindowSize ?? ConnectionConstants.recommendedStreamPullWindowSize,
      'maxStreamPullWindowSize': maxStreamPullWindowSize ?? ConnectionConstants.maxBackpressureChunkQueueSize,
      TransportExtensionNegotiation.clientRequestIdEcho: TransportExtensionNegotiation.clientRequestIdEchoVersion,
      TransportExtensionNegotiation.agentPhaseTimings: TransportExtensionNegotiation.agentPhaseTimingsVersion,
      TransportExtensionNegotiation.healthPiggyback:
          TransportExtensionNegotiation.defaultHealthPiggybackAdvertisement(),
    };
    if (binaryPayload) {
      extensions['transportFrame'] = 'payload-frame/1.0';
    }
    if (sqlOperations != null) extensions['sqlOperations'] = sqlOperations;
    if (agentActions != null) {
      extensions['agentActions'] = agentActions;
      extensions['actionDefinitionGuard'] = 1;
    }
    if (parallelBatchDispatch != null) {
      extensions['parallelBatchDispatch'] = parallelBatchDispatch;
    }

    return ProtocolCapabilities(
      protocols: ['jsonrpc-v2'],
      encodings: ['json'],
      compressions: compressions,
      extensions: extensions,
    );
  }

  final List<String> protocols;
  final List<String> encodings;
  final List<String> compressions;
  final Map<String, dynamic> extensions;
  final TransportLimits limits;

  Map<String, dynamic> toJson() {
    return {
      'protocols': protocols,
      'encodings': encodings,
      'compressions': compressions,
      'extensions': extensions,
      'limits': limits.toJson(),
    };
  }

  /// Checks if a specific protocol is supported.
  bool supportsProtocol(String protocol) => protocols.contains(protocol);

  /// Checks if a specific encoding is supported.
  bool supportsEncoding(String encoding) => encodings.contains(encoding);

  /// Checks if a specific compression is supported.
  bool supportsCompression(String compression) => compressions.contains(compression);

  /// Checks if JSON-RPC v2 is supported.
  bool get supportsJsonRpcV2 => protocols.contains('jsonrpc-v2');

  /// Checks if batch requests are supported.
  bool get supportsBatch => extensions['batchSupport'] as bool? ?? false;

  /// Checks if binary payload is supported.
  bool get supportsBinaryPayload => extensions['binaryPayload'] as bool? ?? false;
}

/// Negotiated protocol configuration after handshake.
class ProtocolConfig {
  const ProtocolConfig({
    required this.protocol,
    required this.encoding,
    required this.compression,
    this.compressionThreshold = 4096,
    this.maxInflationRatio = 10,
    this.signatureRequired = false,
    this.signatureAlgorithms = const [],
    this.effectiveLimits = const TransportLimits(),
    this.negotiatedExtensions = const {},
  });

  final String protocol;
  final String encoding;
  final String compression;
  final int compressionThreshold;
  final double maxInflationRatio;
  final bool signatureRequired;
  final List<String> signatureAlgorithms;
  final TransportLimits effectiveLimits;
  final Map<String, dynamic> negotiatedExtensions;

  bool get isJsonRpcV2 => protocol == 'jsonrpc-v2';
  bool get usesCompression => compression != 'none';
  bool get usesBinaryPayload => negotiatedExtensions['binaryPayload'] as bool? ?? false;
  bool get usesTransportFrame => negotiatedExtensions['transportFrame'] == 'payload-frame/1.0';
}

/// Transport-level operational limits announced during handshake.
class TransportLimits {
  const TransportLimits({
    int? maxPayloadBytes,
    int? maxCompressedPayloadBytes,
    int? maxDecodedPayloadBytes,
    this.maxRows = defaultMaxRows,
    this.maxBatchSize = defaultMaxBatchSize,
    this.maxConcurrentStreams = defaultMaxConcurrentStreams,
    this.streamingChunkSize = defaultStreamingChunkSize,
    this.streamingRowThreshold = defaultStreamingRowThreshold,
  }) : maxCompressedPayloadBytes = maxCompressedPayloadBytes ?? maxPayloadBytes ?? defaultMaxCompressedPayloadBytes,
       maxDecodedPayloadBytes = maxDecodedPayloadBytes ?? maxPayloadBytes ?? defaultMaxDecodedPayloadBytes;

  factory TransportLimits.fromJson(Map<String, dynamic> json) {
    return TransportLimits(
      maxCompressedPayloadBytes:
          json['max_compressed_payload_bytes'] as int? ??
          json['max_payload_bytes'] as int? ??
          defaultMaxCompressedPayloadBytes,
      maxDecodedPayloadBytes:
          json['max_decoded_payload_bytes'] as int? ??
          json['max_payload_bytes'] as int? ??
          defaultMaxDecodedPayloadBytes,
      maxRows: json['max_rows'] as int? ?? defaultMaxRows,
      maxBatchSize: json['max_batch_size'] as int? ?? defaultMaxBatchSize,
      maxConcurrentStreams: json['max_concurrent_streams'] as int? ?? defaultMaxConcurrentStreams,
      streamingChunkSize: json['streaming_chunk_size'] as int? ?? defaultStreamingChunkSize,
      streamingRowThreshold: json['streaming_row_threshold'] as int? ?? defaultStreamingRowThreshold,
    );
  }

  static const int defaultMaxPayloadBytes = 10 * 1024 * 1024; // 10 MB
  static const int defaultMaxCompressedPayloadBytes = defaultMaxPayloadBytes;
  static const int defaultMaxDecodedPayloadBytes = defaultMaxPayloadBytes;
  static const int defaultMaxRows = 50000;
  static const int defaultMaxBatchSize = 32;

  /// Default upper bound for concurrent backpressure stream emitters at the
  /// protocol layer. The transport-level cap
  /// [`ConnectionConstants.maxConcurrentRpcStreams`] is the absolute hard
  /// ceiling and overrides any negotiated value above it.
  static const int defaultMaxConcurrentStreams = 16;
  static const int defaultStreamingChunkSize = 500;
  static const int defaultStreamingRowThreshold = 500;

  final int maxCompressedPayloadBytes;
  final int maxDecodedPayloadBytes;
  final int maxRows;
  final int maxBatchSize;
  final int maxConcurrentStreams;
  final int streamingChunkSize;
  final int streamingRowThreshold;

  int get maxPayloadBytes => maxCompressedPayloadBytes;

  TransportLimits negotiateWith(TransportLimits other) {
    return TransportLimits(
      maxCompressedPayloadBytes: maxCompressedPayloadBytes < other.maxCompressedPayloadBytes
          ? maxCompressedPayloadBytes
          : other.maxCompressedPayloadBytes,
      maxDecodedPayloadBytes: maxDecodedPayloadBytes < other.maxDecodedPayloadBytes
          ? maxDecodedPayloadBytes
          : other.maxDecodedPayloadBytes,
      maxRows: maxRows < other.maxRows ? maxRows : other.maxRows,
      maxBatchSize: maxBatchSize < other.maxBatchSize ? maxBatchSize : other.maxBatchSize,
      maxConcurrentStreams: maxConcurrentStreams < other.maxConcurrentStreams
          ? maxConcurrentStreams
          : other.maxConcurrentStreams,
      streamingChunkSize: streamingChunkSize < other.streamingChunkSize ? streamingChunkSize : other.streamingChunkSize,
      streamingRowThreshold: streamingRowThreshold < other.streamingRowThreshold
          ? streamingRowThreshold
          : other.streamingRowThreshold,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'max_payload_bytes': maxCompressedPayloadBytes,
      'max_compressed_payload_bytes': maxCompressedPayloadBytes,
      'max_decoded_payload_bytes': maxDecodedPayloadBytes,
      'max_rows': maxRows,
      'max_batch_size': maxBatchSize,
      'max_concurrent_streams': maxConcurrentStreams,
      'streaming_chunk_size': streamingChunkSize,
      'streaming_row_threshold': streamingRowThreshold,
    };
  }
}
