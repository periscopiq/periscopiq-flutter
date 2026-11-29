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
  'localStorage': RegExp(r'\blocalStorage\b', caseSensitive: false),
  'sessionStorage': RegExp(r'\bsessionStorage\b', caseSensitive: false),
  'AsyncStorage': RegExp(r'\bAsyncStorage\b', caseSensitive: false),
  'getApplicationDocumentsDirectory':
      RegExp(r'\bgetApplicationDocumentsDirectory\b', caseSensitive: false),
  'path_provider': RegExp(r'\bpath_provider\b', caseSensitive: false),
  'cookie': RegExp(r'\bcookie\b', caseSensitive: false),
  'Keychain': RegExp(r'\bKeychain\b', caseSensitive: false),
  'sqflite': RegExp(r'\bsqflite\b', caseSensitive: false),
  'SQLite': RegExp(r'\bSQLite\b', caseSensitive: false),
  'Isar': RegExp(r'\bIsar\b', caseSensitive: false),
  'ObjectBox': RegExp(r'\bObjectBox\b', caseSensitive: false),
  'Sembast': RegExp(r'\bSembast\b', caseSensitive: false),
  'IndexedDB': RegExp(r'\bIndexedDB\b', caseSensitive: false),
  'Drift': RegExp(r'\bDrift\b', caseSensitive: false),
};

void main() {
  test('the scanner catches a planted forbidden API', () {
    expect(_findForbiddenApis('final storage = SharedPreferences();'),
        contains('SharedPreferences'));
  });

  test('production sources do not use persistent storage APIs', () async {
    final files = await Directory('lib')
        .list(recursive: true)
        .where((entity) => entity is File && entity.path.endsWith('.dart'))
        .cast<File>()
        .toList();
    expect(files, isNotEmpty, reason: 'No production Dart sources were found');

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
