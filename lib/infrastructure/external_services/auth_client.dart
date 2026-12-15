import 'dart:developer' as developer;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:plug_agente/core/constants/app_constants.dart';
import 'package:plug_agente/core/utils/url_utils.dart';
import 'package:plug_agente/domain/entities/auth_token.dart';
import 'package:plug_agente/domain/errors/failures.dart' as domain;
import 'package:plug_agente/domain/repositories/i_auth_client.dart';
import 'package:plug_agente/domain/value_objects/auth_credentials.dart';
import 'package:plug_agente/infrastructure/errors/failure_converter.dart';
import 'package:plug_agente/infrastructure/stores/installation_credential_store.dart';
import 'package:result_dart/result_dart.dart';

class AuthClient implements IAuthClient {
  AuthClient(this._dio, {InstallationCredentialStore? installations}) : _installations = installations;
  final InstallationCredentialStore? _installations;
  final Dio _dio;

  @override
  Future<Result<AuthToken>> login(
    String serverUrl,
    AuthCredentials credentials,
  ) async {
    final stored = await _installations?.read(serverUrl, credentials.agentId);
    if (stored != null && stored.isError()) return Failure(stored.exceptionOrNull()!);
    final installation = stored?.getOrThrow().value;
    if (installation != null) return loginWithInstallation(serverUrl, credentials, installation);
    final proof = await _installations?.provisionalSecret(serverUrl, credentials.agentId, create: true);
    if (proof != null && proof.isError()) {
      developer.log(
        'Provisional proof unavailable. Automatic cleanup disabled for this login.',
        name: 'auth_client',
        level: 900,
      );
    }
    return _login(serverUrl, credentials, provisionalSecret: proof?.getOrNull()?.secret);
  }

  Future<Result<AuthToken>> loginWithInstallation(
    String serverUrl,
    AuthCredentials credentials,
    InstallationCredential installation,
  ) => _login(serverUrl, credentials, installation: installation);

  Future<Result<AuthToken>> _login(
    String serverUrl,
    AuthCredentials credentials, {
    InstallationCredential? installation,
    String? provisionalSecret,
  }) async {
    final hasProof = installation != null || provisionalSecret != null;
    DioException? lastFallbackError;
    try {
      final endpointAttempts = [
        (
          path: AppConstants.authAgentLoginPath,
          payload: <String, dynamic>{
            'username': credentials.username,
            'password': credentials.password,
            'agentId': credentials.agentId,
            ...?installation?.loginFields,
            'provisionalSecret': ?provisionalSecret,
          },
        ),
        (
          path: AppConstants.authAgentLoginCompatPath,
          payload: <String, dynamic>{
            'username': credentials.username,
            'password': credentials.password,
            'agentId': credentials.agentId,
          },
        ),
        (
          path: AppConstants.authLoginPath,
          payload: <String, dynamic>{
            'username': credentials.username,
            'password': credentials.password,
          },
        ),
      ];

      for (final attempt in endpointAttempts) {
        final url = joinServerUrlAndPath(
          hubHttpBaseUrl(serverUrl),
          attempt.path,
        );
        if (kDebugMode) {
          developer.log(
            'AuthClient: Attempting login to $url',
            name: 'auth_client',
          );
        }
        try {
          final response = await _dio.post<Map<String, dynamic>>(
            url,
            data: attempt.payload,
            options: hasProof ? Options(followRedirects: false) : null,
          );

          if (kDebugMode) {
            developer.log(
              'AuthClient: Response status: ${response.statusCode}',
              name: 'auth_client',
            );
          }

          if (response.statusCode == AppConstants.httpStatusOk) {
            final data = response.data ?? const <String, dynamic>{};
            final parsed = _parseAuthToken(
              data,
              fallbackErrorMessage: 'Login failed',
            );
            if (parsed.isSuccess()) {
              return parsed;
            }
            return Failure(parsed.exceptionOrNull()! as domain.Failure);
          }

          return Failure(_mapHttpStatusToFailure(response.statusCode));
        } on DioException catch (e) {
          if (installation == null && _shouldTryNextEndpoint(e)) {
            lastFallbackError = e;
            continue;
          }
          rethrow;
        }
      }

      if (lastFallbackError != null) {
        throw lastFallbackError;
      }

      return Failure(domain.ValidationFailure('Login failed'));
    } on DioException catch (e, stackTrace) {
      if (provisionalSecret != null) {
        if (e.response?.statusCode == AppConstants.httpStatusUnauthorized) {
          return Failure(domain.ValidationFailure('Invalid credentials'));
        }
        // Keep normal retry classification without retaining credentials in
        // the request, response, error message or nested cause.
        final request = RequestOptions(path: AppConstants.authAgentLoginPath);
        final sanitized = DioException(
          requestOptions: request,
          type: e.type,
          response: e.response == null
              ? null
              : Response<void>(requestOptions: request, statusCode: e.response?.statusCode),
        );
        return Failure(FailureConverter.convert(sanitized, stackTrace, operation: 'login'));
      }
      if (installation != null) {
        return Failure(
          domain.ServerFailure.withContext(
            message: 'Installation login failed',
            context: {
              'statusCode': ?e.response?.statusCode,
              'operation': 'agentLogin',
              'errorType': e.type.name,
            },
          ),
        );
      }
      developer.log(
        'AuthClient: DioException',
        name: 'auth_client',
        level: 900,
        error: e,
        stackTrace: stackTrace,
      );
      if (e.response?.statusCode == AppConstants.httpStatusUnauthorized) {
        final data = _readResponseMap(e.response?.data);
        return Failure(
          domain.ValidationFailure(
            _readErrorMessage(data, fallback: 'Invalid credentials'),
          ),
        );
      }
      return Failure(
        FailureConverter.convert(
          e,
          stackTrace,
          operation: 'login',
          additionalContext: {'exceptionType': e.type.toString()},
        ),
      );
    } on Exception catch (e, stackTrace) {
      if (hasProof) {
        return Failure(
          domain.ServerFailure.withContext(
            message: 'Installation login failed',
            context: {'errorType': e.runtimeType.toString()},
          ),
        );
      }
      developer.log(
        'AuthClient: Unexpected error',
        name: 'auth_client',
        level: 900,
        error: e,
        stackTrace: stackTrace,
      );
      return Failure(
        FailureConverter.convert(
          e,
          stackTrace,
          operation: 'login',
        ),
      );
    }
  }

