import 'package:plug_agente/core/constants/rpc_batch_constants.dart';
import 'package:plug_agente/core/constants/rpc_batch_negotiation.dart';
import 'package:plug_agente/domain/actions/action_io.dart';
import 'package:plug_agente/domain/protocol/action_io_capability.dart';
import 'package:plug_agente/domain/protocol/protocol_capabilities.dart';
import 'package:plug_agente/domain/protocol/sql_operation_capability.dart';
import 'package:plug_agente/domain/protocol/transport_extension_negotiation.dart';
import 'package:plug_agente/domain/repositories/i_protocol_negotiator.dart';

/// Service for negotiating protocol configuration between client and server.
class ProtocolNegotiator implements IProtocolNegotiator {
  /// Negotiates protocol configuration based on agent and server capabilities.
  ///
  /// Returns the best mutually supported configuration.
  @override
  ProtocolConfig negotiate({
    required ProtocolCapabilities agentCapabilities,
    required ProtocolCapabilities serverCapabilities,
    bool preferJsonRpcV2 = true,
  }) {
    final commonProtocols = agentCapabilities.protocols.where(serverCapabilities.protocols.contains).toList();
    if (commonProtocols.isEmpty) {
      throw StateError(
        'No common protocols between agent (${agentCapabilities.protocols}) '
        'and server (${serverCapabilities.protocols})',
      );
    }
    final selectedProtocol =
        preferJsonRpcV2 && commonProtocols.contains('jsonrpc-v2') && agentCapabilities.supportsJsonRpcV2
        ? 'jsonrpc-v2'
        : commonProtocols.first;

    // 2. Select encoding (prefer json for compatibility)
    final commonEncodings = agentCapabilities.encodings.where(serverCapabilities.encodings.contains).toList();

    final selectedEncoding = commonEncodings.contains('json')
        ? 'json'
        : (commonEncodings.isNotEmpty ? commonEncodings.first : 'json');

    // 3. Select compression (prefer gzip if both support it)
    final commonCompressions = agentCapabilities.compressions.where(serverCapabilities.compressions.contains).toList();

    final selectedCompression = commonCompressions.contains('gzip')
        ? 'gzip'
        : (commonCompressions.isNotEmpty ? commonCompressions.first : 'none');

    final effectiveLimits = agentCapabilities.limits.negotiateWith(
      serverCapabilities.limits,
    );
    final negotiatedExtensions = _negotiateExtensions(
      agentCapabilities.extensions,
      serverCapabilities.extensions,
    );
    final agentActions = agentCapabilities.extensions['agentActions'];
    final serverActions = serverCapabilities.extensions['agentActions'];
    if (agentActions is Map &&
        serverActions is Map &&
        agentActions['enabled'] == true &&
        serverActions['enabled'] == true &&
        agentActions['version'] is int &&
        serverActions['version'] is int &&
        agentActions['version'] == 1 &&
        serverActions['version'] == 1 &&
        selectedProtocol == 'jsonrpc-v2' &&
        selectedEncoding == 'json' &&
        negotiatedExtensions['binaryPayload'] == true &&
        negotiatedExtensions['transportFrame'] == 'payload-frame/1.0' &&
        effectiveLimits.maxDecodedPayloadBytes >= ActionIoLimits.jsonBytes &&
        effectiveLimits.maxCompressedPayloadBytes >= ActionIoLimits.jsonBytes) {
      final io = ActionIoCapability.negotiate(agentActions['io'], serverActions['io']);
      if (io != null) {
        negotiatedExtensions['agentActions'] = {
          'io': io,
          if (agentActions['catalogVersion'] == 1 && serverActions['catalogVersion'] == 1) 'catalogVersion': 1,
          if (agentActions['deadlineClock'] == 1 && serverActions['deadlineClock'] == 1) 'deadlineClock': 1,
        };
      }
    }
    final compressionThreshold = _negotiateCompressionThreshold(
      agentCapabilities.extensions,
      serverCapabilities.extensions,
    );
    final maxInflationRatio = _negotiateMaxInflationRatio(
      agentCapabilities.extensions,
      serverCapabilities.extensions,
    );
    final signatureAlgorithms = _intersectStringLists(
      agentCapabilities.extensions['signatureAlgorithms'],
      serverCapabilities.extensions['signatureAlgorithms'],
    );
    final signatureRequired = _negotiateSignatureRequired(
      agentCapabilities.extensions,
      serverCapabilities.extensions,
      signatureAlgorithms,
    );

    return ProtocolConfig(
      protocol: selectedProtocol,
      encoding: selectedEncoding,
      compression: selectedCompression,
      compressionThreshold: compressionThreshold,
      maxInflationRatio: maxInflationRatio,
      signatureRequired: signatureRequired,
      signatureAlgorithms: signatureAlgorithms,
      effectiveLimits: effectiveLimits,
      negotiatedExtensions: negotiatedExtensions,
    );
  }

