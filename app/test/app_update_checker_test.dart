import 'package:command/src/config/app_update_checker.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> release(String tag, List<String> assetNames) => {
  'tag_name': tag,
  'assets': [
    for (final name in assetNames)
      {
        'name': name,
        'browser_download_url':
            'https://github.com/playertwo1/Command/releases/download/$tag/$name',
      },
  ],
};

void main() {
  test('acha o APK com a versão no nome (releases publicadas localmente)', () {
    final update = parseAppUpdate(
      release('command-v1.15.0', [
        'Command-Setup.exe',
        'Command-v1.15.0.apk',
        'SHA256SUMS-v1.15.0.txt',
      ]),
      '1.14.0',
    );
    expect(update.latestVersion, '1.15.0');
    expect(update.isAvailable, isTrue);
    expect(update.apkUrl.pathSegments.last, 'Command-v1.15.0.apk');
  });

  test('aceita o nome Command.apk do workflow de release', () {
    final update = parseAppUpdate(
      release('command-v1.16.0', ['Command.apk']),
      '1.15.0',
    );
    expect(update.apkUrl.pathSegments.last, 'Command.apk');
  });

  test('mesma versão instalada não oferece atualização', () {
    final update = parseAppUpdate(
      release('command-v1.15.0', ['Command-v1.15.0.apk']),
      '1.15.0',
    );
    expect(update.isAvailable, isFalse);
  });

  test('ignora anexos incompatíveis da mesma release', () {
    final update = parseAppUpdate(
      release('command-v1.16.0', [
        'Command-Setup.exe',
        'Command-win-x64.zip',
        'CommandPC-1.16.0-full.nupkg',
        'releases.win.json',
        'assets.win.json',
        'RELEASES',
        'SHA256SUMS-v1.16.0.txt',
        'Command-v1.16.0.apk.sha256',
        'Command-v1.16.0-armeabi-v7a.apk',
        'Command-v1.16.0-x86_64.apk',
        'Command-v1.16.0-debug.apk',
        'Command-v1.16.0.apk',
      ]),
      '1.15.0',
    );
    expect(update.apkUrl.pathSegments.last, 'Command-v1.16.0.apk');
  });

  test('recusa APK de outra versão ou sem APK', () {
    expect(
      () => parseAppUpdate(
        release('command-v1.15.0', ['Command-v1.14.0.apk']),
        '1.14.0',
      ),
      throwsFormatException,
    );
    expect(
      () => parseAppUpdate(
        release('command-v1.15.0', ['Command-Setup.exe']),
        '1.14.0',
      ),
      throwsFormatException,
    );
  });

  test('recusa URL fora da release do Command', () {
    final r = release('command-v1.15.0', ['Command-v1.15.0.apk']);
    (r['assets'] as List).first['browser_download_url'] =
        'https://example.com/playertwo1/Command/releases/download/command-v1.15.0/Command-v1.15.0.apk';
    expect(() => parseAppUpdate(r, '1.14.0'), throwsFormatException);
    (r['assets'] as List).first['browser_download_url'] =
        'https://github.com/outro/Command/releases/download/command-v1.15.0/Command-v1.15.0.apk';
    expect(() => parseAppUpdate(r, '1.14.0'), throwsFormatException);
  });

  test('recusa tag fora do padrão', () {
    expect(
      () => parseAppUpdate(release('teste-pr23', ['Command.apk']), '1.14.0'),
      throwsFormatException,
    );
  });
}
