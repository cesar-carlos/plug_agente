# Windows secure-storage backend: local correction

Based on flutter_secure_storage_windows 4.2.2 (mogol/flutter_secure_storage).
The upstream LICENSE is retained. This is a modified local dependency, not an
upstream release; pubspec.yaml pins the application to this directory.

Changes are confined to the Dart Windows backend:
- All platform operations acquire an exclusive file lock in the same support
  directory before reading/modifying the encrypted map. Contention is bounded
  to ten seconds; only Windows sharing/lock violations are retried.
- DPAPI ciphertext is flushed to a uniquely named sibling file, then replaced
  with MoveFileExW REPLACE_EXISTING | WRITE_THROUGH. The current file is never
  truncated during a normal write. An orphan .next file is not loaded/promoted.
- Read, decrypt and JSON errors propagate without deleting the stored file or
  silently treating unreadable content as an empty vault.
- The filename and every map key/value are preserved. New ciphertext has a
  `PLUGVAULT2\n` prefix and uses machine DPAPI, independent of the interactive
  user's password. It remains bound to this Windows installation.
- Machine ciphertext is created with a protected DACL granting only its owning
  user SID and SYSTEM full access. Owner/DACL, hard links and reparse points are
  checked before use. Parent handles prevent directory replacement during an
  operation. Do not copy ciphertext to a location with broader permissions:
  machine DPAPI alone does not isolate users who obtain the ciphertext.
- A readable user-DPAPI map is migrated on first access under the existing lock.
  Update probation uses the local `readOnly` option: it validates/decrypts without
  migration, marker publication or backward-compatible writes. Save/clear are
  refused. Normal startup after confirmed update performs the migration; a
  failed probation can therefore return to a binary that reads the old format.
  Its exact ciphertext is retained as `.user-v1.bak` with private permissions.
  The backup is flushed and read back in a private candidate, then published
  atomically without replacement. Interrupted candidates are never promoted.
  The replacement is decrypted and compared before atomic publication. Failed
  decryption, conflicting backup, bad ACLs or interrupted replacement preserve
  evidence and fail closed. A missing/corrupt active vault never falls back to
  the backup. Clear writes an empty versioned vault instead of removing it.
- A private `.initialized` marker is published before the first active write and
  backfilled when opening an existing machine vault. Missing active ciphertext
  with this marker is a recovery failure, including after clear; it cannot
  authorize replacement keys. Invalid/inaccessible markers also fail closed.
  Interruption between marker publication and the first active publication
  requires explicit recovery. Preserve the marker with the vault in backups.
  Removal of both vault and initialization evidence cannot be detected by this
  local mechanism; it is not a substitute for an independent recovery backup.
- The marker distinguishes preparation from completed machine-vault publication.
  Completion is recorded atomically before a migration/write reports success.
  Once committed, a legacy file at the active path is refused even when it
  matches the retained original; deleted/rotated secrets must not reappear.
  A prepared marker still permits retry of an interrupted migration with its
  matching original. If completion recording fails after publication, the new
  vault is preserved and the next successful open finishes recording completion.
  This is not rollback detection for older machine-format snapshots, nor for
  externally restoring/removing both ciphertext and completion evidence.

Migration must run while the original user vault is still readable. It cannot
repair already-lost DPAPI keys. The retained original is a migration backup,
not password-independent disaster recovery: it still needs the original user
DPAPI context and does not contain subsequent changes. Backups/restore procedures
must preserve the new file's ACLs; copying its bytes alone is insufficient.

The updater credential snapshot format 2 includes the action I/O journal key
namespace. Restoring format 1 still affects only its original namespaces, leaving
I/O keys untouched. Probation snapshots use the read-only backend above; the
snapshot format is distinct from the native vault ciphertext format.

Old binaries cannot read the versioned format. Do not downgrade after migration
or mix old/new writers. Installed upgrade/rollback and actual administrative
password-reset acceptance require isolated Windows homologation before release.
This change adds no service, external recovery-key escrow or recovery UI; it
implements the machine-DPAPI/private-ACL alternative in the mandatory plugin.

The lock must remain present; never delete its pathname while another process
may hold it. Old executables which do not acquire this lock cannot safely run
concurrently with this build. Stop all vault users before a coordinated upgrade.
This does not make multiple credential keys a database transaction, certify
power-loss durability or implement cleanup of encrypted orphan temporary files.

Regression runner is in plug_mcp/scripts/homologation/probe-persona-agent-vault.ps1;
it uses only generated synthetic credentials in a temporary private vault.
Do not test against installed/operational storage or edit the global Pub cache.

Native migration, ACL refusal, interruption, concurrent plugin instances and
existing action-payload decryption are covered by
`test/infrastructure/stores/windows_vault_password_independence_test.dart`.