  /// Validates if a protocol configuration is supported by the agent.
  bool isSupported(
    ProtocolConfig config,
    ProtocolCapabilities agentCapabilities,
  ) {
    return agentCapabilities.supportsProtocol(config.protocol) &&
        agentCapabilities.supportsEncoding(config.encoding) &&
        agentCapabilities.supportsCompression(config.compression);
  }

  /// Creates a fallback configuration using the current v2 contract.
  ProtocolConfig createFallbackConfig() {
    return const ProtocolConfig(
      protocol: 'jsonrpc-v2',
      encoding: 'json',
      compression: 'none',
      signatureAlgorithms: ['hmac-sha256'],
      negotiatedExtensions: {
        'binaryPayload': true,
        'transportFrame': 'payload-frame/1.0',
        'compressionThreshold': 4096,
        'maxInflationRatio': 10,
        'signatureRequired': false,
        'signatureScope': 'transport-frame',
        'signatureAlgorithms': ['hmac-sha256'],
      },
    );
  }

  Map<String, dynamic> _negotiateExtensions(
    Map<String, dynamic> agentExtensions,
    Map<String, dynamic> serverExtensions,
  ) {
    final negotiated = <String, dynamic>{};

    final orderedBatchResponses =
        (agentExtensions['orderedBatchResponses'] as bool? ?? false) &&
        (serverExtensions['orderedBatchResponses'] as bool? ?? false);
    if (orderedBatchResponses) {
      negotiated['orderedBatchResponses'] = true;
    }

    final notificationNullIdCompatibility =
        (agentExtensions['notificationNullIdCompatibility'] as bool? ?? false) &&
        (serverExtensions['notificationNullIdCompatibility'] as bool? ?? false);
    if (notificationNullIdCompatibility) {
      negotiated['notificationNullIdCompatibility'] = true;
    }

    final protocolReadyAck =
        (agentExtensions['protocolReadyAck'] as bool? ?? false) &&
        (serverExtensions['protocolReadyAck'] as bool? ?? false);
    if (protocolReadyAck) {
      negotiated['protocolReadyAck'] = true;
    }

    final streamingResults =
        (agentExtensions['streamingResults'] as bool? ?? false) &&
        (serverExtensions['streamingResults'] as bool? ?? false);
    negotiated['streamingResults'] = streamingResults;

    final binaryPayload =
        (agentExtensions['binaryPayload'] as bool? ?? false) && (serverExtensions['binaryPayload'] as bool? ?? false);
    if (binaryPayload) {
      negotiated['binaryPayload'] = true;
    }

    final transportFrame = agentExtensions['transportFrame'];
    if (transportFrame != null && transportFrame == serverExtensions['transportFrame']) {
      negotiated['transportFrame'] = transportFrame;
    }

    final compressionThreshold = _negotiateCompressionThreshold(
      agentExtensions,
      serverExtensions,
    );
    negotiated['compressionThreshold'] = compressionThreshold;

    final maxInflationRatio = _negotiateMaxInflationRatio(
      agentExtensions,
      serverExtensions,
    );
    negotiated['maxInflationRatio'] = maxInflationRatio;

    final signatureAlgorithms = _intersectStringLists(
      agentExtensions['signatureAlgorithms'],
      serverExtensions['signatureAlgorithms'],
    );
    if (signatureAlgorithms.isNotEmpty) {
      negotiated['signatureAlgorithms'] = signatureAlgorithms;
    }

    final signatureScope = agentExtensions['signatureScope'];
    if (signatureScope != null && signatureScope == serverExtensions['signatureScope']) {
      negotiated['signatureScope'] = signatureScope;
    }

    final signatureRequired = _negotiateSignatureRequired(
      agentExtensions,
      serverExtensions,
      signatureAlgorithms,
    );
    negotiated['signatureRequired'] = signatureRequired;

    final paginationModes = _intersectStringLists(
      agentExtensions['paginationModes'],
      serverExtensions['paginationModes'],
    );
    if (paginationModes.isNotEmpty) {
      negotiated['paginationModes'] = paginationModes;
    }

    final traceContext = _intersectStringLists(
      agentExtensions['traceContext'],
      serverExtensions['traceContext'],
    );
    if (traceContext.isNotEmpty) {
      negotiated['traceContext'] = traceContext;
    }

    final errorFormat = agentExtensions['errorFormat'];
    if (errorFormat != null && errorFormat == serverExtensions['errorFormat']) {
      negotiated['errorFormat'] = errorFormat;
    }

    final plugProfile = agentExtensions['plugProfile'];
    if (plugProfile != null && plugProfile == serverExtensions['plugProfile']) {
      negotiated['plugProfile'] = plugProfile;
    }

    final parallelBatchDispatch = _negotiateParallelBatchDispatch(
      agentExtensions,
      serverExtensions,
    );
    if (parallelBatchDispatch != null) {
      negotiated['parallelBatchDispatch'] = parallelBatchDispatch;
    }

    // Backpressure window hints: pick the minimum of agent and server values so
    // both sides agree on a safe upper bound. Recommended is also clamped by
    // the negotiated max so the recommended value never exceeds the cap.
    final maxStreamPullWindowSize = _negotiateMinPositiveInt(
      agentExtensions['maxStreamPullWindowSize'],
      serverExtensions['maxStreamPullWindowSize'],
    );
    if (maxStreamPullWindowSize != null) {
      negotiated['maxStreamPullWindowSize'] = maxStreamPullWindowSize;
    }
    final recommendedRaw = _negotiateMinPositiveInt(
      agentExtensions['recommendedStreamPullWindowSize'],
      serverExtensions['recommendedStreamPullWindowSize'],
    );
    if (recommendedRaw != null) {
      final clamped = maxStreamPullWindowSize != null && recommendedRaw > maxStreamPullWindowSize
          ? maxStreamPullWindowSize
          : recommendedRaw;
      negotiated['recommendedStreamPullWindowSize'] = clamped;
    }

    final clientRequestIdEcho = agentExtensions[TransportExtensionNegotiation.clientRequestIdEcho];
    if (clientRequestIdEcho != null &&
        clientRequestIdEcho == serverExtensions[TransportExtensionNegotiation.clientRequestIdEcho]) {
      negotiated[TransportExtensionNegotiation.clientRequestIdEcho] = clientRequestIdEcho;
    }

    final agentPhaseTimings = agentExtensions[TransportExtensionNegotiation.agentPhaseTimings];
    if (agentPhaseTimings != null &&
        agentPhaseTimings == serverExtensions[TransportExtensionNegotiation.agentPhaseTimings]) {
      negotiated[TransportExtensionNegotiation.agentPhaseTimings] = agentPhaseTimings;
    }

    final healthPiggyback = _negotiateHealthPiggyback(
      agentExtensions[TransportExtensionNegotiation.healthPiggyback],
      serverExtensions[TransportExtensionNegotiation.healthPiggyback],
    );
    if (healthPiggyback != null) {
      negotiated[TransportExtensionNegotiation.healthPiggyback] = healthPiggyback;
    }

    for (final extension in [
      'sqlReadOnly',
      'sqlGuardedPagination',
      'sqlDescribeQuery',
      'sqlDescribeQueryParams',
      'sourceDiscovery',
      'sourceIdentity',
      'sourceSchema',
      'sourceConstraints',
      'actionDefinitionGuard',
    ]) {
      if (agentExtensions[extension] is int &&
          serverExtensions[extension] is int &&
          agentExtensions[extension] == 1 &&
          serverExtensions[extension] == 1) {
        negotiated[extension] = 1;
      }
    }
    final sqlOperations = SqlOperationCapability.negotiate(
      agentExtensions[SqlOperationCapability.key],
      serverExtensions[SqlOperationCapability.key],
    );
    if (sqlOperations != null) negotiated[SqlOperationCapability.key] = sqlOperations;
    return negotiated;
  }

