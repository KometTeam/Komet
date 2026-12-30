import 'package:flutter_test/flutter_test.dart';
import 'package:komet/core/utils/media_saver.dart';

void main() {
  test('save names keep only a plain file name', () {
    expect(safeSaveName('report.pdf'), 'report.pdf');
    expect(safeSaveName('../../.bashrc'), '.bashrc');
    expect(safeSaveName(r'..\..\evil.exe'), 'evil.exe');
    expect(safeSaveName('a?b*c:d|e.txt'), 'a_b_c_d_e.txt');
    expect(safeSaveName('name.txt:stream'), 'name.txt_stream');
    expect(safeSaveName('trailing. . '), 'trailing');
    expect(safeSaveName('..'), startsWith('download_'));
    expect(safeSaveName('   '), startsWith('download_'));
  });
}
