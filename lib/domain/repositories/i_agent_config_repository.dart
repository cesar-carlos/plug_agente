import 'package:plug_agente/domain/entities/config.dart';
import 'package:result_dart/result_dart.dart';

abstract class IAgentConfigRepository {
  Future<Result<Config>> getById(String id);
  Future<Result<Config>> getByIdMetadata(String id);
  Future<Result<List<Config>>> getAll();
  Future<Result<List<Config>>> getAllMetadata();
  Future<Result<Config>> save(Config config);
  Future<Result<void>> saveProfileSnapshot(Config expected, Config next);
  Future<Result<void>> delete(String id);

  // Returns the current config. If no config exists, returns NotFoundFailure.
  // This avoids using nullable types which result_dart doesn't support.
  Future<Result<Config>> getCurrentConfig();
  Future<Result<Config>> getCurrentConfigMetadata();
}
