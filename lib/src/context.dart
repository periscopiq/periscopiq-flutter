import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'platform_version_stub.dart'
    if (dart.library.io) 'platform_version_io.dart' as platform_version;

enum PlatformName { ios, android, web, macos, windows, linux, other }

enum DeviceClass { phone, tablet, desktop, tv, watch, headset }

class PlatformContext {
  const PlatformContext({
    required this.platform,
    required this.osMajor,
    required this.deviceClass,
    required this.locale,
  });

  final PlatformName platform;
  final int osMajor;
  final DeviceClass deviceClass;
  final String locale;

  factory PlatformContext.capture({
    required DeviceClass deviceClass,
    String? locale,
    int? osMajor,
  }) {
    final platform = kIsWeb
        ? PlatformName.web
        : switch (defaultTargetPlatform) {
            TargetPlatform.iOS => PlatformName.ios,
            TargetPlatform.android => PlatformName.android,
            TargetPlatform.macOS => PlatformName.macos,
            TargetPlatform.windows => PlatformName.windows,
            TargetPlatform.linux => PlatformName.linux,
            TargetPlatform.fuchsia => PlatformName.other,
          };
    final resolvedLocale = locale == null
        ? normalizeDeviceLocale(
            WidgetsBinding.instance.platformDispatcher.locale,
          )
        : normalizeLocaleTag(locale);
    final resolvedOsMajor =
        osMajor ?? (kIsWeb ? 0 : platform_version.majorVersion());
    if (resolvedOsMajor < 0 || resolvedOsMajor > 999) {
      throw ArgumentError.value(resolvedOsMajor, 'osMajor');
    }
    if (!RegExp(r'^[a-z]{2,3}(?:-[A-Za-z]{2,4}){0,3}$')
        .hasMatch(resolvedLocale)) {
      throw ArgumentError.value(resolvedLocale, 'locale');
    }
    return PlatformContext(
      platform: platform,
      osMajor: resolvedOsMajor,
      deviceClass: deviceClass,
      locale: resolvedLocale,
    );
  }

  Map<String, Object> toJson(String appVersion) => {
        'platform': platform.name,
        'osMajor': osMajor,
        'deviceClass': deviceClass.name,
        'appVersion': appVersion,
        'locale': locale,
      };
}

String normalizeDeviceLocale(Locale locale) {
  final language = locale.languageCode.toLowerCase();
  if (!RegExp(r'^[a-z]{2,3}$').hasMatch(language)) return 'und';
  final parts = <String>[language];
  final script = locale.scriptCode;
  if (script != null && RegExp(r'^[A-Za-z]{4}$').hasMatch(script)) {
    parts.add('${script[0].toUpperCase()}${script.substring(1).toLowerCase()}');
  }
  final region = locale.countryCode?.toUpperCase();
  if (region != null && RegExp(r'^[A-Z]{2}$').hasMatch(region)) {
    parts.add(region);
  }
  return parts.join('-');
}

String normalizeLocaleTag(String locale) {
  final parts = locale.split('-');
  if (parts.isEmpty || !RegExp(r'^[A-Za-z]{2,3}$').hasMatch(parts.first)) {
    throw ArgumentError.value(locale, 'locale');
  }

  final normalized = <String>[parts.first.toLowerCase()];
  var index = 1;
  if (index < parts.length && RegExp(r'^[A-Za-z]{4}$').hasMatch(parts[index])) {
    final script = parts[index];
    normalized
        .add('${script[0].toUpperCase()}${script.substring(1).toLowerCase()}');
    index++;
  }
  if (index < parts.length && RegExp(r'^[A-Za-z]{2}$').hasMatch(parts[index])) {
    normalized.add(parts[index].toUpperCase());
    index++;
  } else if (index < parts.length &&
      RegExp(r'^\d{3}$').hasMatch(parts[index])) {
    index++;
  }
  if (index != parts.length) throw ArgumentError.value(locale, 'locale');
  return normalized.join('-');
}
