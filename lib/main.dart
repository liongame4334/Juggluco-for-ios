import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import 'package:shared_preferences/shared_preferences.dart';

import 'nightscout.dart';
import 'qr_identity.dart';
import 'sibionics_protocol.dart';

void main() => runApp(const MaterialApp(
      title: 'Juggluco4iOS',
      home: ScanPage(),
    ));

class ScanPage extends StatefulWidget {
  const ScanPage({super.key});
  @override
  State<ScanPage> createState() => _ScanPageState();
}

class _ScanPageState extends State<ScanPage> {
  List<ScanResult> results = [];
  StreamSubscription<List<ScanResult>>? sub;
  bool scanning = false;
  final qrCtl = TextEditingController();
  QrIdentity? identity;
  String qrMessage = '';

  @override
  void initState() {
    super.initState();
    loadQr();
    sub = FlutterBluePlus.scanResults.listen((r) {
      final list = r.where((x) => x.device.platformName.isNotEmpty).toList();
      if (mounted) setState(() => results = list);
    });
  }

  Future<void> loadQr() async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString('qr_raw') ?? '';
    if (!mounted) return;
    setState(() {
      qrCtl.text = raw;
      identity = QrIdentity.parse(raw);
      qrMessage = raw.isEmpty ? '' : (identity == null ? 'QR metni tanınmadı' : 'Sensör: ${identity!.shortView}');
    });
  }

  Future<void> saveQr() async {
    final p = await SharedPreferences.getInstance();
    await p.setString('qr_raw', qrCtl.text.trim());
    final id = QrIdentity.parse(qrCtl.text);
    setState(() {
      identity = id;
      qrMessage = qrCtl.text.trim().isEmpty
          ? ''
          : (id == null ? 'QR metni tanınmadı' : 'Sensör: ${id.shortView}');
    });
  }

  bool isMatch(ScanResult r) =>
      identity != null && identity!.matchesAdvertisedName(r.device.platformName);

  Future<void> scan() async {
    setState(() => scanning = true);
    await FlutterBluePlus.startScan(timeout: const Duration(seconds: 12));
    await Future.delayed(const Duration(seconds: 12));
    if (mounted) setState(() => scanning = false);
  }

  @override
  void dispose() {
    sub?.cancel();
    FlutterBluePlus.stopScan();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sorted = [...results]..sort((a, b) {
        final ma = isMatch(a) ? 0 : 1;
        final mb = isMatch(b) ? 0 : 1;
        if (ma != mb) return ma.compareTo(mb);
        return b.rssi.compareTo(a.rssi);
      });
    return Scaffold(
      appBar: AppBar(title: const Text('Juggluco4iOS')),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
          child: TextField(
            controller: qrCtl,
            maxLines: 2,
            decoration: const InputDecoration(
              labelText: 'Sensör QR metni (kutudaki QR, kopyala-yapıştır)',
              border: OutlineInputBorder(),
            ),
            onChanged: (_) => saveQr(),
          ),
        ),
        if (qrMessage.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Align(alignment: Alignment.centerLeft, child: Text(qrMessage)),
          ),
        Padding(
          padding: const EdgeInsets.all(12),
          child: ElevatedButton(
            onPressed: scanning ? null : scan,
            child: Text(scanning ? 'Taranıyor...' : 'Taramayı Başlat'),
          ),
        ),
        Expanded(
          child: ListView(
            children: sorted
                .map((r) => ListTile(
                      leading: Icon(isMatch(r) ? Icons.check_circle : Icons.bluetooth,
                          color: isMatch(r) ? Colors.green : null),
                      title: Text(r.device.platformName),
                      subtitle: Text(
                          '${isMatch(r) ? "QR ile eşleşti  |  " : ""}${r.device.remoteId}  |  RSSI ${r.rssi}'),
                      onTap: () {
                        FlutterBluePlus.stopScan();
                        Navigator.push(
                            context,
                            MaterialPageRoute(
                                builder: (_) => SensorPage(device: r.device)));
                      },
                    ))
                .toList(),
          ),
        ),
      ]),
    );
  }
}

