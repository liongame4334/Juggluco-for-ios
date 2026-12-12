import 'dart:typed_data';

/// JugglucoNG SibionicsProtocol.kt dosyasindan Dart'a tasinan V120 (GS1 EU) protokolu.
class V120Entry {
  final int index;
  final int eventTimeMs;
  final int rawTemperature;
  final int rawImpedance;
  final int rawGlucose;
  final int trendCode;
  final int reindex;
  V120Entry(this.index, this.eventTimeMs, this.rawTemperature, this.rawImpedance,
      this.rawGlucose, this.trendCode, this.reindex);

  double get rawMmol => rawGlucose / 10.0;
  double get rawMgdl => rawMmol * 18.0182;
  double get temperatureC => rawTemperature / 10.0;
  bool get isLive => reindex == 0;
}

enum ResponseType { authAccepted, timeSyncNeeded, dataRequested, streamingReady }

class ParseResult {
  final ResponseType? handshake;
  final List<V120Entry>? entries;
  final bool authRequired;
  final bool checksumError;
  final Uint8List? unknown;
  ParseResult({this.handshake, this.entries, this.authRequired = false,
      this.checksumError = false, this.unknown});
}

class SibionicsProtocol {
  static final Uint8List masterKey = Uint8List.fromList([
    0x01, 0x38, 0x0B, 0x9A, 0x00, 0x5B, 0x02, 0x5D,
    0xCD, 0x9E, 0xC3, 0x99, 0x09, 0x37, 0xAA, 0xE8,
  ]);

  static const String euAppId = 'com.sisensing.sijoy';
  static const String euRegistrationKeyHex =
      '56CE249349040C94F8B4B2375A8752D5CBE7A17814B502D9132489C0BFDFC99F0CAC670E8CBB085AF1C780B3D282E3';

  static const List<int> v120AuthMarker = [0x23, 0xF7, 0x6F, 0xD9, 0xF4];

  static Uint8List rc4(Uint8List key, Uint8List data) {
    final s = List<int>.generate(256, (i) => i);
    var j = 0;
    for (var i = 0; i < 256; i++) {
      j = (j + s[i] + key[i % key.length]) & 0xFF;
      final t = s[i];
      s[i] = s[j];
      s[j] = t;
    }
    var i = 0;
    j = 0;
    final out = Uint8List(data.length);
    for (var k = 0; k < data.length; k++) {
      i = (i + 1) & 0xFF;
      j = (j + s[i]) & 0xFF;
      final t = s[i];
      s[i] = s[j];
      s[j] = t;
      out[k] = data[k] ^ s[(s[i] + s[j]) & 0xFF];
    }
    return out;
  }

  static Uint8List encrypt(Uint8List plain) => rc4(masterKey, plain);
  static Uint8List decrypt(Uint8List enc) => rc4(masterKey, enc);

  static int checksum(Uint8List b, [int? count]) {
    final n = count ?? b.length;
    var sum = 0;
    for (var i = 0; i < n; i++) {
      sum = (sum + b[i]) & 0xFF;
    }
    return (-sum) & 0xFF;
  }

  static bool verifyChecksum(Uint8List plain) {
    if (plain.length < 2) return false;
    final length = plain[0];
    if (length >= plain.length) return false;
    var sum = 0;
    for (var i = 0; i <= length; i++) {
      sum = (sum + plain[i]) & 0xFF;
    }
    return sum == 0;
  }

