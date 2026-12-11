import 'dart:io';

/// Run before release builds: dart run tools/generate_app_version.dart
/// CI can use --check to reject stale generated metadata without writing files.
void main(List<String> args) {
  final manifest = File('pubspec.yaml').readAsStringSync();
  final version = RegExp(r'^version:\s*(\d+\.\d+\.\d+)\+(\d+)\s*$', multiLine: true).firstMatch(manifest);
  if (version == null) throw const FormatException('Expected version: x.y.z+build in pubspec.yaml');
  final expected = '''/// Generated from pubspec.yaml by tools/generate_app_version.dart.
const appVersion = '${version[1]}';

/// Full release tag for update comparisons, including the installed build.
const appReleaseVersion = '\$appVersion+${version[2]}';
''';
  final output = File('lib/app_version.dart');
  if (args.contains('--check')) {
    if (output.readAsStringSync().replaceAll('\r\n', '\n') != expected) {
      stderr.writeln('Stale app_version.dart; run dart run tools/generate_app_version.dart');
      exitCode = 1;
    }
  } else {
    output.writeAsStringSync(expected);
  }
}
