import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

/// URL jadwal TV Indonesia publik (otomatis, tanpa perlu konfigurasi manual).
const String defaultEpgUrl =
    'https://epgshare01.online/epgshare01/epg_ripper_ID1.xml.gz';

class Show {
  final String title;
  final DateTime start, stop;
  const Show(this.title, this.start, this.stop);
}

/// Kunci pencocokan: nama/ID tanpa resolusi, akhiran @, spasi, dan tanda baca.
String epgKey(String s) => s
    .toLowerCase()
    .split('@')
    .first
    .replaceAll(RegExp(r'\(.*?\)|\[.*?\]'), '')
    .replaceAll(RegExp(r'[^a-z0-9]'), '');

DateTime? parseXmltvTime(String s) {
  final m = RegExp(r'^(\d{4})(\d\d)(\d\d)(\d\d)(\d\d)(\d\d)?\s*([+-]\d{4})?')
      .firstMatch(s);
  if (m == null) return null;
  int n(int i) => int.parse(m[i] ?? '0');
  var t = DateTime.utc(n(1), n(2), n(3), n(4), n(5), n(6));
  final zone = m[7];
  if (zone != null) {
    final offset = Duration(
        hours: int.parse(zone.substring(1, 3)),
        minutes: int.parse(zone.substring(3)));
    t = zone[0] == '+' ? t.subtract(offset) : t.add(offset);
  }
  return t.toLocal();
}

String _unescape(String s) => s
    .replaceAll('<![CDATA[', '')
    .replaceAll(']]>', '')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&apos;', "'")
    .replaceAll('&#39;', "'")
    .replaceAll('&amp;', '&')
    .trim();

/// Membaca XMLTV sepotong demi sepotong; hanya menyimpan acara yang relevan
/// untuk siaran yang diminta, agar hemat RAM.
class XmltvReader {
  XmltvReader(this.wanted, this.now);
  final Set<String> wanted;
  final DateTime now;
  final Map<String, List<Show>> shows = {};
  final _idToKey = <String, String>{};
  var _buffer = '';

  static final _element =
      RegExp(r'<(channel|programme)\b([^>]*?)(?:/>|>(.*?)</\1>)', dotAll: true);

  String? _attr(String attrs, String name) =>
      RegExp('\\b$name="([^"]*)"').firstMatch(attrs)?[1];

  void add(String chunk) {
    _buffer += chunk;
    var end = 0;
    for (final m in _element.allMatches(_buffer)) {
      end = m.end;
      final attrs = m[2]!, body = m[3] ?? '';
      if (m[1] == 'channel') {
        final id = _attr(attrs, 'id');
        if (id == null) continue;
        final idKey = epgKey(id);
        if (wanted.contains(idKey)) _idToKey[id] = idKey;
        for (final n
            in RegExp(r'<display-name[^>]*>(.*?)</display-name>', dotAll: true)
                .allMatches(body)) {
          final key = epgKey(_unescape(n[1]!));
          if (wanted.contains(key)) _idToKey[id] = key;
        }
        continue;
      }
      final id = _attr(attrs, 'channel') ?? '';
      final key =
          _idToKey[id] ?? (wanted.contains(epgKey(id)) ? epgKey(id) : null);
      if (key == null) continue;
      final start = parseXmltvTime(_attr(attrs, 'start') ?? '');
      final stop = parseXmltvTime(_attr(attrs, 'stop') ?? '');
      final title =
          RegExp(r'<title[^>]*>(.*?)</title>', dotAll: true).firstMatch(body);
      if (start == null || stop == null || title == null) continue;
      if (stop.isBefore(now) ||
          start.isAfter(now.add(const Duration(hours: 12)))) {
        continue;
      }
      (shows[key] ??= []).add(Show(_unescape(title[1]!), start, stop));
    }
    _buffer = _buffer.substring(end);
    if (_buffer.length > 200000) {
      _buffer = _buffer.substring(_buffer.length - 100000);
    }
  }
}

Map<String, List<Show>>? _cachedGuide;
DateTime? _cachedAt;

Future<Map<String, List<Show>>> loadGuide(String url, Set<String> wanted) async {
  if (_cachedGuide != null &&
      _cachedAt != null &&
      DateTime.now().difference(_cachedAt!).inMinutes < 25) {
    return _cachedGuide!;
  }
  final result = await Isolate.run(() async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
    try {
      final req = await client.getUrl(Uri.parse(url));
      req.headers.set(
        HttpHeaders.userAgentHeader,
        'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/134.0.0.0',
      );
      final res = await req.close().timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) {
        throw HttpException('Server menjawab ${res.statusCode}');
      }
      Stream<List<int>> bytes = res;
      if (Uri.parse(url).path.endsWith('.gz') &&
          res.headers.value('content-encoding') != 'gzip') {
        bytes = bytes.transform(gzip.decoder);
      }
      final reader = XmltvReader(wanted, DateTime.now());
      await for (final chunk in bytes
          .transform(const Utf8Decoder(allowMalformed: true))
          .timeout(const Duration(seconds: 25))) {
        reader.add(chunk);
      }
      for (final list in reader.shows.values) {
        list.sort((a, b) => a.start.compareTo(b.start));
      }
      return reader.shows;
    } finally {
      client.close(force: true);
    }
  });
  if (result.isNotEmpty) {
    _cachedGuide = result;
    _cachedAt = DateTime.now();
  }
  return result;
}

/// "Acara (sampai 20.00) · lalu Acara Berikutnya", atau null jika belum tersedia.
String? describeShows(List<Show>? list, DateTime now) {
  if (list == null) return null;
  String hm(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}.${t.minute.toString().padLeft(2, '0')}';
  final upcoming = list.where((s) => s.stop.isAfter(now)).take(2).toList();
  if (upcoming.isEmpty) return null;
  final first = upcoming.first;
  final head = first.start.isAfter(now)
      ? '${hm(first.start)} ${first.title}'
      : '${first.title} (s.d. ${hm(first.stop)})';
  return upcoming.length > 1 ? '$head · Lalu: ${upcoming[1].title}' : head;
}
