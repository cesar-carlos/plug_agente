# Windows vault process coordination

## Locking and atomic writes

Use the [pinned local Windows backend](../../../third_party/flutter_secure_storage_windows/README.md)
of `flutter_secure_storage`. Never patch the global Pub cache.
All map operations share a support-directory file lock, bounded contention
wait and flushed atomic ciphertext replacement. Refuse unreadable or invalid
encrypted data without deleting it. Never remove a lock path while another
process may own it or promote orphan `.next` files. Each key operation remains
separate. Stop every vault user before coordinated upgrade because older
binaries ignore this lock.

Run the MCP vault-concurrency checks only with private DPAPI fixtures.
Exclude operational vaults, configured credentials and production release.

## Migration and update probation

Use versioned machine DPAPI with a private file DACL for the owning SID
and SYSTEM at native creation time. Validate ownership, links and reparse
points before use. Never expose machine ciphertext with inherited permissions.

Migrate only readable user-DPAPI maps. Keep the original ciphertext and
verify the entire replacement before atomic publication. Never restore stale
backups silently. Older binaries cannot read the new format.

During update probation only read the vault. Defer migration and vault
markers to normal startup after confirmation to preserve rollback. Coordinated
upgrade, rollback and real password-reset acceptance remain required before
release.
