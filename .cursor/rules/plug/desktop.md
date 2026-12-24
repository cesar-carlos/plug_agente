# Desktop, state and storage

## Local persistence

- Keep access in data sources and repositories. Use `drift` for structured
  local data, configuration, history and rules. Review migrations, generated
  files and bootstrap for each table change. Keep raw SQL out of widgets.
- Use `shared_preferences` only for simple preferences and flags. Store
  tokens, secrets and credentials exclusively in `flutter_secure_storage`.
  For backend changes apply the [Windows vault rules](windows_vault.md).

## Localization

Use `flutter_localizations`, `AppLocalizations` and [ARB resources](../../../lib/l10n/)
for localized or shared screens. Avoid scattered user-visible literals.
Keep technical messages and logs in English where the layer follows that
convention.

## Presenting failures

Fold the `Result` into existing page or provider state. On success apply
the value. On failure call `failure.log()` and show `failure.message`.
Use `failure.isTransient` only to enable retry. Avoid parallel state types
such as `Loaded` and `ErrorState`.

## Runtime

Configure the window before `runApp()`. Use `window_manager` and
`tray_manager` through the shell abstractions. Keep startup, auto-start,
tray, update and runtime policy in dedicated services or orchestrators.
Keep widgets independent of shell APIs. Follow [desktop UX](../ui_ux_design.mdc)
for resize, focus and visual decisions.

## Bootstrap

[main.dart](../../../lib/main.dart) uses `runZonedGuarded`,
`ErrorLoggingBootstrap`, `AppInitializer` and `BootstrapFailureApp` on
failure. Keep boot, dependency registration and environment setup under
[AppInitializer](../../../lib/presentation/boot/app_initializer.dart).
Never add a parallel entry point with separate dotenv or DI setup.
Preserve [window initialization order](#runtime).
