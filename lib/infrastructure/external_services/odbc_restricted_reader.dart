import 'package:odbc_fast/odbc_fast.dart' as odbc;
import 'package:plug_agente/domain/errors/failures.dart';
import 'package:plug_agente/domain/validation/restricted_read.dart';

/// Verify the live account and its permissions on this exact local table.
/// Never use writes as probes, including when connected to a replica.
final class OdbcRestrictedReader {
  const OdbcRestrictedReader(this.service, this.id, this.remaining);
  final odbc.OdbcService service;
  final String id;
  final Duration Function() remaining;

  // SQL Anywhere names the table key stable_id in SYSTABLEPERM and
  // table_id in SYSCOLPERM. Bound the ODBC result width for DB_PROPERTY
  // only after checking the original length. prove() still checks the value.
  static const anywhere = '''
SELECT CURRENT USER, CAST(DB_PROPERTY('ReadOnly') AS VARCHAR(16)), CAST(t.table_id AS VARCHAR(32))
FROM SYS.SYSTAB t JOIN SYS.SYSUSER u ON u.user_id=t.creator
WHERE u.user_name=:owner AND t.table_name=:resource
AND t.table_type_str='BASE' AND t.server_type=1 AND u.user_name<>CURRENT USER
AND CONNECTION_PROPERTY('quoted_identifier')='On'
AND LENGTH(DB_PROPERTY('ReadOnly')) IN (2,3)
AND NOT EXISTS (SELECT 1 FROM SYS.SYSTABCOL c WHERE c.table_id=t.table_id AND c.column_type<>'R')
AND EXISTS (SELECT 1 FROM SYS.SYSTABLEPERM p JOIN SYS.SYSUSER g ON g.user_id=p.grantee
            WHERE p.stable_id=t.table_id AND g.user_name=CURRENT USER AND p.selectauth='Y')
AND NOT EXISTS (SELECT 1 FROM SYS.SYSTABLEPERM p JOIN SYS.SYSUSER g ON g.user_id=p.grantee
  WHERE g.user_name IN (CURRENT USER,'PUBLIC','dbo','SYS') AND p.stable_id=t.table_id
  AND (p.insertauth<>'N' OR p.updateauth<>'N' OR p.deleteauth<>'N'
       OR p.alterauth<>'N' OR p.loadauth<>'N' OR p.truncateauth<>'N' OR p.selectauth='G'))
AND NOT EXISTS (SELECT 1 FROM SYS.SYSCOLPERM p JOIN SYS.SYSUSER g ON g.user_id=p.grantee
  WHERE g.user_name IN (CURRENT USER,'PUBLIC','dbo','SYS') AND p.table_id=t.table_id
  AND (p.privilege_type<>1 OR p.is_grantable<>'N'))''';

  static const roles = '''
SELECT r.role_name, r.parent_role_name, r.grant_type, r.role_level, COUNT(*) OVER ()
FROM dbo.sp_displayroles(CURRENT USER,'expand_down') AS r''';

  static const server = '''
SELECT USER_NAME(), CAST(DATABASEPROPERTYEX(DB_NAME(),'Updateability') AS varchar(16)),
       CONVERT(varchar(32),t.object_id)
FROM sys.tables t JOIN sys.schemas s ON s.schema_id=t.schema_id
WHERE s.name=:owner AND t.name=:resource AND t.is_ms_shipped=0
AND USER_NAME()=ORIGINAL_LOGIN() AND USER_NAME()=SUSER_SNAME()
AND IS_SRVROLEMEMBER('sysadmin')=0 AND IS_MEMBER('db_owner')=0
AND HAS_PERMS_BY_NAME(NULL,NULL,'CONTROL SERVER')=0
AND HAS_PERMS_BY_NAME(DB_NAME(),'DATABASE','CONTROL')=0
AND ISNULL(t.principal_id,s.principal_id)<>USER_ID()
AND NOT EXISTS(SELECT 1 FROM sys.columns c WHERE c.object_id=t.object_id AND c.is_computed=1)
AND HAS_PERMS_BY_NAME(QUOTENAME(s.name)+'.'+QUOTENAME(t.name),'OBJECT','SELECT')=1
AND NOT EXISTS(SELECT 1 FROM sys.fn_my_permissions(QUOTENAME(s.name)+'.'+QUOTENAME(t.name),'OBJECT')
               WHERE permission_name NOT IN ('SELECT','VIEW DEFINITION'))
AND NOT EXISTS(SELECT 1 FROM sys.fn_my_permissions(NULL,'DATABASE')
               WHERE permission_name IN ('INSERT','UPDATE','DELETE','ALTER','ALTER ANY SCHEMA','CONTROL','EXECUTE'))''';

  Future<odbc.QueryResult> _check(String sql, Map<String, dynamic> args) async {
    remaining();
    final result = (await service.executeQueryNamed(id, sql, args)).getOrThrow();
    remaining();
    if (result.rowCount != result.rows.length ||
        result.additionalResults.isNotEmpty ||
        result.outputParamValues.isNotEmpty ||
        result.refCursorResults.isNotEmpty) {
      _deny();
    }
    return result;
  }

  static Never _deny() => throw ValidationFailure('Restricted reader permissions were not confirmed.');

  Future<void> _roles() async {
    final result = await _check(roles, const {});
    if (result.columns.length != 5 || result.rowCount < 1 || result.rowCount > 3) _deny();
    final seen = <String>{};
    for (final row in result.rows) {
      if (row.length != 5 ||
          row[0] is! String ||
          row[2] is! String ||
          (row[2] as String).trim() != 'NO ADMIN' ||
          row[4] != result.rowCount) {
        _deny();
      }
      final role = (row[0] as String).trim();
      if (!seen.add(role)) _deny();
      if (role == 'PUBLIC' && row[1] == null && row[3] == 1) continue;
      if ((role == 'dbo' || role == 'SYS') &&
          row[1] is String &&
          (row[1] as String).trim() == 'PUBLIC' &&
          row[3] == 2) {
        continue;
      }
      _deny();
    }
    if (!seen.contains('PUBLIC')) _deny();
  }

  Future<(String, String)> prove(String dialect, String user, RestrictedRead plan) async {
    final sybase = dialect == 'sybase';
    if (sybase) await _roles();
    final result = await _check(sybase ? anywhere : server, {'owner': plan.owner, 'resource': plan.table});
    if (result.columns.length != 3 || result.rowCount != 1) _deny();
    final row = result.rows.single;
    if (row.length != 3 ||
        row[0] != user ||
        row[1] is! String ||
        row[2] is! String ||
        !RegExp(r'^[1-9][0-9]*$').hasMatch(row[2] as String) ||
        !(sybase ? const {'On', 'Off'} : const {'READ_ONLY', 'READ_WRITE'}).contains(row[1])) {
      _deny();
    }
    return (row[1] as String, row[2] as String);
  }
}
