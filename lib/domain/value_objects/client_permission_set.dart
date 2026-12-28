// ignore_for_file: avoid_equals_and_hash_code_on_mutable_classes
// Reason: Immutable value object compares by value for equality.

class ClientPermissionSet {
  const ClientPermissionSet({
    required this.canRead,
    required this.canUpdate,
    required this.canDelete,
    bool? canInsert,
    this.canDdl = false,
  }) : canInsert = canInsert ?? canUpdate;

  factory ClientPermissionSet.fromJson(Map<String, dynamic> json) {
    for (final field in ['read', 'insert', 'update', 'delete', 'ddl']) {
      if (json.containsKey(field) && json[field] is! bool) {
        throw const FormatException('Invalid token permission');
      }
    }
    return ClientPermissionSet(
      canRead: json['read'] as bool? ?? false,
      canInsert: json['insert'] as bool?,
      canUpdate: json['update'] as bool? ?? false,
      canDelete: json['delete'] as bool? ?? false,
      canDdl: json['ddl'] as bool? ?? false,
    );
  }

  static const none = ClientPermissionSet(
    canRead: false,
    canUpdate: false,
    canDelete: false,
  );

  static const legacyScopedAccess = ClientPermissionSet(
    canRead: true,
    canUpdate: true,
    canDelete: true,
  );

  static const fullAccess = ClientPermissionSet(
    canRead: true,
    canUpdate: true,
    canDelete: true,
    canDdl: true,
  );

  final bool canRead;

  /// Profiles predating separate grants authorized inserts through update.
  final bool canInsert;
  final bool canUpdate;
  final bool canDelete;
  final bool canDdl;

  bool get hasAnyPermission => canRead || canInsert || canUpdate || canDelete || canDdl;

  bool get isFullAccess => canRead && canInsert && canUpdate && canDelete && canDdl;

  bool allows(SqlOperation operation) {
    return switch (operation) {
      SqlOperation.read => canRead,
      SqlOperation.insert => canInsert,
      SqlOperation.update => canUpdate,
      SqlOperation.delete => canDelete,
      SqlOperation.ddl => canDdl,
    };
  }

  ClientPermissionSet copyWith({
    bool? canRead,
    bool? canInsert,
    bool? canUpdate,
    bool? canDelete,
    bool? canDdl,
  }) {
    return ClientPermissionSet(
      canRead: canRead ?? this.canRead,
      canInsert: canInsert ?? this.canInsert,
      canUpdate: canUpdate ?? this.canUpdate,
      canDelete: canDelete ?? this.canDelete,
      canDdl: canDdl ?? this.canDdl,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'read': canRead,
      if (canInsert != canUpdate) 'insert': canInsert,
      'update': canUpdate,
      'delete': canDelete,
      'ddl': canDdl,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is ClientPermissionSet &&
        other.canRead == canRead &&
        other.canInsert == canInsert &&
        other.canUpdate == canUpdate &&
        other.canDelete == canDelete &&
        other.canDdl == canDdl;
  }

  @override
  int get hashCode => Object.hash(canRead, canInsert, canUpdate, canDelete, canDdl);
}

enum SqlOperation {
  read,
  insert,
  update,
  delete,
  ddl,
}
