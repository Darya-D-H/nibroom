// Builds the spike without CMake, which this computer doesn't have. `flutter build windows` does the
// same steps where the full "Desktop development with C++" workload is installed.
//
// Makes build/fixed (our Stylet fork) and build/original (Stylet 0.1.4 as published). Only
// stylet_plugin.dll differs, because the fixes only change native code.
import 'dart:convert';
import 'dart:io';

final flutter =
    Platform.environment['FLUTTER_ROOT'] ??
    File(Platform.resolvedExecutable).parent.parent.parent.parent.parent.path;
const vs = r'C:\Program Files\Microsoft Visual Studio\2022\Community\VC\Auxiliary\Build\vcvars64.bat';

Future<void> run(String exe, List<String> args) async {
  final p = await Process.start(exe, args, mode: ProcessStartMode.inheritStdio, runInShell: true);
  if (await p.exitCode != 0) throw ProcessException(exe, args, 'failed');
}

Future<void> main() async {
  final build = Directory('build')..createSync();
  final assets = '${build.absolute.path}\\assets';
  await run('$flutter\\bin\\flutter.bat', [
    'assemble',
    '--no-version-check',
    '--output=$assets',
    '-dTargetPlatform=windows-x64',
    '-dBuildMode=profile',
    '-dTargetFile=lib/main.dart',
    'profile_bundle_windows-x64_assets',
  ]);

  final config = jsonDecode(File('.dart_tool/package_config.json').readAsStringSync()) as Map;
  final package = (config['packages'] as List).cast<Map>().firstWhere((p) => p['name'] == 'stylet');
  final fork = Uri.parse(package['rootUri'] as String).toFilePath();
  final original = Directory('build/stylet-0.1.4');
  if (!original.existsSync()) {
    await run('git', [
      'clone',
      '-q',
      '-c',
      'advice.detachedHead=false',
      '--branch',
      '0.1.4',
      '--depth',
      '1',
      'https://github.com/Darya-D-H/stylet.git',
      original.path,
    ]);
  }

  final ephemeral = Directory('windows/flutter/ephemeral').absolute.path.replaceAll('/', r'\');
  final wrapper = '$ephemeral\\cpp_client_wrapper';
  const flags =
      r'/nologo /std:c++17 /O2 /MD /EHsc /utf-8 /W3 /DUNICODE /D_UNICODE /DNOMINMAX /D_HAS_EXCEPTIONS=0';
  final include = '/I"$ephemeral" /I"$wrapper\\include"';
  final core = ['core_implementations.cc', 'standard_codec.cc'].map((f) => '"$wrapper\\$f"').join(' ');
  final lib = '"$ephemeral\\flutter_windows.dll.lib"';

  String plugin(String source, String out) {
    final files = [
      'stylet_plugin',
      'stylet_plugin_c_api',
      'stylet_wintab',
      'stylet_windows_prediction',
    ].map((f) => '"$source\\windows\\$f.cpp"').join(' ');
    return 'cl $flags /LD /DFLUTTER_PLUGIN_IMPL $include /I"$source\\windows\\include" /I"$source\\windows" $files '
        '$core "$wrapper\\plugin_registrar.cc" /Fo"build\\$out\\obj\\\\" /Fe"build\\$out\\stylet_plugin.dll" '
        '/link $lib user32.lib comctl32.lib advapi32.lib ole32.lib';
  }

  String app(String out) =>
      'cl $flags $include /Iwindows /I"$fork\\windows\\include" windows\\runner\\flutter_window.cpp '
      'windows\\runner\\main.cpp windows\\runner\\utils.cpp windows\\runner\\win32_window.cpp '
      'windows\\flutter\\generated_plugin_registrant.cc $core "$wrapper\\flutter_engine.cc" '
      '"$wrapper\\flutter_view_controller.cc" build\\runner.res /Fo"build\\$out\\obj\\\\" /Fe"build\\$out\\pen_spike.exe" '
      '/link /SUBSYSTEM:WINDOWS /MANIFEST:EMBED /MANIFESTINPUT:windows\\runner\\runner.exe.manifest '
      '$lib "build\\$out\\stylet_plugin.lib" user32.lib dwmapi.lib advapi32.lib ole32.lib shell32.lib';

  final script = StringBuffer(
    '@echo off\r\ncall "$vs" >nul || exit /b 1\r\n'
    'rc /nologo /i windows\\runner /d FLUTTER_VERSION=\\"1.0.0\\" /d FLUTTER_VERSION_MAJOR=1 /d FLUTTER_VERSION_MINOR=0 '
    '/d FLUTTER_VERSION_PATCH=0 /d FLUTTER_VERSION_BUILD=0 /fo build\\runner.res windows\\runner\\Runner.rc || exit /b 1\r\n',
  );
  for (final (out, source) in [('fixed', fork), ('original', original.absolute.path)]) {
    Directory('build/$out/obj').createSync(recursive: true);
    script
      ..write('${plugin(source, out)} || exit /b 1\r\n')
      ..write('${app(out)} || exit /b 1\r\n')
      ..write('robocopy "$assets" "build\\$out\\data" /e /njh /njs /ndl /nfl /np >nul\r\n')
      ..write('copy /y "$ephemeral\\flutter_windows.dll" "build\\$out" >nul || exit /b 1\r\n')
      ..write('copy /y "$ephemeral\\icudtl.dat" "build\\$out\\data" >nul || exit /b 1\r\n')
      ..write('copy /y "$assets\\windows\\app.so" "build\\$out\\data" >nul || exit /b 1\r\n');
  }
  File('build/build.bat').writeAsStringSync(script.toString());
  await run('cmd', ['/c', r'build\build.bat']);
}
