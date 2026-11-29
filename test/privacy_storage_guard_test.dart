import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

final _forbiddenApis = {
  'SharedPreferences': RegExp(r'\bSharedPreferences\b', caseSensitive: false),
  'FlutterSecureStorage':
      RegExp(r'\bFlutterSecureStorage\b', caseSensitive: false),
  'SecureStorage': RegExp(r'\bSecureStorage\b', caseSensitive: false),
  'Hive': RegExp(r'\bHive\b', caseSensitive: false),
  'UserDefaults': RegExp(r'\bUserDefaults\b', caseSensitive: false),
  'NSUserDefaults': RegExp(r'\bNSUserDefaults\b', caseSensitive: false),
  'Web storage': RegExp(
    r'\b(?:localStorage|sessionStorage|indexedDB|CacheStorage)\b|caches\.open',
    caseSensitive: false,
  ),
  'AsyncStorage': RegExp(r'\bAsyncStorage\b', caseSensitive: false),
  'getApplicationDocumentsDirectory':
      RegExp(r'\bgetApplicationDocumentsDirectory\b', caseSensitive: false),
  'path_provider': RegExp(r'\bpath_provider\b', caseSensitive: false),
  'Cookies': RegExp(
    r'\bdocument\.cookie\b|\b(?:CookieManager|NSHTTPCookieStorage|'
    r'CookieStore)\b',
    caseSensitive: false,
  ),
  'Keychain': RegExp(r'\b(?:Keychain|SecItem(?:Add|Copy|Update|Delete))\b',
      caseSensitive: false),
  'Filesystem writes': RegExp(
    r'\b(?:File|Directory|FileWriter|FileOutputStream|NSFileManager|'
    r'FileManager)\b|'
    r'\.(?:writeAsString|writeAsBytes|openWrite)\b|'
    r'\bopenFileOutput\b',
    caseSensitive: false,
  ),
  'Database storage': RegExp(
    r'\b(?:sqflite|SQLite|Isar|ObjectBox|Sembast|Drift)\b',
    caseSensitive: false,
  ),
  'Device identifiers': RegExp(
    r'\b(?:identifierForVendor|advertisingIdentifier|ASIdentifierManager|'
    r'AdvertisingIdClient|ANDROID_ID|IDFA|IDFV|DeviceInfoPlugin|'
    r'device_info_plus|getAndroidId)\b',
    caseSensitive: false,
  ),
  'Device fingerprinting': RegExp(
    r'\b(?:FingerprintJS|canvas\.toDataURL|navigator\.userAgent)\b',
    caseSensitive: false,
  ),
};

void main() {
  test('G6 catches planted storage and identifier APIs', () {
    expect(
      _findForbiddenApis("File('state').writeAsString('id');"),
      contains('Filesystem writes'),
    );
    expect(_findForbiddenApis('FileManager.default'),
        contains('Filesystem writes'));
    expect(
      _findForbiddenApis('NSUserDefaults.standard'),
      contains('NSUserDefaults'),
    );
    expect(
      _findForbiddenApis('Settings.Secure.ANDROID_ID'),
      contains('Device identifiers'),
    );
    expect(
      _findForbiddenApis('window.localStorage'),
      contains('Web storage'),
    );
    expect(
      _findForbiddenApis('document.cookie'),
      contains('Cookies'),
    );
    expect(
      _findForbiddenApis('navigator.userAgent'),
      contains('Device fingerprinting'),
    );
  });

  test('G6 rejects storage and identifier APIs in production sources',
      () async {
    const sourceRoots = ['lib', 'android/src/main', 'ios/Classes'];
    const sourceExtensions = {
      '.dart',
      '.java',
      '.kt',
      '.swift',
      '.m',
      '.mm',
      '.h',
    };
    final files = <File>[];
    for (final root in sourceRoots) {
      final directory = Directory(root);
      if (!await directory.exists()) continue;
      files.addAll(
        await directory
            .list(recursive: true)
            .where(
              (entity) =>
                  entity is File && sourceExtensions.any(entity.path.endsWith),
            )
            .cast<File>()
            .toList(),
      );
    }
    expect(files, isNotEmpty, reason: 'No production sources were found');

    final violations = <String>[];
    for (final file in files) {
      final source = await file.readAsString();
      violations.addAll(
        _findForbiddenApis(source).map((api) => '${file.path}: $api'),
      );
    }

    expect(violations, isEmpty, reason: violations.join('\n'));
  });
}

Set<String> _findForbiddenApis(String source) => {
      for (final entry in _forbiddenApis.entries)
        if (entry.value.hasMatch(source)) entry.key,
    };
