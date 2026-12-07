import 'package:flutter_test/flutter_test.dart';
import 'package:notevibe/update/update_service.dart';

void main() {
  test('update comparison includes the build suffix', () {
    expect(UpdateService.isNewer('1.7.6+2105', '1.7.6+2104'), isTrue);
    expect(UpdateService.isNewer('1.7.6+2104', '1.7.6+2105'), isFalse);
    expect(UpdateService.isNewer('1.7.7+1', '1.7.6+9999'), isTrue);
    expect(UpdateService.isNewer('1.7.6', '1.7.6+1'), isFalse);
    expect(UpdateService.isNewer('1.7.6+abc', '1.7.6'), isFalse);
  });
}
