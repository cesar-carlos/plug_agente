import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('installer setup script', () {
    test('enrollment is global and explicit for silent installs, with protected control files outside the bundle', () {
      final setup = File('installer/setup.iss').readAsStringSync();
      expect(setup, contains('Name: "autoupdate";'));
      expect(setup, contains("ExpandConstant('{param:AUTOUPDATE|0}') = '1'"));
      expect(setup, contains("'Authorized', Authorized"));
      expect(setup, contains(r'{commonpf}\PlugAgenteUpdater\workers\{#MyAppWorkerVersion}'));
      expect(setup, contains('--prepare-control'));
      expect(setup, contains('--enroll'));
      expect(setup, contains('--revoke'));
      expect(setup, contains('function InitializeUninstall()'));
      expect(setup, contains('--remove-service'));
      expect(setup, contains(r'updater,updater\*'));
      expect(
        setup,
        isNot(contains(r'Source: "..\build\windows\x64\runner\Release\updater\*"; DestDir: "{app}"')),
      );
    });
    test('keeps admin as default and allows command-line privilege override', () {
      final setupScript = File('installer/setup.iss').readAsStringSync();

      expect(setupScript, contains('PrivilegesRequired=admin'));
      expect(setupScript, contains('PrivilegesRequiredOverridesAllowed=commandline'));
    });

    test('declares and installs native update helper', () {
      final windowsCmake = File('windows/CMakeLists.txt').readAsStringSync();
      final helperCmake = File('windows/update_helper/CMakeLists.txt').readAsStringSync();
      final installPrefixIndex = windowsCmake.indexOf(r'set(CMAKE_INSTALL_PREFIX "${BUILD_BUNDLE_DIR}"');
      final helperSubdirectoryIndex = windowsCmake.indexOf('add_subdirectory("update_helper")');

      expect(windowsCmake, contains('add_subdirectory("update_helper")'));
      expect(installPrefixIndex, isNonNegative);
      expect(helperSubdirectoryIndex, greaterThan(installPrefixIndex));
      expect(helperCmake, contains('add_executable(plug_update_helper'));
      expect(helperCmake, contains('install(TARGETS plug_update_helper'));
    });

    test('installer build preflight requires update helper in bundle', () {
      final buildScript = File('installer/build_installer.py').readAsStringSync();

      expect(buildScript, contains('plug_update_helper.exe'));
      expect(buildScript, contains('helper de update'));
    });

    test('installer build preflight requires elevated action runner in bundle', () {
      final buildScript = File('installer/build_installer.py').readAsStringSync();

      expect(buildScript, contains('plug_agente_elevated_runner.exe'));
      expect(buildScript, contains('build_elevated_runner.py'));
    });

    test('elevated runner build uses dart build cli for sqlite3 native hooks', () {
      final buildScript = File('tool/elevated/build_elevated_runner.py').readAsStringSync();

      expect(buildScript, contains('resolve_dart_sdk_executable'));
      expect(buildScript, contains('"build"'));
      expect(buildScript, contains('"cli"'));
    });

    test('installer build injects auto update channel and signature defines', () {
      final buildScript = File('installer/build_installer.py').readAsStringSync();

      expect(buildScript, contains('AUTO_UPDATE_FEED_URL'));
      expect(buildScript, contains('AUTO_UPDATE_CHANNEL'));
      expect(buildScript, contains('AUTO_UPDATE_REQUIRE_VALID_SIGNATURE'));
      expect(buildScript, contains('--dart-define='));
    });

    test('uses canonical autostart argument without embedding separators in the constant', () {
      final canonical = File('constants/autostart_arg.txt').readAsStringSync().trim();
      final constantsScript = File('installer/constants.iss').readAsStringSync();
      final setupScript = File('installer/setup.iss').readAsStringSync();
      final defineMatch = RegExp(r'#define\s+AutostartArg\s+"([^"]+)"').firstMatch(constantsScript);

      expect(defineMatch, isNotNull);
      expect(defineMatch!.group(1), canonical);
      expect(defineMatch.group(1), isNot(startsWith(' ')));
      expect(defineMatch.group(1), isNot(endsWith(' ')));
      expect(
        setupScript,
        contains(
          r"AddQuotes(ExpandConstant('{app}\{#MyAppExeName}')) + ' ' + AddQuotes('{#AutostartArg}')",
        ),
      );
    });

    test('silent update keeps autostart and relaunches through the original-user helper', () {
      final setupScript = File('installer/setup.iss').readAsStringSync();
      final helperSource = File('windows/update_helper/main.cpp').readAsStringSync();

      expect(setupScript, contains('ShouldLaunchAfterSilentUpdate'));
      expect(setupScript, contains("ExpandConstant('{param:LAUNCHAFTERUPDATE|0}') = '1'"));
      expect(setupScript, contains("if not WizardIsTaskSelected('startup') then"));
      expect(helperSource, contains(r'/MERGETASKS=\"!desktopicon,!startup\"'));
      expect(helperSource, contains('/LAUNCHAFTERUPDATE=0'));
      expect(helperSource, contains('relaunch_original_user(options)'));
      expect(helperSource, contains('/NOCLOSEAPPLICATIONS'));
      expect(helperSource, isNot(contains('/FORCECLOSEAPPLICATIONS')));
      expect(helperSource, isNot(contains('INFINITE')));
      expect(helperSource, isNot(contains('/RESTARTAPPLICATIONS')));
    });

    test('prevents concurrent setup and avoids forced application termination', () {
      final setupScript = File('installer/setup.iss').readAsStringSync();

      expect(setupScript, contains(r'SetupMutex=Global\PlugAgenteSetup'));
      expect(setupScript, contains('CloseApplications=no'));
      expect(setupScript, contains('CloseApplicationsFilter=plug_agente.exe'));
      expect(setupScript, contains('RestartApplications=no'));
    });

    test('runner supplies the bundled ODBC path before Flutter starts without replacing an explicit override', () {
      final runner = File('windows/runner/main.cpp').readAsStringSync();
      final launch = runner.indexOf('flutter::DartProject project(');
      final select = runner.indexOf('::GetEnvironmentVariableW(kOdbcLibraryEnv, nullptr, 0)');
      final bind = runner.indexOf('::SetEnvironmentVariableW(kOdbcLibraryEnv, engine.c_str())');
      expect(runner, contains('L"ODBC_FAST_NATIVE_LIBRARY"'));
      expect(runner, contains('std::filesystem::path(own_image).parent_path() / L"odbc_engine.dll"'));
      expect(select, greaterThan(runner.indexOf('GetModuleFileNameW(nullptr, own_image,')));
      expect(bind, greaterThan(select));
      expect(bind, lessThan(launch));
    });

    test('runner registers crash restart into the tray without patch or reboot restarts', () {
      final runnerSource = File('windows/runner/main.cpp').readAsStringSync();

      expect(runnerSource, contains('RegisterApplicationRestart('));
      expect(runnerSource, contains('RESTART_NO_PATCH | RESTART_NO_REBOOT'));
      expect(runnerSource, contains('plug_agente::kAutostartArg'));
      expect(runnerSource.indexOf('RegisterCrashRestart();'), greaterThan(runnerSource.indexOf('window.Create(')));
    });

    test('localizes startup task copy and removes staged update artifacts on uninstall', () {
      final setupScript = File('installer/setup.iss').readAsStringSync();

      expect(setupScript, contains('{cm:StartWithWindows}'));
      expect(setupScript, contains('{cm:StartupOptionsGroup}'));
      expect(setupScript, contains('english.StartWithWindows=Start with Windows'));
      expect(setupScript, contains(r'{commonappdata}\PlugAgente\updates'));
      expect(setupScript, contains('{#AutostartRequestMarker}'));
    });

    test('uses Unicode Portuguese in custom messages instead of preprocessor escapes', () {
      final setupScript = File('installer/setup.iss').readAsStringSync();
      final customMessages = setupScript.split('[CustomMessages]').last.split('[Tasks]').first;

      expect(customMessages, contains('Opções de Inicialização'));
      expect(customMessages, contains('Não foi possível configurar'));
      expect(customMessages, isNot(contains(r'#$00')));
      expect(setupScript, contains('function PrepareToInstall'));
    });

    test('installs with bundled runtime without downloading or upgrading the system redistributable', () {
      final setupScript = File('installer/setup.iss').readAsStringSync();
      final windowsCmake = File('windows/CMakeLists.txt').readAsStringSync();

      expect(windowsCmake, contains('include(InstallRequiredSystemLibraries)'));
      expect(windowsCmake, contains(r'install(FILES ${CMAKE_INSTALL_SYSTEM_RUNTIME_LIBS}'));
      expect(setupScript, contains('the application bundle requires Visual C++ runtime DLLs'));
      expect(setupScript, isNot(contains('MinimumVCMinor')));
      expect(setupScript, isNot(contains('DownloadAndInstallVCRedist')));
      expect(setupScript, isNot(contains('vc_redist.x64.exe')));
    });

    test('localizes the Start Menu uninstall shortcut', () {
      final setupScript = File('installer/setup.iss').readAsStringSync();

      expect(setupScript, contains(r'{group}\{cm:UninstallProgram,{#MyAppName}}'));
      expect(setupScript, isNot(contains(r'{group}\Desinstalar')));
    });

    test('writes autostart for the logged-on user instead of elevated HKCU', () {
      final setupScript = File('installer/setup.iss').readAsStringSync();

      expect(setupScript, contains('runasoriginaluser'));
      expect(setupScript, contains("WizardIsTaskSelected('startup')"));
      expect(setupScript, contains('WriteAutostartRequestMarker'));
      expect(setupScript, isNot(contains('WriteLoggedOnUserAutostartRunKey')));
      expect(setupScript, contains('[UninstallRun]'));
      expect(setupScript, contains(r'reg delete ""HKCU\Software\Microsoft\Windows\CurrentVersion\Run"'));
      expect(
        setupScript,
        isNot(
          contains(
            r'Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"',
          ),
        ),
      );
    });

    test('uninstall removes legacy machine Run values and the StartupApproved overlay', () {
      final setupScript = File('installer/setup.iss').readAsStringSync();
      final constantsScript = File('installer/constants.iss').readAsStringSync();

      expect(setupScript, contains('procedure CurUninstallStepChanged'));
      expect(setupScript, contains("DeleteAutostartRegistryValue(HKLM64, 'HKLM64', '{#RunKeyPath}')"));
      expect(setupScript, contains("DeleteAutostartRegistryValue(HKLM32, 'HKLM32', '{#RunKeyPath}')"));
      expect(setupScript, contains("DeleteAutostartRegistryValue(HKCU, 'HKCU', '{#StartupApprovedRunKeyPath}')"));
      expect(setupScript, contains("RegGetSubkeyNames(HKU, '', Sids)"));
      expect(setupScript, contains("Pos('S-1-5-21-', Sids[I]) = 1"));
      expect(setupScript, contains(r"DeleteAutostartRegistryValue(HKU, 'HKU', Sids[I] + '\{#RunKeyPath}')"));
      expect(
        setupScript,
        contains(r"DeleteAutostartRegistryValue(HKU, 'HKU', Sids[I] + '\{#StartupApprovedRunKeyPath}')"),
      );
      expect(constantsScript, contains(r'#define RunKeyPath "Software\Microsoft\Windows\CurrentVersion\Run"'));
      expect(
        constantsScript,
        contains(
          r'#define StartupApprovedRunKeyPath "Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run"',
        ),
      );
    });

    test('registers the plugdb URL protocol according to installation mode', () {
      final setupScript = File('installer/setup.iss').readAsStringSync();

      expect(setupScript, contains(r'Software\Classes\plugdb'));
      expect(setupScript, contains('URL Protocol'));
      expect(setupScript, contains(r'""{app}\{#MyAppExeName}"" ""%1""'));
      expect(setupScript, contains('Flags: uninsdeletekey'));
    });

    test('uses Portuguese fallback, branded wizard, and lzma2 compression', () {
      final setupScript = File('installer/setup.iss').readAsStringSync();
      final languages = setupScript.split('[Languages]').last.split('[CustomMessages]').first;

      expect(languages.indexOf('brazilianportuguese'), lessThan(languages.indexOf('Name: "english"')));
      expect(setupScript, contains('#define MyAppPublisher "Se7e Sistemas"'));
      expect(setupScript, contains('DisableWelcomePage=yes'));
      expect(setupScript, contains('VersionInfoVersion={#StringChange(MyAppWorkerVersion, "+", ".")}'));
      expect(setupScript, contains('VersionInfoProductTextVersion={#MyAppWorkerVersion}'));
      expect(setupScript, contains('Compression=lzma2/ultra64'));
      expect(setupScript, contains(r'WizardImageFile=wizard\wizard-image.png'));
      expect(setupScript, contains(r'WizardSmallImageFile=wizard\wizard-small-image.png'));
      expect(File('installer/wizard/wizard-image.png').existsSync(), isTrue);
      expect(File('installer/wizard/wizard-small-image.png').existsSync(), isTrue);
    });

    test('skips release payload when compiling script-only and signs via ISCC when configured', () {
      final setupScript = File('installer/setup.iss').readAsStringSync();
      final buildScript = File('installer/build_installer.py').readAsStringSync();

      expect(setupScript, contains('#ifndef COMPILE_SCRIPT_ONLY'));
      expect(setupScript, contains('#ifdef SIGN_INSTALLER'));
      expect(setupScript, contains('SignedUninstaller=yes'));
      expect(buildScript, contains('/DSIGN_INSTALLER'));
      expect(buildScript, contains('/Smysigntool='));
      expect(buildScript, contains('build_iscc_command'));
    });
  });
}
