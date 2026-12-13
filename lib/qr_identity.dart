/// JugglucoNG SibionicsRegistry.kt QR cozumlemesinin (GS1 EU, tek parca sensor) Dart karsiligi.
class QrIdentity {
  static const String _magic = '0697283164';

  final String qrName; // 16 karakterlik yerel ad
  final String shortView; // son 11 karakter (sensor "kisa adi")
  final String? batch; // AI(10) parti no, BLE ad takma adi olarak kullanilir

  QrIdentity(this.qrName, this.shortView, this.batch);

  static String normalize(String? s) => (s ?? '')
      .trim()
      .toUpperCase()
      .split('')
      .where((c) => RegExp(r'[A-Z0-9]').hasMatch(c))
      .join();

  static String _clean(String? s) {
    var t = (s ?? '').trim().toUpperCase();
    if (t.startsWith(']D2')) t = t.substring(3);
    t = t.replaceAll('^]', '\u001D');
    return t
        .split('')
        .where((c) => c == '\u001D' || RegExp(r'[A-Z0-9]').hasMatch(c))
        .join();
  }

  static QrIdentity? parse(String? raw) {
    final p = _clean(raw);
    if (!p.contains(_magic) || p.length < 50) return null;
    String name16;
    if (p.length < 65) {
      final endLen = p.length - 49;
      final startLen = 16 - endLen;
      if (endLen <= 0 || startLen < 0 || p.length < 22 + startLen) return null;
      name16 = p.substring(22, 22 + startLen) + p.substring(49, 49 + endLen);
    } else {
      final start = p.length - 17;
      name16 = p.substring(start, start + 16);
    }
    if (name16.length != 16) return null;
    final name = normalize(name16);
    if (name.length < 11) return null;
    final shortView = name.substring(name.length - 11);

    final compact = p.replaceAll('\u001D', '');
    final m = RegExp(r'^01\d{14}11\d{6}17\d{6}10([A-Z0-9]{8,16}?)21([A-Z0-9]{10,20})$')
        .firstMatch(compact);
    return QrIdentity(name, shortView, m?.group(1));
  }

  bool _aliasMatch(String name, String? alias) {
    final a = alias ?? '';
    if (name.length < 6 || a.length < 6) return false;
    return name == a ||
        name.endsWith(a.substring(a.length - 6)) ||
        a.endsWith(name.substring(name.length - 6));
  }

  /// Taramada gorunen Bluetooth adi bu sensore ait mi?
  bool matchesAdvertisedName(String advertised) {
    final name = normalize(advertised);
    if (name.isEmpty) return false;
    if (_aliasMatch(name, batch)) return true;
    if (name.length >= 8 && shortView.length >= 8 && name.endsWith(shortView.substring(0, 4))) {
      return true;
    }
    if (name.length >= 6) {
      final last6 = shortView.substring(shortView.length - 6);
      if (name == shortView ||
          shortView.contains(name) ||
          name.endsWith(last6) ||
          shortView.endsWith(name.substring(name.length - 6))) {
        return true;
      }
    }
    return false;
  }
}