class SensorPage extends StatefulWidget {
  final BluetoothDevice device;
  const SensorPage({super.key, required this.device});
  @override
  State<SensorPage> createState() => _SensorPageState();
}

class _SensorPageState extends State<SensorPage> {
  final List<String> log = [];
  final macCtl = TextEditingController();
  final nsUrlCtl = TextEditingController();
  final nsSecretCtl = TextEditingController();
  bool nsEnabled = false;
  int lastUploadedIndex = 0;
  StreamSubscription<List<int>>? dataSub;
  BluetoothCharacteristic? writeChar;
  int lastIndex = 1;
  bool running = false;

  @override
  void initState() {
    super.initState();
    loadPrefs();
  }

  Future<void> loadPrefs() async {
    final p = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      nsUrlCtl.text = p.getString('ns_url') ?? '';
      nsSecretCtl.text = p.getString('ns_secret') ?? '';
      macCtl.text = p.getString('mac') ?? '';
      nsEnabled = p.getBool('ns_enabled') ?? false;
    });
  }

  Future<void> savePrefs() async {
    final p = await SharedPreferences.getInstance();
    await p.setString('ns_url', nsUrlCtl.text.trim());
    await p.setString('ns_secret', nsSecretCtl.text);
    await p.setString('mac', macCtl.text.trim());
    await p.setBool('ns_enabled', nsEnabled);
  }

  Future<void> uploadEntries(List<V120Entry> entries) async {
    if (!nsEnabled) return;
    final fresh = entries.where((e) => e.index > lastUploadedIndex).toList();
    if (fresh.isEmpty) return;
    final err = await NightscoutUploader(nsUrlCtl.text, nsSecretCtl.text).upload(fresh);
    if (err == null) {
      for (final e in fresh) {
        if (e.index > lastUploadedIndex) lastUploadedIndex = e.index;
      }
      add('Nightscout: ${fresh.length} kayıt yüklendi');
    } else {
      add('Nightscout HATASI: $err');
    }
  }

  void add(String s) {
    final t = DateTime.now().toIso8601String().substring(11, 19);
    if (mounted) setState(() => log.add('$t $s'));
  }

  List<int>? parseMac(String text) {
    final parts = text.trim().split(':');
    if (parts.length != 6) return null;
    try {
      return parts.map((p) => int.parse(p, radix: 16)).toList();
    } catch (_) {
      return null;
    }
  }

  Future<void> send(Uint8List data, String label) async {
    final c = writeChar;
    if (c == null) return;
    add('-> $label  ${SibionicsProtocol.hex(data)}');
    try {
      final noResp = c.properties.writeWithoutResponse && !c.properties.write;
      await c.write(data, withoutResponse: noResp);
    } catch (e) {
      add('YAZMA HATASI: $e');
    }
  }

  Future<void> start() async {
    if (running) return;
    await savePrefs();
    setState(() => running = true);
    try {
      final mac = parseMac(macCtl.text);
      add(mac == null ? 'MAC yok: sıfırlarla denenecek' : 'MAC kullanılıyor: ${macCtl.text}');
      final key = SibionicsProtocol.deriveSessionKey();
      if (key == null) {
        add('HATA: oturum anahtarı üretilemedi');
        return;
      }
      add('Bağlanılıyor...');
      await widget.device.connect(timeout: const Duration(seconds: 20));
      add('Bağlandı, servisler aranıyor');
      final services = await widget.device.discoverServices();
      BluetoothCharacteristic? notify;
      for (final s in services) {
        add('servis ${s.uuid}');
        if (s.uuid == Guid('ff30')) {
          for (final c in s.characteristics) {
            add('  karakteristik ${c.uuid}');
            if (c.uuid == Guid('ff31')) notify = c;
            if (c.uuid == Guid('ff32')) writeChar = c;
          }
        }
      }
      if (notify == null || writeChar == null) {
        add('HATA: FF30/FF31/FF32 bulunamadı (bu Sibionics sensörü olmayabilir)');
        return;
      }
      await notify.setNotifyValue(true);
      dataSub = notify.onValueReceived.listen(onData);
      widget.device.cancelWhenDisconnected(dataSub!);
      add('Bildirimler açık, kimlik doğrulama gönderiliyor');
      await send(SibionicsProtocol.buildAuthPacket(mac, key), 'auth');
    } catch (e) {
      add('HATA: $e');
    } finally {
      if (mounted) setState(() => running = false);
    }
  }

  void onData(List<int> raw) {
    final bytes = Uint8List.fromList(raw);
    add('<- ${SibionicsProtocol.hex(bytes)}');
    final r = SibionicsProtocol.parseV120(bytes);
    if (r.authRequired) {
      add('Sensör kimlik doğrulama istiyor');
    } else if (r.checksumError) {
      add('Checksum hatası');
    } else if (r.handshake != null) {
      add('Yanıt: ${r.handshake}');
      switch (r.handshake!) {
        case ResponseType.authAccepted:
          add('*** KİMLİK DOĞRULAMA KABUL EDİLDİ ***');
          send(SibionicsProtocol.buildActivationPacket(), 'activation');
          break;
        case ResponseType.timeSyncNeeded:
          send(SibionicsProtocol.buildTimeSyncPacket(), 'time-sync');
          break;
        case ResponseType.dataRequested:
          send(SibionicsProtocol.buildDataRequestPacket(lastIndex), 'data-request');
          break;
        case ResponseType.streamingReady:
          add('Akış hazır');
          break;
      }
    } else if (r.entries != null) {
      for (final e in r.entries!) {
        add('KAYIT #${e.index}: ${e.rawMmol.toStringAsFixed(1)} mmol/L '
            '(${e.rawMgdl.toStringAsFixed(0)} mg/dL) sıcaklık ${e.temperatureC}C '
            'trend ${e.trendCode} ${e.isLive ? "CANLI" : "geçmiş"}');
        if (e.index > lastIndex) lastIndex = e.index;
      }
      uploadEntries(r.entries!);
    } else if (r.unknown != null) {
      add('Bilinmeyen paket (çözülmüş): ${SibionicsProtocol.hex(r.unknown!)}');
    }
  }

  @override
  void dispose() {
    dataSub?.cancel();
    widget.device.disconnect();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.device.platformName),
        actions: [
          IconButton(
            icon: const Icon(Icons.copy),
            tooltip: 'Log kopyala',
            onPressed: () => Clipboard.setData(ClipboardData(text: log.join('\n'))),
          ),
        ],
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.all(8),
          child: TextField(
            controller: macCtl,
            decoration: const InputDecoration(
              labelText: 'MAC (isteğe bağlı) AA:BB:CC:DD:EE:FF',
              border: OutlineInputBorder(),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: TextField(
            controller: nsUrlCtl,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
              labelText: 'Nightscout adresi (https://...)',
              border: OutlineInputBorder(),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(8),
          child: TextField(
            controller: nsSecretCtl,
            obscureText: true,
            decoration: const InputDecoration(
              labelText: 'API_SECRET',
              border: OutlineInputBorder(),
            ),
          ),
        ),
        SwitchListTile(
          dense: true,
          title: const Text("Nightscout'a yükle"),
          value: nsEnabled,
          onChanged: (v) => setState(() => nsEnabled = v),
        ),
        ElevatedButton(
          onPressed: running ? null : start,
          child: const Text('Bağlan ve Doğrula'),
        ),
        Expanded(
          child: ListView.builder(
            itemCount: log.length,
            itemBuilder: (_, i) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              child: Text(log[i], style: const TextStyle(fontSize: 11, fontFamily: 'Courier')),
            ),
          ),
        ),
      ]),
    );
  }
}
