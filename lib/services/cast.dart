import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// Protokol Google Cast (CASTV2) murni Dart, tanpa SDK tambahan.
class CastDevice {
  final String name, host;
  final int port;
  const CastDevice(this.name, this.host, this.port);
}

/* ---------- Pencarian lewat mDNS ---------- */

const _service = '_googlecast._tcp.local';

Uint8List mdnsQuery() {
  final b = BytesBuilder()..add([0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0]);
  for (final label in _service.split('.')) {
    b
      ..addByte(label.length)
      ..add(ascii.encode(label));
  }
  b.add([0, 0, 12, 0x80, 1]); // PTR, minta jawaban unicast
  return b.toBytes();
}

/// Baca jawaban mDNS: nama ramah dari TXT "fn=", port dari SRV.
CastDevice? parseMdns(Uint8List d, String from) {
  try {
    int u16(int i) => (d[i] << 8) | d[i + 1];
    int skipName(int i) {
      while (d[i] != 0) {
        if (d[i] & 0xC0 == 0xC0) return i + 2;
        i += d[i] + 1;
      }
      return i + 1;
    }

    var i = 12;
    for (var q = 0; q < u16(4); q++) {
      i = skipName(i) + 4;
    }
    String? name;
    var port = 8009;
    var isCast = false;
    final records = u16(6) + u16(8) + u16(10);
    for (var r = 0; r < records; r++) {
      i = skipName(i);
      final type = u16(i), length = u16(i + 8), start = i + 10;
      if (type == 16) {
        for (var p = start; p < start + length; p += d[p] + 1) {
          final s = utf8.decode(d.sublist(p + 1, p + 1 + d[p]),
              allowMalformed: true);
          if (s.startsWith('fn=')) {
            name = s.substring(3);
            isCast = true;
          }
        }
      } else if (type == 33) {
        port = u16(start + 4);
      }
      i = start + length;
    }
    return isCast ? CastDevice(name!, from, port) : null;
  } catch (_) {
    return null;
  }
}

Future<List<CastDevice>> discoverCast(
    {Duration wait = const Duration(seconds: 4)}) async {
  final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
  final found = <String, CastDevice>{};
  socket.listen((event) {
    if (event != RawSocketEvent.read) return;
    final packet = socket.receive();
    if (packet == null) return;
    final device = parseMdns(packet.data, packet.address.address);
    if (device != null) found['${device.host}:${device.port}'] = device;
  });
  final query = mdnsQuery();
  final target = InternetAddress('224.0.0.251');
  try {
    for (var n = 0; n < 3; n++) {
      socket.send(query, target, 5353);
      await Future.delayed(wait ~/ 3);
    }
  } finally {
    socket.close();
  }
  return found.values.toList();
}

/* ---------- Pesan protobuf CastMessage ---------- */

List<int> _varint(int v) {
  final out = <int>[];
  while (v > 0x7F) {
    out.add((v & 0x7F) | 0x80);
    v >>= 7;
  }
  return out..add(v);
}

Uint8List encodeCast(
    String source, String destination, String namespace, String payload) {
  final body = BytesBuilder()..add([0x08, 0]);
  void field(int number, String value) {
    final bytes = utf8.encode(value);
    body
      ..addByte((number << 3) | 2)
      ..add(_varint(bytes.length))
      ..add(bytes);
  }

  field(2, source);
  field(3, destination);
  field(4, namespace);
  body.add([0x28, 0]);
  field(6, payload);
  final data = body.toBytes();
  final header = ByteData(4)..setUint32(0, data.length);
  return (BytesBuilder()
        ..add(header.buffer.asUint8List())
        ..add(data))
      .toBytes();
}

/// Kembalikan field teks (nomor -> isi) dari satu CastMessage.
Map<int, String> decodeCast(Uint8List d) {
  final out = <int, String>{};
  var i = 0;
  int varint() {
    var v = 0, shift = 0;
    while (true) {
      final b = d[i++];
      v |= (b & 0x7F) << shift;
      if (b < 0x80) return v;
      shift += 7;
    }
  }

  while (i < d.length) {
    final tag = varint();
    if (tag & 7 == 0) {
      varint();
    } else {
      final length = varint();
      out[tag >> 3] =
          utf8.decode(d.sublist(i, i + length), allowMalformed: true);
      i += length;
    }
  }
  return out;
}

/* ---------- Sesi ---------- */

