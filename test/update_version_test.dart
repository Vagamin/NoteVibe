import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notevibe/update/update_service.dart';
import 'package:notevibe/app_version.dart';

void main() {
  test('update comparison includes the build suffix', () {
    expect(UpdateService.isNewer('1.7.6+2105', '1.7.6+2104'), isTrue);
    expect(UpdateService.isNewer('1.7.6+2104', '1.7.6+2105'), isFalse);
    expect(UpdateService.isNewer('1.7.7+1', '1.7.6+9999'), isTrue);
    expect(UpdateService.isNewer('1.7.6', '1.7.6+1'), isFalse);
    expect(UpdateService.isNewer('1.7.6+abc', '1.7.6'), isFalse);
  });

  test('published version is not offered as an update to itself', () {
    expect(UpdateService.isNewer('1.7.8+2106', '1.7.8+2106'), isFalse);
    expect(UpdateService.isNewer('1.7.8+2106', '1.7.8'), isTrue);
    final manifest = File('pubspec.yaml').readAsStringSync();
    final declared = RegExp(r'^version: *(\d+\.\d+\.\d+\+\d+)\s*$', multiLine: true).firstMatch(manifest);
    expect(declared, isNotNull);
    expect(appReleaseVersion, declared!.group(1));
    expect(UpdateService.isNewer(appReleaseVersion, appReleaseVersion), isFalse);
    for (final path in ['lib/ui/layout/home_screen.dart', 'lib/ui/settings/update_card.dart']) {
      final source = File(path).readAsStringSync();
      expect(source, isNot(contains(', appVersion)')));
      expect(source, contains(', appReleaseVersion)'));
    }
  });
}
