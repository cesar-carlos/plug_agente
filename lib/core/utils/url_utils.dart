final RegExp _trailingSlashes = RegExp(r'/+$');
const String _agentsNamespace = 'agents';
const String _consumersNamespace = 'consumers';

String normalizeServerUrl(String serverUrl) {
  final trimmedServerUrl = serverUrl.trim();
  if (trimmedServerUrl.isEmpty) {
    return trimmedServerUrl;
  }
  return trimmedServerUrl.replaceFirst(_trailingSlashes, '');
}

String joinServerUrlAndPath(String serverUrl, String path) {
  final normalizedServerUrl = normalizeServerUrl(serverUrl);
  final normalizedPath = path.startsWith('/') ? path : '/$path';
  return '$normalizedServerUrl$normalizedPath';
}

/// Maps a WebSocket scheme to its HTTP equivalent for use with HTTP clients.
///
/// `wss://` → `https://`, `ws://` → `http://`.
/// This ensures that hub URLs stored as WebSocket URLs are correctly handled
/// by Dio and other HTTP clients (e.g. AuthClient).
String _normalizeSchemeForHttp(String url) {
  if (url.startsWith('wss://')) {
    return 'https://${url.substring('wss://'.length)}';
  }
  if (url.startsWith('ws://')) {
    return 'http://${url.substring('ws://'.length)}';
  }
  return url;
}

String hubHttpBaseUrl(String serverUrl) {
  final normalizedServerUrl = _normalizeSchemeForHttp(normalizeServerUrl(serverUrl));
  if (normalizedServerUrl.isEmpty) {
    return normalizedServerUrl;
  }

  final parsedUri = Uri.tryParse(normalizedServerUrl);
  if (parsedUri == null || (!parsedUri.hasScheme && !normalizedServerUrl.startsWith('//'))) {
    final lowerUrl = normalizedServerUrl.toLowerCase();
    const agentsSuffix = '/$_agentsNamespace';
    const consumersSuffix = '/$_consumersNamespace';
    if (lowerUrl.endsWith(agentsSuffix)) {
      return normalizedServerUrl.substring(
        0,
        normalizedServerUrl.length - agentsSuffix.length,
      );
    }
    if (lowerUrl.endsWith(consumersSuffix)) {
      return normalizedServerUrl.substring(
        0,
        normalizedServerUrl.length - consumersSuffix.length,
      );
    }
    return normalizedServerUrl;
  }

  final pathSegments = parsedUri.pathSegments.where((segment) => segment.isNotEmpty).toList();
  if (pathSegments.isNotEmpty) {
    final lastSegment = pathSegments.last.toLowerCase();
    if (lastSegment == _agentsNamespace || lastSegment == _consumersNamespace) {
      pathSegments.removeLast();
      return parsedUri.replace(pathSegments: pathSegments).toString();
    }
  }

  return normalizedServerUrl;
}

/// Installation credentials may only travel over TLS or to a local test hub.
bool isInstallationCredentialUrl(String serverUrl) {
  final uri = Uri.tryParse(hubHttpBaseUrl(serverUrl));
  return uri != null &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty &&
      !uri.hasQuery &&
      !uri.hasFragment &&
      (uri.scheme == 'https' || uri.scheme == 'http' && const {'localhost', '127.0.0.1', '::1'}.contains(uri.host));
}

String ensureAgentsNamespaceUrl(String serverUrl) {
  final normalizedServerUrl = normalizeServerUrl(serverUrl);
  if (normalizedServerUrl.isEmpty) {
    return normalizedServerUrl;
  }

  final parsedUri = Uri.tryParse(normalizedServerUrl);
  if (parsedUri == null || (!parsedUri.hasScheme && !normalizedServerUrl.startsWith('//'))) {
    final lowerUrl = normalizedServerUrl.toLowerCase();
    if (lowerUrl.endsWith('/$_agentsNamespace')) {
      return normalizedServerUrl;
    }
    if (lowerUrl.endsWith('/$_consumersNamespace')) {
      return normalizedServerUrl.substring(0, normalizedServerUrl.length - _consumersNamespace.length) +
          _agentsNamespace;
    }
    return joinServerUrlAndPath(normalizedServerUrl, '/$_agentsNamespace');
  }

  final pathSegments = parsedUri.pathSegments.where((segment) => segment.isNotEmpty).toList();
  if (pathSegments.isNotEmpty && pathSegments.last.toLowerCase() == _agentsNamespace) {
    return normalizedServerUrl;
  }

  if (pathSegments.isNotEmpty && pathSegments.last.toLowerCase() == _consumersNamespace) {
    pathSegments[pathSegments.length - 1] = _agentsNamespace;
  } else {
    pathSegments.add(_agentsNamespace);
  }
  return parsedUri.replace(pathSegments: pathSegments).toString();
}
