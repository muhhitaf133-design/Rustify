import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

class TvChannel {
  final String name, url, group;
  final Map<String, String> headers;
  final String id; // tvg-id, untuk mencocokkan jadwal
  const TvChannel(this.name, this.url, this.group, this.headers,
      [this.id = '']);
}

/// Daftar siaran publik dari proyek iptv-org, plus daftar M3U milik pengguna.
const Map<String, String> tvSources = {
  'Indonesia': 'https://iptv-org.github.io/iptv/countries/id.m3u',
  'Berita': 'https://iptv-org.github.io/iptv/categories/news.m3u',
  'Anak': 'https://iptv-org.github.io/iptv/categories/kids.m3u',
  'Musik': 'https://iptv-org.github.io/iptv/categories/music.m3u',
  'Religi': 'https://iptv-org.github.io/iptv/categories/religious.m3u',
  'Dokumenter': 'https://iptv-org.github.io/iptv/categories/documentary.m3u',
};

/// Stasiun nasional: dibuka lewat aplikasi/situs resmi pemegang siaran.
const officialSource = 'Nasional';
const officialChannels = <TvChannel>[
  TvChannel('tvOne', 'https://m.youtube.com/c/tvonenews/live', 'YouTube resmi, tanpa login', {}),
  TvChannel('Kompas TV', 'https://m.youtube.com/@kompastv/live', 'YouTube resmi, tanpa login', {}),
  TvChannel('Metro TV', 'https://m.youtube.com/@metrotvnews/live', 'YouTube resmi, tanpa login', {}),
  TvChannel('CNN Indonesia', 'https://m.youtube.com/@CNNindonesiaOfficial/live', 'YouTube resmi, tanpa login', {}),
  TvChannel('TVRI Nasional', 'https://m.youtube.com/@TVRINasional/live', 'YouTube resmi, tanpa login', {}),
  TvChannel('SCTV', 'https://www.vidio.com/live/204-sctv', 'Vidio', {}),
  TvChannel('Indosiar', 'https://www.vidio.com/live/205-indosiar', 'Vidio', {}),
  TvChannel('RCTI', 'https://www.rctiplus.com/tv/rcti', 'RCTI+', {}),
  TvChannel('MNCTV', 'https://www.rctiplus.com/tv/mnctv', 'RCTI+', {}),
  TvChannel('GTV', 'https://www.rctiplus.com/tv/gtv', 'RCTI+', {}),
  TvChannel('iNews', 'https://www.rctiplus.com/tv/inews', 'RCTI+', {}),
  TvChannel('Trans TV', 'https://www.transtv.co.id/live', 'Situs resmi', {}),
  TvChannel('Trans7', 'https://www.trans7.co.id/live-streaming', 'Situs resmi', {}),
  TvChannel('ANTV', 'https://www.antvklik.com', 'Situs resmi', {}),
];

List<TvChannel> parseM3u(String text, {int limit = 600}) {
  final out = <TvChannel>[];
  String? name;
  var group = '';
  var id = '';
  var headers = <String, String>{};
  for (var line in const LineSplitter().convert(text)) {
    line = line.trim();
    if (line.startsWith('#EXTINF')) {
      headers = {};
      // Nama ada setelah koma pertama di luar tanda kutip.
      var quoted = false;
      name = null;
      for (var i = 0; i < line.length; i++) {
        if (line[i] == '"') quoted = !quoted;
        if (line[i] == ',' && !quoted) {
          name = line.substring(i + 1).trim();
          break;
        }
      }
      id = RegExp(r'tvg-id="([^"]*)"').firstMatch(line)?[1] ?? '';
      group = RegExp(r'group-title="([^"]*)"').firstMatch(line)?[1] ?? '';
    } else if (line.startsWith('#EXTVLCOPT:http-user-agent=')) {
      headers['User-Agent'] = line.substring(line.indexOf('=') + 1);
    } else if (line.startsWith('#EXTVLCOPT:http-referrer=')) {
      headers['Referer'] = line.substring(line.indexOf('=') + 1);
    } else if (line.isNotEmpty && !line.startsWith('#')) {
      if (name != null && line.startsWith('http')) {
        out.add(TvChannel(name, line, group, headers, id));
        if (out.length >= limit) break;
      }
      name = null;
      headers = {};
    }
  }
  return out;
}

final _cache = <String, List<TvChannel>>{};

Future<List<TvChannel>> loadChannels(String url) async {
  final cached = _cache[url];
  if (cached != null) return cached;
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    final res = await (await client.getUrl(Uri.parse(url))).close();
    if (res.statusCode != 200) {
      throw HttpException('Server menjawab ${res.statusCode}');
    }
    final text = await res
        .transform(const Utf8Decoder(allowMalformed: true))
        .join()
        .timeout(const Duration(seconds: 30));
    // Dibaca di isolate terpisah agar tampilan tidak tersendat.
    final list = await Isolate.run(() => parseM3u(text));
    if (list.isNotEmpty) _cache[url] = list;
    return list;
  } finally {
    client.close(force: true);
  }
}

/// Favorit di atas, siaran yang gagal di bawah, sisanya urutan asli.
List<TvChannel> sortChannels(
    List<TvChannel> list, Set<String> favorites, Set<String> dead) {
  int rank(TvChannel c) => dead.contains(c.url)
      ? 2
      : favorites.contains(c.url)
          ? 0
          : 1;
  return [
    for (var r = 0; r < 3; r++) ...list.where((c) => rank(c) == r),
  ];
}

/// Siaran yang gagal diputar, hanya diingat selama aplikasi terbuka.
final deadChannels = <String>{};

/// Timer tidur yang berlaku untuk semua pemutar siaran.
class TvSleep {
  static int minutes = 0;
  static DateTime? _until;

  static void cycle() {
    const steps = [0, 30, 60, 90];
    minutes = steps[(steps.indexOf(minutes) + 1) % steps.length];
    _until = minutes == 0
        ? null
        : DateTime.now().add(Duration(minutes: minutes));
  }

  /// Sisa waktu, atau null jika timer mati/sudah lewat.
  static Duration? get left {
    final d = _until?.difference(DateTime.now());
    if (d == null || d <= Duration.zero) {
      minutes = 0;
      _until = null;
      return null;
    }
    return d;
  }

  static void done() {
    minutes = 0;
    _until = null;
  }

  static String get label =>
      left == null ? 'Timer tidur: mati' : 'Timer tidur: $minutes menit';
}
