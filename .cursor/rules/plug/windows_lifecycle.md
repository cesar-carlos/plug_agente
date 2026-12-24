# Isolated Windows installer acceptance

[Procedure](../../../docs/implemente/plano_auto_update_evolution.md#isolated-lifecycle-runner-correction-2026-10-22) · [Remaining acceptance](../../../docs/implemente/plano_auto_update_evolution.md#trabalho-restante--homologação-e-liberação)

## Isolation and payload integrity

- The namespaced runner must work without an operational installation.
  Never open operational configuration, vault or updater policy. Observe
  only Windows registration metadata. Read retained SQLite or DPAPI data
  exclusively in the owned fixture. Report this limited scope. Changed or
  missing final metadata invalidates the report. Good metadata cannot
  override installation failure or prove full preservation.
- Before reading any manifest require a new direct child matching
  `build/homologation/windows-lifecycle-*` with no parent reparse points.
  Accept only `fixture.json` up to 256 KiB, format 2, production disabled.
  Installer and legacy artifacts must remain inside with matching hashes
  and unlinked paths. Reject existing or external outputs before creating
  files or compiling. Isolation grants no release approval or package trust.
- Bind the full inventory and canonical tree hash including the shared
  installer executable list and `app.so`. Reject missing, extra, changed
  or linked files before execution. Recheck phase inputs on entry and exit.
  Inconclusive or changed inputs invalidate the report. The `bytes_only`
  result cannot prove the Flutter source revision. Keep historical format-1
  records and create a fresh fixture for execution.
- Read-only `inspect` accepts no machine-change flag and never probes
  installed state. Report only artifact integrity. Distinguish
  `installationPerformed: false` from `installedState: not_checked`.

## Build proof and private runtime

Require explicit `--application-build` for source-bound application payloads.
Never fall back to stock Release with absent or invalid proof. Recheck proof,
original source and payload inventories before output and at phase boundaries.
Require matching application identity. Only the three named fixture updater
tools may differ after rebuilding with the test key. Keep `buildSourceVerified`
false. `applicationSourceVerified` cannot qualify the whole installer or
installed recovery.

An explicit private runtime may use verified `runtime.json` extracted from
a signed cached Microsoft redistributable. Never run MSI or modify Windows
or Visual Studio. Require Microsoft signatures, AMD64, compatible versions,
stable DLL hashes and matching output hashes. Bind the generated toolchain
to the application proof. Set only the private `MSVC_REDIST_DIR` and keep
the CMake version guard.

Verify the application proof twice before allocating a protected direct
system-temp workspace for compiled bootstrap. Return fixture metadata only.
Use the reviewed private entry point for positive startup and restart.
Keep SCM lifecycle acceptance separate and production activation disabled.

## Installed phases

Reject stale phase artifacts before installation. Keep administrative
installation in a separate elevated phase. Use a bound single-attempt handoff
and exclusive claim for administrator and standard-user phases. Require
complete terminal results, every expected check and no overwrite. Keep
native authorization mandatory. Never retry or elevate automatically.
Compiled Pascal fixtures cannot certify installed service application,
probation or rollback. Keep automatic application and release blocked.

## Supervisor and native helpers

Require an explicit exact local ancestor revision with disabled recovery
contract 1. Never infer a historical supervisor from HEAD or automatically
fetch or switch revisions. Validate before creating output. Retain the exact
commit with the derived fixture binary. Never replace the service or enable
automatic application through this fixture.

Isolate the update-helper global mutex and runner and service identities.
Require native derivation even for unchanged Git blobs. Disable Restart
Manager application closing in fixture installers. Never rebuild or modify
operational payloads for this test.