  @override
  Future<Result<AuthToken>> refreshToken(
    String serverUrl,
    String refreshToken,
  ) async {
    DioException? lastFallbackError;
    try {
      final endpointAttempts = [
        AppConstants.authRefreshPath,
        AppConstants.authRefreshCompatPath,
      ];

      for (final endpoint in endpointAttempts) {
        final url = joinServerUrlAndPath(hubHttpBaseUrl(serverUrl), endpoint);
        try {
          final response = await _dio.post<Map<String, dynamic>>(
            url,
            data: {'refreshToken': refreshToken},
          );

          if (response.statusCode == AppConstants.httpStatusOk) {
            final data = response.data ?? const <String, dynamic>{};
            final parsed = _parseAuthToken(
              data,
              fallbackErrorMessage: 'Refresh failed',
            );
            if (parsed.isSuccess()) {
              return parsed;
            }
            return Failure(parsed.exceptionOrNull()! as domain.Failure);
          }

          return Failure(_mapHttpStatusToFailure(response.statusCode));
        } on DioException catch (e) {
          if (_shouldTryNextEndpoint(e)) {
            lastFallbackError = e;
            continue;
          }
          rethrow;
        }
      }

      if (lastFallbackError != null) {
        throw lastFallbackError;
      }

      return Failure(domain.ValidationFailure('Refresh failed'));
    } on DioException catch (e, stackTrace) {
      if (e.response?.statusCode == AppConstants.httpStatusUnauthorized) {
        final data = _readResponseMap(e.response?.data);
        return Failure(
          domain.ValidationFailure(
            _readErrorMessage(
              data,
              fallback: 'Refresh token expired or revoked',
            ),
          ),
        );
      }
      return Failure(
        FailureConverter.convert(
          e,
          stackTrace,
          operation: 'refreshToken',
          additionalContext: {
            'serverUrl': serverUrl,
            'exceptionType': e.type.toString(),
          },
        ),
      );
    } on Exception catch (e, stackTrace) {
      return Failure(
        FailureConverter.convert(
          e,
          stackTrace,
          operation: 'refreshToken',
          additionalContext: {'serverUrl': serverUrl},
        ),
      );
    }
  }

  domain.Failure _mapHttpStatusToFailure(int? statusCode) {
    final code = statusCode ?? 0;
    if (code == AppConstants.httpStatusNotFound) {
      return domain.NotFoundFailure('Auth endpoint not found ($code)');
    }
    if (code == AppConstants.httpStatusTooManyRequests) {
      return domain.ServerFailure.withContext(
        message: 'Too many requests',
        context: {'statusCode': code},
      );
    }
    return domain.ServerFailure.withContext(
      message: 'Server error',
      context: {'statusCode': code},
    );
  }

  bool _shouldTryNextEndpoint(DioException error) {
    final statusCode = error.response?.statusCode;
    return statusCode == 404 || statusCode == 405;
  }

  Result<AuthToken> _parseAuthToken(
    Map<String, dynamic> data, {
    required String fallbackErrorMessage,
  }) {
    final accessToken = _readString(data, 'accessToken') ?? _readString(data, 'token');
    final refreshToken = _readString(data, 'refreshToken');

    if (accessToken != null &&
        accessToken.trim().isNotEmpty &&
        refreshToken != null &&
        refreshToken.trim().isNotEmpty) {
      return Success(
        AuthToken(
          token: accessToken,
          refreshToken: refreshToken,
        ),
      );
    }

    return Failure(
      domain.ValidationFailure(
        _readErrorMessage(data, fallback: fallbackErrorMessage),
      ),
    );
  }

  String? _readString(Map<String, dynamic> data, String key) {
    final value = data[key];
    return value is String ? value : null;
  }

  String _readErrorMessage(
    Map<String, dynamic>? data, {
    required String fallback,
  }) {
    if (data == null) {
      return fallback;
    }

    return _stringFromPayload(data['error']) ?? _stringFromPayload(data['message']) ?? fallback;
  }

  Map<String, dynamic>? _readResponseMap(Object? value) {
    if (value is Map<String, dynamic>) {
      return value;
    }
    if (value is Map) {
      return {
        for (final entry in value.entries)
          if (entry.key is String) entry.key as String: entry.value,
      };
    }
    return null;
  }

  String? _stringFromPayload(Object? value) {
    if (value is String) {
      final trimmed = value.trim();
      return trimmed.isEmpty ? null : trimmed;
    }
    if (value is Map<String, dynamic>) {
      return _stringFromPayload(value['message']) ??
          _stringFromPayload(value['error']) ??
          _stringFromPayload(value['detail']) ??
          _stringFromPayload(value['reason']);
    }
    if (value is Map) {
      return _stringFromPayload(value['message']) ??
          _stringFromPayload(value['error']) ??
          _stringFromPayload(value['detail']) ??
          _stringFromPayload(value['reason']);
    }
    return null;
  }
}
