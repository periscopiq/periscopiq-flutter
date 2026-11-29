import 'dart:io';

int majorVersion() {
  final match = RegExp(r'\b(\d{1,3})(?:\.\d+)?')
      .firstMatch(Platform.operatingSystemVersion);
  final major = int.tryParse(match?.group(1) ?? '');
  return major != null && major <= 999 ? major : 0;
}