  Map<String, dynamic>? _negotiateHealthPiggyback(
    Object? agentRaw,
    Object? serverRaw,
  ) {
    if (agentRaw is! Map || serverRaw is! Map) {
      return null;
    }
    final agentMap = Map<String, dynamic>.from(agentRaw);
    final serverMap = Map<String, dynamic>.from(serverRaw);
    final intervalRequests =
        _negotiateMinPositiveInt(
          agentMap['intervalRequests'],
          serverMap['intervalRequests'],
        ) ??
        TransportExtensionNegotiation.defaultHealthPiggybackIntervalRequests;
    final freshnessThresholdMs =
        _negotiateMinPositiveInt(
          agentMap['freshnessThresholdMs'],
          serverMap['freshnessThresholdMs'],
        ) ??
        TransportExtensionNegotiation.defaultHealthPiggybackFreshnessThresholdMs;
    return <String, dynamic>{
      'intervalRequests': intervalRequests,
      'freshnessThresholdMs': freshnessThresholdMs,
    };
  }

  Map<String, dynamic>? _negotiateParallelBatchDispatch(
    Map<String, dynamic> agentExtensions,
    Map<String, dynamic> serverExtensions,
  ) {
    final agentRaw = agentExtensions['parallelBatchDispatch'];
    final serverRaw = serverExtensions['parallelBatchDispatch'];
    if (agentRaw == true && serverRaw == true) {
      return ParallelBatchDispatchNegotiation.agentAdvertisement(enabled: true);
    }
    if (agentRaw is! Map<String, dynamic> || serverRaw is! Map<String, dynamic>) {
      return null;
    }

    final agentEnabled = agentRaw['enabled'] as bool? ?? false;
    final serverEnabled = serverRaw['enabled'] as bool? ?? false;
    if (!agentEnabled || !serverEnabled) {
      return null;
    }

    final maxConcurrency =
        _negotiateMinPositiveInt(
          agentRaw['maxConcurrency'],
          serverRaw['maxConcurrency'],
        ) ??
        RpcBatchConstants.maxParallelJsonRpcBatchDispatchConcurrency;
    final mixedReadOnlyMethods =
        (agentRaw['mixedReadOnlyMethods'] as bool? ?? false) && (serverRaw['mixedReadOnlyMethods'] as bool? ?? false);
    final selectOnlySqlExecute =
        (agentRaw['selectOnlySqlExecute'] as bool? ?? false) && (serverRaw['selectOnlySqlExecute'] as bool? ?? false);

    return ParallelBatchDispatchNegotiation.agentAdvertisement(
      enabled: true,
      maxConcurrency: maxConcurrency,
      mixedReadOnlyMethods: mixedReadOnlyMethods,
      selectOnlySqlExecute: selectOnlySqlExecute,
    );
  }

