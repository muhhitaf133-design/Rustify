import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'storage_service.dart';

/// SHA-256 ringkas untuk PKCE (tanpa paket tambahan).
List<int> sha256(List<int> input) {
  const k = [
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1,
    0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
    0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786,
    0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147,
    0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
    0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b,
    0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a,
    0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
    0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
  ];
  const mask = 0xffffffff;
  int rot(int x, int n) => ((x >> n) | (x << (32 - n))) & mask;

  final size = ((input.length + 9 + 63) ~/ 64) * 64;
  final data = Uint8List(size)..setAll(0, input);
  data[input.length] = 0x80;
  ByteData.sublistView(data).setUint64(size - 8, input.length * 8);

  final h = [
    0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, //
    0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
  ];
  final w = List<int>.filled(64, 0);
  final view = ByteData.sublistView(data);
  for (var chunk = 0; chunk < size; chunk += 64) {
    for (var i = 0; i < 64; i++) {
      if (i < 16) {
        w[i] = view.getUint32(chunk + i * 4);
      } else {
        final a = w[i - 15], b = w[i - 2];
        w[i] = (w[i - 16] +
                (rot(a, 7) ^ rot(a, 18) ^ (a >> 3)) +
                w[i - 7] +
                (rot(b, 17) ^ rot(b, 19) ^ (b >> 10))) &
            mask;
      }
    }
    final v = List<int>.of(h);
    for (var i = 0; i < 64; i++) {
      final e = v[4], a = v[0];
      final t1 = (v[7] +
              (rot(e, 6) ^ rot(e, 11) ^ rot(e, 25)) +
              ((e & v[5]) ^ (~e & v[6])) +
              k[i] +
              w[i]) &
          mask;
      final t2 = ((rot(a, 2) ^ rot(a, 13) ^ rot(a, 22)) +
              ((a & v[1]) ^ (a & v[2]) ^ (v[1] & v[2]))) &
          mask;
      v.removeLast();
      v.insert(0, (t1 + t2) & mask);
      v[4] = (v[4] + t1) & mask;
    }
    for (var i = 0; i < 8; i++) {
      h[i] = (h[i] + v[i]) & mask;
    }
  }
  return [
    for (final x in h) ...[x >> 24, (x >> 16) & 255, (x >> 8) & 255, x & 255]
  ];
}

String pkceChallenge(String verifier) =>
    base64UrlEncode(sha256(ascii.encode(verifier))).replaceAll('=', '');

class SpotifyPlaylistInfo {
  final String id, name, image;
  final int? total;
  const SpotifyPlaylistInfo(this.id, this.name, this.image, this.total);
}

/// Login resmi Spotify (Authorization Code + PKCE).
class SpotifyAuth {
  static const redirectUri = 'http://127.0.0.1:8888/callback';
  static const _scopes =
      'playlist-read-private playlist-read-collaborative user-library-read';
  static const _idKey = 'spotify_client_id';
  static const _refreshKey = 'spotify_refresh';

  final StorageService storage;
  SpotifyAuth(this.storage);

  String? _access;
  DateTime _expires = DateTime(0);
  String _verifier = '', _state = '';

  String get clientId =>
      (storage.settingsBox.get(_idKey) as String?)?.trim() ?? '';
  bool get loggedIn =>
      (storage.settingsBox.get(_refreshKey) as String?)?.isNotEmpty ?? false;

  Future<void> saveClientId(String id) =>
      storage.saveSetting(_idKey, id.trim());

  static String _random(int length) {
    const chars =
        'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
    final r = Random.secure();
    return List.generate(length, (_) => chars[r.nextInt(chars.length)]).join();
  }

  Uri authorizeUrl() {
    _verifier = _random(64);
    _state = _random(16);
    return Uri.https('accounts.spotify.com', '/authorize', {
      'client_id': clientId,
      'response_type': 'code',
      'redirect_uri': redirectUri,
      'scope': _scopes,
      'state': _state,
      'code_challenge_method': 'S256',
      'code_challenge': pkceChallenge(_verifier),
    });
  }

  Future<void> finishLogin(Uri callback) async {
    final q = callback.queryParameters;
    if (q['state'] != _state || q['code'] == null) {
      throw Exception('Login dibatalkan (${q['error'] ?? 'tidak valid'})');
    }
    await _token({
      'grant_type': 'authorization_code',
      'code': q['code']!,
      'redirect_uri': redirectUri,
      'code_verifier': _verifier,
    });
  }

  Future<void> logout() async {
    _access = null;
    await storage.saveSetting(_refreshKey, '');
  }

  Future<String> accessToken() async {
    if (_access != null && DateTime.now().isBefore(_expires)) return _access!;
    await _token({
      'grant_type': 'refresh_token',
      'refresh_token': storage.settingsBox.get(_refreshKey) as String? ?? '',
    });
    return _access!;
  }

  Future<void> _token(Map<String, String> form) async {
    final (status, body) = await _send(
      Uri.https('accounts.spotify.com', '/api/token'),
      form: {...form, 'client_id': clientId},
    );
    if (status != 200) {
      if (body['error'] == 'invalid_grant') await logout();
      throw Exception(
          'Spotify menolak login: ${body['error_description'] ?? status}');
    }
    _access = body['access_token'] as String;
    _expires = DateTime.now()
        .add(Duration(seconds: (body['expires_in'] as num).toInt() - 60));
    final refresh = body['refresh_token'] as String?;
    if (refresh != null) await storage.saveSetting(_refreshKey, refresh);
  }

  static Future<(int, Map)> _send(Uri url,
      {Map<String, String>? form, String? bearer}) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
    try {
      final req = await client.openUrl(form == null ? 'GET' : 'POST', url);
      if (bearer != null) req.headers.set('Authorization', 'Bearer $bearer');
      if (form != null) {
        req.headers
            .set('Content-Type', 'application/x-www-form-urlencoded');
        req.write(Uri(queryParameters: form).query);
      }
      final res = await req.close().timeout(const Duration(seconds: 20));
      final text = await res.transform(utf8.decoder).join();
      Map body = const {};
      try {
        body = jsonDecode(text) as Map;
      } catch (_) {
        if (res.statusCode == 200) rethrow;
        body = {'error_description': text};
      }
      return (res.statusCode, body);
    } finally {
      client.close(force: true);
    }
  }

  Future<List<SpotifyPlaylistInfo>> playlists() async {
    final out = <SpotifyPlaylistInfo>[];
    Uri? next = Uri.https('api.spotify.com', '/v1/me/playlists', {'limit': '50'});
    while (next != null && out.length < 1000) {
      final (status, body) = await _send(next, bearer: await accessToken());
      if (status == 403) {
        throw Exception('Ditolak Spotify (403). Pemilik Client ID harus '
            'Premium, dan email akun ini harus ada di User Management.');
      }
      if (status != 200) throw Exception('Spotify menjawab $status');
      out.addAll(parsePlaylists(body));
      final n = body['next'] as String?;
      next = n == null ? null : Uri.parse(n);
    }
    return out;
  }

  static List<SpotifyPlaylistInfo> parsePlaylists(Map body) => [
        for (final p in (body['items'] as List? ?? const []))
          if (p is Map && p['id'] != null)
            SpotifyPlaylistInfo(
              '${p['id']}',
              '${p['name'] ?? 'Tanpa nama'}',
              (p['images'] as List?)?.isNotEmpty == true
                  ? '${(p['images'] as List).first['url']}'
                  : '',
              ((p['items'] ?? p['tracks']) as Map?)?['total'] as int?,
            ),
      ];
}