const _nsConnection = 'urn:x-cast:com.google.cast.tp.connection';
const _nsHeartbeat = 'urn:x-cast:com.google.cast.tp.heartbeat';
const _nsReceiver = 'urn:x-cast:com.google.cast.receiver';
const _nsMedia = 'urn:x-cast:com.google.cast.media';
const _mediaApp = 'CC1AD845'; // Default Media Receiver

class CastSession {
  CastSession._(this._socket);
  final Socket _socket;
  final _ready = Completer<void>();
  var _buffer = <int>[];
  Timer? _ping;
  String? _transport, _appSession;
  int? _mediaSession;
  int _request = 0, _loadRequest = 0;
  bool _closed = false;

  /// Alamat ponsel di jaringan yang sama dengan penerima.
  String get localAddress => _socket.address.address;

  /// [remote]: perubahan datang dari TV, bukan balasan perintah kita.
  void Function(String state, double seconds, String? idleReason, bool remote)?
      onStatus;
  void Function()? onClosed;

  static Future<CastSession> connect(CastDevice device,
      {bool secure = true}) async {
    const timeout = Duration(seconds: 8);
    // Perangkat Cast memakai sertifikat buatan sendiri.
    final socket = secure
        ? await SecureSocket.connect(device.host, device.port,
            timeout: timeout, onBadCertificate: (_) => true)
        : await Socket.connect(device.host, device.port, timeout: timeout);
    final session = CastSession._(socket);
    socket.listen(session._onData,
        onDone: session.close, onError: (_) => session.close());
    session._send('receiver-0', _nsConnection, {'type': 'CONNECT'});
    session._send('receiver-0', _nsReceiver,
        {'type': 'LAUNCH', 'appId': _mediaApp, 'requestId': ++session._request});
    session._ping = Timer.periodic(const Duration(seconds: 5),
        (_) => session._send('receiver-0', _nsHeartbeat, {'type': 'PING'}));
    try {
      await session._ready.future.timeout(const Duration(seconds: 15));
    } catch (_) {
      session.close();
      rethrow;
    }
    return session;
  }

  void _send(String destination, String ns, Map<String, Object?> payload) {
    if (_closed) return;
    try {
      _socket.add(
          encodeCast('sender-0', destination, ns, jsonEncode(payload)));
    } catch (_) {
      close();
    }
  }

  void _onData(Uint8List chunk) {
    _buffer.addAll(chunk);
    while (_buffer.length >= 4) {
      final size = ByteData.sublistView(Uint8List.fromList(_buffer), 0, 4)
          .getUint32(0);
      if (size > 1 << 20) return close();
      if (_buffer.length < 4 + size) return;
      final message =
          decodeCast(Uint8List.fromList(_buffer.sublist(4, 4 + size)));
      _buffer = _buffer.sublist(4 + size);
      try {
        _handle(message[4] ?? '', jsonDecode(message[6] ?? '{}') as Map,
            message[2] ?? 'receiver-0');
      } catch (_) {}
    }
  }

  void _handle(String ns, Map data, String source) {
    final type = data['type'];
    if (ns == _nsHeartbeat && type == 'PING') {
      _send(source, _nsHeartbeat, {'type': 'PONG'});
    } else if (ns == _nsReceiver && type == 'RECEIVER_STATUS') {
      final apps = (data['status']?['applications'] as List?) ?? const [];
      final app = apps.cast<Map>().where((a) => a['appId'] == _mediaApp);
      if (app.isEmpty) {
        // Aplikasi ditutup dari TV.
        if (_transport != null) close();
        return;
      }
      _appSession = app.first['sessionId'] as String?;
      if (_transport == null) {
        _transport = app.first['transportId'] as String;
        _send(_transport!, _nsConnection, {'type': 'CONNECT'});
        _ready.complete();
      }
    } else if (ns == _nsMedia && type == 'MEDIA_STATUS') {
      final list = data['status'] as List?;
      if (list == null || list.isEmpty) return;
      final s = list.first as Map;
      final answersLoad = data['requestId'] == _loadRequest;
      if (answersLoad) _mediaSession = s['mediaSessionId'] as int?;
      if (_mediaSession == null || s['mediaSessionId'] != _mediaSession) return;
      onStatus?.call(s['playerState'] as String? ?? '',
          (s['currentTime'] as num?)?.toDouble() ?? 0,
          s['idleReason'] as String?, data['requestId'] == 0);
    } else if (type == 'CLOSE') {
      close();
    }
  }