  int? _negotiateMinPositiveInt(dynamic agentValue, dynamic serverValue) {
    final agentInt = agentValue is int && agentValue > 0 ? agentValue : null;
    final serverInt = serverValue is int && serverValue > 0 ? serverValue : null;
    if (agentInt == null && serverInt == null) return null;
    if (agentInt == null) return serverInt;
    if (serverInt == null) return agentInt;
    return agentInt < serverInt ? agentInt : serverInt;
  }

  int _negotiateCompressionThreshold(
    Map<String, dynamic> agentExtensions,
    Map<String, dynamic> serverExtensions,
  ) {
    final agentValue = agentExtensions['compressionThreshold'];
    final serverValue = serverExtensions['compressionThreshold'];
    final agentThreshold = agentValue is int && agentValue > 0 ? agentValue : 4096;
    final serverThreshold = serverValue is int && serverValue > 0 ? serverValue : 4096;
    return agentThreshold < serverThreshold ? agentThreshold : serverThreshold;
  }

  double _negotiateMaxInflationRatio(
    Map<String, dynamic> agentExtensions,
    Map<String, dynamic> serverExtensions,
  ) {
    final agentValue = agentExtensions['maxInflationRatio'];
    final serverValue = serverExtensions['maxInflationRatio'];
    final agentRatio = agentValue is num && agentValue >= 1 ? agentValue.toDouble() : 10;
    final serverRatio = serverValue is num && serverValue >= 1 ? serverValue.toDouble() : 10;
    return (agentRatio < serverRatio ? agentRatio : serverRatio).toDouble();
  }

  bool _negotiateSignatureRequired(
    Map<String, dynamic> agentExtensions,
    Map<String, dynamic> serverExtensions,
    List<String> signatureAlgorithms,
  ) {
    final required =
        (agentExtensions['signatureRequired'] as bool? ?? false) ||
        (serverExtensions['signatureRequired'] as bool? ?? false);
    if (!required) {
      return false;
    }
    return signatureAlgorithms.isNotEmpty;
  }

  List<String> _intersectStringLists(dynamic a, dynamic b) {
    if (a is! List<dynamic> || b is! List<dynamic>) {
      return const [];
    }

    final left = a.whereType<String>().toSet();
    final right = b.whereType<String>().toSet();
    return left.intersection(right).toList()..sort();
  }
}
