import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'sibionics_protocol.dart';

class NightscoutUploader {
  final String baseUrl;
  final String apiSecret;
  NightscoutUploader(this.baseUrl, this.apiSecret);

  static String direction(int trendCode) {
    switch (trendCode) {
      case 1:
        return 'DoubleUp';
      case 2:
        return 'SingleUp';
      case 3:
        return 'FortyFiveUp';
      case 4:
        return 'Flat';
      case 5:
        return 'FortyFiveDown';
      case 6:
        return 'SingleDown';
      case 7:
        return 'DoubleDown';
      default:
        return 'NONE';
    }
  }

  /// Basari: null doner. Hata: aciklama metni doner.
  Future<String?> upload(List<V120Entry> entries) async {
    final valid = entries.where((e) => e.rawGlucose > 0).toList();
    if (valid.isEmpty) return null;
    var url = baseUrl.trim();
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    if (url.isEmpty) return 'Nightscout adresi boş';

    final body = jsonEncode(valid
        .map((e) => {
              'type': 'sgv',
              'sgv': e.rawMgdl.round(),
              'direction': direction(e.trendCode),
              'device': 'Sibionics-iOS-raw',
              'date': e.eventTimeMs,
              'dateString': DateTime.fromMillisecondsSinceEpoch(e.eventTimeMs,
                      isUtc: true)
                  .toIso8601String(),
            })
        .toList());

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      final req = await client.postUrl(Uri.parse('$url/api/v1/entries.json'));
      req.headers.contentType = ContentType.json;
      req.headers.set('api-secret',
          sha1.convert(utf8.encode(apiSecret.trim())).toString());
      req.add(utf8.encode(body));
      final resp = await req.close();
      final text = await resp.transform(utf8.decoder).join();
      if (resp.statusCode >= 200 && resp.statusCode < 300) return null;
      final snippet = text.length > 120 ? text.substring(0, 120) : text;
      return 'HTTP ${resp.statusCode}: $snippet';
    } catch (e) {
      return 'Bağlantı hatası: $e';
    } finally {
      client.close();
    }
  }
}