  void load(String url, String contentType,
      {required String title,
      required String artist,
      String art = '',
      double start = 0}) {
    _mediaSession = null;
    _loadRequest = ++_request;
    _send(_transport!, _nsMedia, {
      'type': 'LOAD',
      'requestId': _loadRequest,
      'autoplay': true,
      'currentTime': start,
      'media': {
        'contentId': url,
        'contentType': contentType,
        'streamType': 'BUFFERED',
        'metadata': {
          'metadataType': 3,
          'title': title,
          'artist': artist,
          if (art.startsWith('http'))
            'images': [
              {'url': art}
            ],
        },
      },
    });
  }

  void _media(String type, [Map<String, Object?> extra = const {}]) {
    if (_transport == null || _mediaSession == null) return;
    _send(_transport!, _nsMedia, {
      'type': type,
      'mediaSessionId': _mediaSession,
      'requestId': ++_request,
      ...extra,
    });
  }

  void play() => _media('PLAY');
  void pause() => _media('PAUSE');
  void seek(Duration position) =>
      _media('SEEK', {'currentTime': position.inMilliseconds / 1000});

  void setVolume(double level) => _send('receiver-0', _nsReceiver, {
        'type': 'SET_VOLUME',
        'volume': {'level': level.clamp(0.0, 1.0)},
        'requestId': ++_request,
      });

  /// Hentikan aplikasi penerima lalu putuskan.
  void stop() {
    if (_appSession != null) {
      _send('receiver-0', _nsReceiver, {
        'type': 'STOP',
        'sessionId': _appSession,
        'requestId': ++_request,
      });
    }
    close();
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _ping?.cancel();
    _socket.flush().catchError((_) {}).whenComplete(_socket.destroy);
    onClosed?.call();
  }
}

/* ---------- Penerus audio di jaringan lokal ---------- */

/// TV tidak bisa membuka alamat 127.0.0.1 milik ponsel, jadi audio diteruskan
/// lewat server kecil dengan alamat acak. Hanya lagu yang sedang diputar.
class CastMediaServer {
  HttpServer? _server;
  final _client = HttpClient();
  final _token =
      List.generate(16, (_) => Random.secure().nextInt(36).toRadixString(36))
          .join();
  Uri? _source;
  Map<String, String> _headers = const {};
  int _version = 0;

  Future<String> publish(
      String host, Uri source, Map<String, String> headers) async {
    _source = source;
    _headers = headers;
    final server = _server ??=
        await HttpServer.bind(InternetAddress.anyIPv4, 0)
          ..listen(_serve);
    return 'http://$host:${server.port}/$_token/${++_version}';
  }

  static String typeOf(Uri source) {
    final path = source.path.toLowerCase();
    if (path.endsWith('.mp3')) return 'audio/mpeg';
    if (path.endsWith('.webm') || source.query.contains('audio%2Fwebm')) {
      return 'audio/webm';
    }
    return 'audio/mp4';
  }

  Future<void> _serve(HttpRequest request) async {
    final response = request.response;
    try {
      final source = _source;
      if (source == null || !request.uri.path.startsWith('/$_token/')) {
        response.statusCode = HttpStatus.notFound;
        return;
      }
      response.headers.set('Access-Control-Allow-Origin', '*');
      final range = request.headers.value('range');
      if (source.scheme == 'file') {
        final file = File.fromUri(source);
        final total = await file.length();
        var start = 0, end = total - 1;
        final m = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(range ?? '');
        if (m != null) {
          start = int.parse(m[1]!);
          if (m[2]!.isNotEmpty) end = min(end, int.parse(m[2]!));
          if (start > end) {
            response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
            return;
          }
          response.statusCode = HttpStatus.partialContent;
          response.headers
              .set('Content-Range', 'bytes $start-$end/$total');
        }
        response.headers
          ..set('Content-Type', typeOf(source))
          ..set('Accept-Ranges', 'bytes');
        response.contentLength = end - start + 1;
        if (request.method != 'HEAD') {
          await response.addStream(file.openRead(start, end + 1));
        }
      } else {
        final upstream = await _client.openUrl(request.method, source);
        _headers.forEach(upstream.headers.set);
        if (range != null) upstream.headers.set('Range', range);
        final result = await upstream.close();
        response.statusCode = result.statusCode;
        for (final name in [
          'content-type',
          'content-range',
          'accept-ranges'
        ]) {
          final value = result.headers.value(name);
          if (value != null) response.headers.set(name, value);
        }
        if (result.contentLength >= 0) {
          response.contentLength = result.contentLength;
        }
        await response.addStream(result);
      }
    } catch (_) {
      // Penerima sering memutus koneksi saat pindah posisi.
    } finally {
      await response.close().catchError((_) {});
    }
  }

  Future<void> close() async {
    await _server?.close(force: true);
    _server = null;
    _source = null;
  }
}