  static Uint8List? deriveSessionKey() {
    final hex = euRegistrationKeyHex.toUpperCase();
    if (hex.length < 44 || hex.length % 2 != 0) return null;
    final packed = Uint8List(hex.length ~/ 2);
    for (var i = 0; i < packed.length; i++) {
      packed[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
    }
    final dec = decrypt(packed);
    if (dec.length < 22) return null;
    final buf = StringBuffer();
    for (var i = 22; i < dec.length; i++) {
      if (dec[i] < 0x20 || dec[i] > 0x7E) break;
      buf.writeCharCode(dec[i]);
    }
    if (!buf.toString().startsWith(euAppId)) return null;
    return Uint8List.fromList(dec.sublist(6, 22));
  }

  /// mac: 6 bayt (AA:BB:.. sirasi) veya null (sifirlar kullanilir).
  static Uint8List buildAuthPacket(List<int>? mac, Uint8List sessionKey) {
    final m = (mac != null && mac.length == 6) ? mac : List<int>.filled(6, 0);
    final p = Uint8List(26);
    p[0] = 0x19;
    p[1] = 0x01;
    p[2] = 0x00;
    for (var i = 0; i < 6; i++) {
      p[3 + i] = m[5 - i];
    }
    for (var i = 0; i < 16; i++) {
      p[9 + i] = sessionKey[i];
    }
    p[25] = checksum(p, 25);
    return encrypt(p);
  }

  static void _w16(Uint8List t, int o, int v) {
    t[o] = v & 0xFF;
    t[o + 1] = (v >> 8) & 0xFF;
  }

  static void _w32(Uint8List t, int o, int v) {
    t[o] = v & 0xFF;
    t[o + 1] = (v >> 8) & 0xFF;
    t[o + 2] = (v >> 16) & 0xFF;
    t[o + 3] = (v >> 24) & 0xFF;
  }

  static int _u16(Uint8List b, int o) => b[o] | (b[o + 1] << 8);
  static int _u32(Uint8List b, int o) =>
      b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24);

  static int _nowSec() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

  static Uint8List buildActivationPacket() {
    final p = Uint8List(11);
    p[0] = 0x0A;
    p[1] = 0x07;
    _w32(p, 2, _nowSec());
    _w32(p, 6, 1234);
    p[10] = checksum(p, 10);
    return encrypt(p);
  }

  static Uint8List buildTimeSyncPacket() {
    final p = Uint8List(7);
    p[0] = 0x06;
    p[1] = 0x03;
    _w32(p, 2, _nowSec());
    p[6] = checksum(p, 6);
    return encrypt(p);
  }

  static Uint8List buildDataRequestPacket(int lastIndex) {
    final p = Uint8List(7);
    p[0] = 0x06;
    p[1] = 0x08;
    _w16(p, 2, lastIndex.clamp(0, 0xFFFF));
    p[4] = 0;
    p[5] = 0;
    p[6] = checksum(p, 6);
    return encrypt(p);
  }

  static ParseResult parseV120(Uint8List encrypted) {
    if (encrypted.length == 5 &&
        List.generate(5, (i) => encrypted[i] == v120AuthMarker[i]).every((x) => x)) {
      return ParseResult(authRequired: true);
    }
    final plain = decrypt(encrypted);
    if (!verifyChecksum(plain)) return ParseResult(checksumError: true, unknown: plain);
    final length = plain[0];
    if (plain.length == 5 && length == 4) {
      switch (plain[1]) {
        case 0x01:
          return ParseResult(handshake: ResponseType.authAccepted);
        case 0x07:
          return ParseResult(handshake: ResponseType.timeSyncNeeded);
        case 0x03:
          return ParseResult(handshake: ResponseType.dataRequested);
        case 0x08:
          return ParseResult(handshake: ResponseType.streamingReady);
      }
      return ParseResult(unknown: plain);
    }
    if (plain.length > 9 && plain[1] == 0x08) {
      return _parseData(plain);
    }
    return ParseResult(unknown: plain);
  }

  static ParseResult _parseData(Uint8List plain) {
    final count = plain[2];
    if (count == 0) return ParseResult(entries: []);
    final expected = 9 + count * 8 + 1;
    if (plain.length < expected) return ParseResult(unknown: plain);
    final baseIndex = _u16(plain, 3);
    final baseMs = _u32(plain, 5) * 1000;
    final entries = <V120Entry>[];
    for (var i = 0; i < count; i++) {
      final o = 9 + i * 8;
      entries.add(V120Entry(
        baseIndex + i,
        baseMs + i * 60000,
        _u16(plain, o),
        _u16(plain, o + 2),
        _u16(plain, o + 4),
        (plain[o + 6] >> 3) & 0x07,
        count - i - 1,
      ));
    }
    return ParseResult(entries: entries);
  }

  static String hex(List<int> b) =>
      b.map((x) => x.toRadixString(16).padLeft(2, '0').toUpperCase()).join(' ');
}
