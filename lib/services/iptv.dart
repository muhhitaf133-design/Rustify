import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'package:ytm_rust_player/src/rust/api/youtube.dart' as rust_yt;

enum TvSourceKind {
  directMedia,
  transmediaHtml,
  youtubeLive,
  webEmbed,
}

class TvStreamCandidate {
  final String url;
  final TvSourceKind kind;
  final Map<String, String> headers;

  const TvStreamCandidate(
    this.url, {
    this.kind = TvSourceKind.directMedia,
    this.headers = const {},
  });
}

class TvChannel {
  final String name, url, group;
  final Map<String, String> headers;
  final String id; // tvg-id, untuk mencocokkan jadwal EPG
  final List<TvStreamCandidate> candidates;
  final String category;

  const TvChannel(
    this.name,
    this.url,
    this.group,
    this.headers, [
    this.id = '',
    this.candidates = const [],
    this.category = 'Umum',
  ]);

  List<TvStreamCandidate> get allCandidates => candidates.isNotEmpty
      ? candidates
      : [TvStreamCandidate(url, headers: headers)];

  TvChannel withPrependedCandidates(List<TvStreamCandidate> extra) {
    if (extra.isEmpty) return this;
    final seen = <String>{};
    final merged = <TvStreamCandidate>[];
    for (final c in [...extra, ...allCandidates]) {
      final key = '${c.kind.name}:${c.url}';
      if (seen.add(key)) merged.add(c);
    }
    return TvChannel(
      name,
      merged.first.url,
      group,
      merged.first.headers,
      id,
      merged,
      category,
    );
  }
}

/// Daftar kategori otomatis (tanpa input path/URL manual).
const String officialSource = 'Nasional';

const List<String> officialCategories = [
  'Semua',
  'Umum',
  'Berita',
  'Hiburan',
  'Olahraga',
  'Religi',
  'Daerah',
  'Dunia',
];

const Map<String, String> tvSources = {
  'Indonesia Lengkap': 'https://iptv-org.github.io/iptv/countries/id.m3u',
  'Olahraga Dunia': 'https://iptv-org.github.io/iptv/categories/sports.m3u',
  'Berita Dunia': 'https://iptv-org.github.io/iptv/categories/news.m3u',
  'Hiburan': 'https://iptv-org.github.io/iptv/categories/entertainment.m3u',
  'Anak': 'https://iptv-org.github.io/iptv/categories/kids.m3u',
  'Musik': 'https://iptv-org.github.io/iptv/categories/music.m3u',
  'Religi': 'https://iptv-org.github.io/iptv/categories/religious.m3u',
  'Dokumenter': 'https://iptv-org.github.io/iptv/categories/documentary.m3u',
};

const _chromeUa =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36';

/// Siaran Nasional Indonesia siap tonton otomatis tanpa konfigurasi:
/// memprioritaskan stream HLS langsung (.m3u8) di dalam pemutar bawaan aplikasi,
/// dengan cadangan ekstraktor otomatis & embed in-app aman.
const List<TvChannel> officialChannels = <TvChannel>[
  // --- UMUM & NASIONAL UTAMA ---
  TvChannel(
    'TVRI Nasional',
    'https://ott-balancer.tvri.go.id/live/eds/Nasional/hls/Nasional.m3u8',
    'Umum • Langsung HD',
    {},
    'TVRI.id',
    [
      TvStreamCandidate(
          'https://ott-balancer.tvri.go.id/live/eds/Nasional/hls/Nasional.m3u8'),
      TvStreamCandidate(
          'https://ott-balancer.tvri.go.id/live/eds/DKI/hls/DKI.m3u8'),
      TvStreamCandidate('https://www.youtube.com/@TVRINasional/live',
          kind: TvSourceKind.youtubeLive),
    ],
    'Umum',
  ),
  TvChannel(
    'Metro TV',
    'https://edge.medcom.id/live-edge/smil:metro.smil/playlist.m3u8',
    'Berita • Langsung HD',
    {},
    'MetroTV.id',
    [
      TvStreamCandidate(
          'https://edge.medcom.id/live-edge/smil:metro.smil/playlist.m3u8'),
      TvStreamCandidate('https://www.youtube.com/@metrotvnews/live',
          kind: TvSourceKind.youtubeLive),
      TvStreamCandidate('https://www.vidio.com/live/777-metro-tv/embed',
          kind: TvSourceKind.webEmbed),
    ],
    'Berita',
  ),
  TvChannel(
    'tvOne',
    'https://op-group1-densxvisionhd-1.dens.tv/h/h40/01.m3u8',
    'Berita • Langsung HD',
    {},
    'tvOne.id',
    [
      TvStreamCandidate(
          'https://op-group1-densxvisionhd-1.dens.tv/h/h40/01.m3u8'),
      TvStreamCandidate('https://www.youtube.com/c/tvonenews/live',
          kind: TvSourceKind.youtubeLive),
      TvStreamCandidate('https://www.vidio.com/live/783-tvone/embed',
          kind: TvSourceKind.webEmbed),
    ],
    'Berita',
  ),
  TvChannel(
    'BTV (BeritaSatu)',
    'https://lnd0t3b922.tenbytecdn.com/ta-sg1/90369cf5-6ac2-411d-b3d0-15fae10a2e2c/master.m3u8',
    'Berita • Langsung HD',
    {},
    'BTV.id',
    [
      TvStreamCandidate(
          'https://lnd0t3b922.tenbytecdn.com/ta-sg1/90369cf5-6ac2-411d-b3d0-15fae10a2e2c/master.m3u8'),
      TvStreamCandidate('https://www.vidio.com/live/7511-btv/embed',
          kind: TvSourceKind.webEmbed),
    ],
    'Berita',
  ),
  TvChannel(
    'Nusantara TV',
    'https://nusantaratv.siar.us/nusantaratv/live/playlist.m3u8',
    'Umum • Langsung HD',
    {},
    'NusantaraTV.id',
    [
      TvStreamCandidate(
          'https://nusantaratv.siar.us/nusantaratv/live/playlist.m3u8'),
      TvStreamCandidate('https://www.youtube.com/@NusantaraTVOfficial/live',
          kind: TvSourceKind.youtubeLive),
    ],
    'Umum',
  ),
  TvChannel(
    'Moji',
    'https://op-flashcon-digdayahd-1.dens.tv/h/h207/01.m3u8',
    'Hiburan & Olahraga',
    {},
    'Moji.id',
    [
      TvStreamCandidate(
          'https://op-flashcon-digdayahd-1.dens.tv/h/h207/01.m3u8'),
      TvStreamCandidate('https://www.vidio.com/live/206-moji/embed',
          kind: TvSourceKind.webEmbed),
    ],
    'Hiburan',
  ),
  TvChannel(
    'CNN Indonesia',
    'https://www.cnnindonesia.com/tv/embed?smartautoplay=true',
    'Berita • Langsung HD',
    {'Referer': 'https://www.cnnindonesia.com/'},
    'CNNIndonesia.id',
    [
      TvStreamCandidate(
          'https://www.cnnindonesia.com/tv/embed?smartautoplay=true',
          kind: TvSourceKind.transmediaHtml,
          headers: {'Referer': 'https://www.cnnindonesia.com/'}),
      TvStreamCandidate(
          'https://live.cnnindonesia.com/livecnn/smil:cnntv.smil/playlist.m3u8',
          headers: {
            'Referer': 'https://www.cnnindonesia.com/',
            'User-Agent': _chromeUa,
          }),
      TvStreamCandidate(
          'https://www.cnnindonesia.com/tv/embed?smartautoplay=true',
          kind: TvSourceKind.webEmbed,
          headers: {'Referer': 'https://www.cnnindonesia.com/'}),
    ],
    'Berita',
  ),
  TvChannel(
    'CNBC Indonesia',
    'https://www.cnbcindonesia.com/embed/tv?smartautoplay=true',
    'Bisnis & Berita HD',
    {'Referer': 'https://www.cnbcindonesia.com/'},
    'CNBCIndonesia.id',
    [
      TvStreamCandidate(
          'https://www.cnbcindonesia.com/embed/tv?smartautoplay=true',
          kind: TvSourceKind.transmediaHtml,
          headers: {'Referer': 'https://www.cnbcindonesia.com/'}),
      TvStreamCandidate(
          'https://live.cnbcindonesia.com/livecnbc/smil:cnbctv.smil/playlist.m3u8',
          headers: {
            'Referer': 'https://www.cnbcindonesia.com/',
            'User-Agent': _chromeUa,
          }),
      TvStreamCandidate(
          'https://www.cnbcindonesia.com/embed/tv?smartautoplay=true',
          kind: TvSourceKind.webEmbed,
          headers: {'Referer': 'https://www.cnbcindonesia.com/'}),
    ],
    'Berita',
  ),
  TvChannel(
    'Trans TV',
    'https://20.detik.com/watch/livestreaming-transtv?smartautoplay=true',
    'Hiburan Nasional HD',
    {'Referer': 'https://20.detik.com/'},
    'TransTV.id',
    [
      TvStreamCandidate(
          'https://20.detik.com/watch/livestreaming-transtv?smartautoplay=true',
          kind: TvSourceKind.transmediaHtml,
          headers: {'Referer': 'https://20.detik.com/'}),
      TvStreamCandidate(
          'https://video.detik.com/transtv/smil:transtv.smil/playlist.m3u8',
          headers: {'Referer': 'https://20.detik.com/', 'User-Agent': _chromeUa}),
      TvStreamCandidate(
          'https://20.detik.com/watch/livestreaming-transtv?smartautoplay=true',
          kind: TvSourceKind.webEmbed),
    ],
    'Hiburan',
  ),
  TvChannel(
    'Trans7',
    'https://20.detik.com/watch/livestreaming-trans7?smartautoplay=true',
    'Hiburan Nasional HD',
    {'Referer': 'https://20.detik.com/'},
    'Trans7.id',
    [
      TvStreamCandidate(
          'https://20.detik.com/watch/livestreaming-trans7?smartautoplay=true',
          kind: TvSourceKind.transmediaHtml,
          headers: {'Referer': 'https://20.detik.com/'}),
      TvStreamCandidate(
          'https://video.detik.com/trans7/smil:trans7.smil/playlist.m3u8',
          headers: {'Referer': 'https://20.detik.com/', 'User-Agent': _chromeUa}),
      TvStreamCandidate(
          'https://20.detik.com/watch/livestreaming-trans7?smartautoplay=true',
          kind: TvSourceKind.webEmbed),
    ],
    'Hiburan',
  ),
  TvChannel(
    'Kompas TV',
    'https://www.youtube.com/@kompastv/live',
    'Berita Nasional HD',
    {},
    'KompasTV.id',
    [
      TvStreamCandidate('https://www.youtube.com/@kompastv/live',
          kind: TvSourceKind.youtubeLive),
      TvStreamCandidate('https://www.vidio.com/live/874-kompas-tv/embed',
          kind: TvSourceKind.webEmbed),
    ],
    'Berita',
  ),
  TvChannel(
    'iNews',
    'https://www.youtube.com/@OfficialiNews/live',
    'Berita & Olahraga',
    {},
    'iNews.id',
    [
      TvStreamCandidate('https://www.youtube.com/@OfficialiNews/live',
          kind: TvSourceKind.youtubeLive),
      TvStreamCandidate('https://www.rctiplus.com/tv/inews',
          kind: TvSourceKind.webEmbed),
    ],
    'Berita',
  ),
  TvChannel(
    'SCTV',
    'https://www.vidio.com/live/204-sctv/embed',
    'Hiburan Nasional',
    {},
    'SCTV.id',
    [
      TvStreamCandidate('https://www.vidio.com/live/204-sctv/embed',
          kind: TvSourceKind.webEmbed),
      TvStreamCandidate('https://www.vidio.com/live/204-sctv',
          kind: TvSourceKind.webEmbed),
    ],
    'Hiburan',
  ),
  TvChannel(
    'Indosiar',
    'https://www.vidio.com/live/205-indosiar/embed',
    'Hiburan & Olahraga',
    {},
    'Indosiar.id',
    [
      TvStreamCandidate('https://www.vidio.com/live/205-indosiar/embed',
          kind: TvSourceKind.webEmbed),
      TvStreamCandidate('https://www.vidio.com/live/205-indosiar',
          kind: TvSourceKind.webEmbed),
    ],
    'Hiburan',
  ),
  TvChannel(
    'RCTI',
    'https://www.rctiplus.com/tv/rcti',
    'Hiburan Nasional',
    {},
    'RCTI.id',
    [
      TvStreamCandidate('https://www.rctiplus.com/tv/rcti',
          kind: TvSourceKind.webEmbed),
      TvStreamCandidate('https://www.vidio.com/live/665-rcti/embed',
          kind: TvSourceKind.webEmbed),
    ],
    'Hiburan',
  ),
  TvChannel(
    'MNCTV',
    'https://www.rctiplus.com/tv/mnctv',
    'Hiburan Nasional',
    {},
    'MNCTV.id',
    [
      TvStreamCandidate('https://www.rctiplus.com/tv/mnctv',
          kind: TvSourceKind.webEmbed),
      TvStreamCandidate('https://www.vidio.com/live/870-mnctv/embed',
          kind: TvSourceKind.webEmbed),
    ],
    'Hiburan',
  ),
  TvChannel(
    'GTV',
    'https://www.rctiplus.com/tv/gtv',
    'Hiburan Nasional',
    {},
    'GTV.id',
    [
      TvStreamCandidate('https://www.rctiplus.com/tv/gtv',
          kind: TvSourceKind.webEmbed),
      TvStreamCandidate('https://www.vidio.com/live/778-gtv/embed',
          kind: TvSourceKind.webEmbed),
    ],
    'Hiburan',
  ),
  TvChannel(
    'ANTV',
    'https://www.vidio.com/live/782-antv/embed',
    'Hiburan Nasional',
    {},
    'ANTV.id',
    [
      TvStreamCandidate('https://www.vidio.com/live/782-antv/embed',
          kind: TvSourceKind.webEmbed),
    ],
    'Hiburan',
  ),
  TvChannel(
    'RTV',
    'https://www.vidio.com/live/1561-rtv/embed',
    'Keluarga & Anak',
    {},
    'RTV.id',
    [
      TvStreamCandidate('https://www.vidio.com/live/1561-rtv/embed',
          kind: TvSourceKind.webEmbed),
    ],
    'Hiburan',
  ),
  TvChannel(
    'MDTV (NET.)',
    'https://www.vidio.com/live/785-net-tv/embed',
    'Hiburan & Gaya Hidup',
    {},
    'NET.id',
    [
      TvStreamCandidate('https://www.vidio.com/live/785-net-tv/embed',
          kind: TvSourceKind.webEmbed),
    ],
    'Hiburan',
  ),
  TvChannel(
    'Mentari TV',
    'https://www.vidio.com/live/8237-mentari-tv/embed',
    'Anak & Keluarga',
    {},
    'MentariTV.id',
    [
      TvStreamCandidate('https://www.vidio.com/live/8237-mentari-tv/embed',
          kind: TvSourceKind.webEmbed),
    ],
    'Hiburan',
  ),
  TvChannel(
    'Garuda TV',
    'https://www.vidio.com/live/15165-garuda-tv/embed',
    'Nasional & Berita',
    {},
    'GarudaTV.id',
    [
      TvStreamCandidate('https://www.vidio.com/live/15165-garuda-tv/embed',
          kind: TvSourceKind.webEmbed),
    ],
    'Umum',
  ),
  TvChannel(
    'Sindo News TV',
    'https://www.rctiplus.com/tv/sindonews',
    'Berita Nasional',
    {},
    'SINDOnewsTV.id',
    [
      TvStreamCandidate('https://www.rctiplus.com/tv/sindonews',
          kind: TvSourceKind.webEmbed),
    ],
    'Berita',
  ),
  TvChannel(
    'IDX Channel',
    'https://www.rctiplus.com/tv/idx-channel',
    'Bisnis & Pasar Modal',
    {},
    'IDXChannel.id',
    [
      TvStreamCandidate('https://www.rctiplus.com/tv/idx-channel',
          kind: TvSourceKind.webEmbed),
    ],
    'Berita',
  ),
  TvChannel(
    'Okezone TV',
    'https://www.rctiplus.com/tv/okezone',
    'Berita & Gaya Hidup',
    {},
    'OkezoneTV.id',
    [
      TvStreamCandidate('https://www.rctiplus.com/tv/okezone',
          kind: TvSourceKind.webEmbed),
    ],
    'Berita',
  ),
  TvChannel(
    'BN / Magna Channel',
    'https://edge.medcom.id/live-edge/smil:bnch.smil/playlist.m3u8',
    'Berita & Ekonomi HD',
    {},
    'BNChannel.id',
    [
      TvStreamCandidate(
          'https://edge.medcom.id/live-edge/smil:bnch.smil/playlist.m3u8'),
    ],
    'Berita',
  ),
  TvChannel(
    'Jawa Pos TV',
    'http://122.248.43.242:1935/JAWAPOSTVJKT/_definst_/myStream/playlist.m3u8',
    'Nasional & Berita',
    {},
    'JawaPosTV.id',
    [
      TvStreamCandidate(
          'http://122.248.43.242:1935/JAWAPOSTVJKT/_definst_/myStream/playlist.m3u8'),
    ],
    'Umum',
  ),
  TvChannel(
    'SEA Today',
    'https://www.youtube.com/@SEATodayNews/live',
    'Berita Berbahasa Inggris HD',
    {},
    'SEAToday.id',
    [
      TvStreamCandidate('https://www.youtube.com/@SEATodayNews/live',
          kind: TvSourceKind.youtubeLive),
    ],
    'Berita',
  ),
  TvChannel(
    'RRI NET',
    'https://www.youtube.com/@RRINETOfficial/live',
    'Informasi & Budaya Nusantara',
    {},
    'RRINET.id',
    [
      TvStreamCandidate('https://www.youtube.com/@RRINETOfficial/live',
          kind: TvSourceKind.youtubeLive),
    ],
    'Umum',
  ),
  TvChannel(
    'TVRI World',
    'https://ott-balancer.tvri.go.id/live/eds/TVRIWorld/hls/TVRIWorld.m3u8',
    'Umum & Internasional HD',
    {},
    'TVRIWorld.id',
    [
      TvStreamCandidate(
          'https://ott-balancer.tvri.go.id/live/eds/TVRIWorld/hls/TVRIWorld.m3u8'),
    ],
    'Umum',
  ),

  // --- OLAHRAGA, ANAK, MUSIK & GAYA HIDUP ---
  TvChannel(
    'TVRI Sport',
    'https://ott-balancer.tvri.go.id/live/eds/SportHD/hls/SportHD.m3u8',
    'Olahraga Nasional HD',
    {},
    'TVRISport.id',
    [
      TvStreamCandidate(
          'https://ott-balancer.tvri.go.id/live/eds/SportHD/hls/SportHD.m3u8'),
    ],
    'Olahraga',
  ),
  TvChannel(
    'Red Bull TV',
    'https://rbmn-live.akamaized.net/hls/live/590964/BoRB-AT/master.m3u8',
    'Olahraga Ekstrem & Motorsport HD',
    {},
    'RedBullTV.at',
    [
      TvStreamCandidate(
          'https://rbmn-live.akamaized.net/hls/live/590964/BoRB-AT/master.m3u8'),
    ],
    'Olahraga',
  ),
  TvChannel(
    'Biznet Kids',
    'http://livestream.biznetvideo.net/biznet_kids/smil:kids.smil/index.m3u8',
    'Anak & Edukasi 1080p',
    {},
    'BiznetKids.id',
    [
      TvStreamCandidate(
          'http://livestream.biznetvideo.net/biznet_kids/smil:kids.smil/index.m3u8'),
    ],
    'Hiburan',
  ),
  TvChannel(
    'Biznet Lifestyle',
    'http://livestream.biznetvideo.net/biznet_lifestyle/smil:lifestyle.smil/index.m3u8',
    'Gaya Hidup 1080p',
    {},
    'BiznetLifestyle.id',
    [
      TvStreamCandidate(
          'http://livestream.biznetvideo.net/biznet_lifestyle/smil:lifestyle.smil/index.m3u8'),
    ],
    'Hiburan',
  ),
  TvChannel(
    'Biznet Adventure',
    'http://livestream.biznetvideo.net/biznet_adventure/smil:adventure.smil/playlist.m3u8',
    'Petualangan & Alam 1080p',
    {},
    'BiznetAdventure.id',
    [
      TvStreamCandidate(
          'http://livestream.biznetvideo.net/biznet_adventure/smil:adventure.smil/playlist.m3u8'),
    ],
    'Hiburan',
  ),
  TvChannel(
    'Music Information Channel',
    'https://mic.siar.us/mic/live/mic.m3u8',
    'Musik & Video Klip HD',
    {},
    'MusicInformationChannel.id',
    [
      TvStreamCandidate('https://mic.siar.us/mic/live/mic.m3u8'),
    ],
    'Hiburan',
  ),
  TvChannel(
    'Dens Food Channel',
    'https://op-flashcon-digdayahd-1.dens.tv/h/h221/02.m3u8',
    'Kuliner & Wisata',
    {},
    'DensFoodChannel.id',
    [
      TvStreamCandidate(
          'https://op-flashcon-digdayahd-1.dens.tv/h/h221/02.m3u8'),
    ],
    'Hiburan',
  ),
  TvChannel(
    'Dens Play',
    'https://op-flashcon-digdayahd-1.dens.tv/h/h223/02.m3u8',
    'Hiburan & Esports',
    {},
    'DensPlay.id',
    [
      TvStreamCandidate(
          'https://op-flashcon-digdayahd-1.dens.tv/h/h223/02.m3u8'),
    ],
    'Olahraga',
  ),

  // --- RELIGI & INSPIRASI ---
  TvChannel(
    'DAAI TV',
    'https://pull.daaiplus.com/live-DAAIPLUS/live-DAAIPLUS_HD.m3u8',
    'Inspirasi & Budaya HD',
    {},
    'DAAITV.id',
    [
      TvStreamCandidate(
          'https://pull.daaiplus.com/live-DAAIPLUS/live-DAAIPLUS_HD.m3u8'),
    ],
    'Religi',
  ),
  TvChannel(
    'TV Mu',
    'https://e.siar.us/live/tvmu.m3u8',
    'Religi & Edukasi HD',
    {},
    'TVMu.id',
    [
      TvStreamCandidate('https://e.siar.us/live/tvmu.m3u8'),
    ],
    'Religi',
  ),
  TvChannel(
    'TV9 Nusantara',
    'https://5bf7b725107e5.streamlock.net/tv9/tv9/playlist.m3u8',
    'Religi & Nusantara',
    {},
    'TV9Nusantara.id',
    [
      TvStreamCandidate(
          'https://5bf7b725107e5.streamlock.net/tv9/tv9/playlist.m3u8'),
    ],
    'Religi',
  ),
  TvChannel(
    'Rodja TV',
    'https://rodjatv.com/rodjatv/live.m3u8',
    'Kajian Islam HD',
    {},
    'RodjaTV.id',
    [
      TvStreamCandidate('https://rodjatv.com/rodjatv/live.m3u8'),
    ],
    'Religi',
  ),
  TvChannel(
    'Al-Bahjah TV',
    'http://202.150.161.117:8000/play/AlBahjahTV',
    'Dakwah & Kajian 1080p',
    {},
    'AlBahjahTV.id',
    [
      TvStreamCandidate('http://202.150.161.117:8000/play/AlBahjahTV'),
    ],
    'Religi',
  ),
  TvChannel(
    'Makkah Live (Quran TV)',
    'https://www.youtube.com/@SaudiQuranTv/live',
    'Siaran Langsung Masjidil Haram',
    {},
    'SaudiQuranTv.sa',
    [
      TvStreamCandidate('https://www.youtube.com/@SaudiQuranTv/live',
          kind: TvSourceKind.youtubeLive),
    ],
    'Religi',
  ),
  TvChannel(
    'Madinah Live (Sunnah TV)',
    'https://www.youtube.com/@SaudiSunnahTv/live',
    'Siaran Langsung Masjid Nabawi',
    {},
    'SaudiSunnahTv.sa',
    [
      TvStreamCandidate('https://www.youtube.com/@SaudiSunnahTv/live',
          kind: TvSourceKind.youtubeLive),
    ],
    'Religi',
  ),

  // --- BUDAYA & DAERAH ---
  TvChannel(
    'Indonesiana.TV',
    'https://tvstreamcast.com/indonesiana.m3u8',
    'Budaya Kemendikbud HD',
    {},
    'IndonesianaTV.id',
    [
      TvStreamCandidate('https://tvstreamcast.com/indonesiana.m3u8'),
    ],
    'Daerah',
  ),
  TvChannel(
    'The Indonesia Channel',
    'https://restreamer.indonusa.id:8443/d5f4ad43-1b5a-4b0f-8bef-5b37224ed221.m3u8',
    'Budaya & Pariwisata 1080p',
    {},
    'TheIndonesiaChannel.id',
    [
      TvStreamCandidate(
          'https://restreamer.indonusa.id:8443/d5f4ad43-1b5a-4b0f-8bef-5b37224ed221.m3u8'),
    ],
    'Daerah',
  ),
  TvChannel(
    'TVRI Jakarta',
    'https://ott-balancer.tvri.go.id/live/eds/DKI/hls/DKI.m3u8',
    'Daerah • Jabodetabek',
    {},
    'TVRI.id',
    [
      TvStreamCandidate(
          'https://ott-balancer.tvri.go.id/live/eds/DKI/hls/DKI.m3u8'),
    ],
    'Daerah',
  ),
  TvChannel(
    'TVRI Jawa Barat',
    'https://ott-balancer.tvri.go.id/live/eds/Jabar/hls/Jabar.m3u8',
    'Daerah • Jawa Barat',
    {},
    'TVRI.id',
    [
      TvStreamCandidate(
          'https://ott-balancer.tvri.go.id/live/eds/Jabar/hls/Jabar.m3u8'),
    ],
    'Daerah',
  ),
  TvChannel(
    'TVRI Jawa Timur',
    'https://ott-balancer.tvri.go.id/live/eds/Jatim/hls/Jatim.m3u8',
    'Daerah • Jawa Timur',
    {},
    'TVRI.id',
    [
      TvStreamCandidate(
          'https://ott-balancer.tvri.go.id/live/eds/Jatim/hls/Jatim.m3u8'),
    ],
    'Daerah',
  ),
  TvChannel(
    'TVRI Yogyakarta',
    'https://ott-balancer.tvri.go.id/live/eds/Jogjakarta/hls/Jogjakarta.m3u8',
    'Daerah • DI Yogyakarta',
    {},
    'TVRI.id',
    [
      TvStreamCandidate(
          'https://ott-balancer.tvri.go.id/live/eds/Jogjakarta/hls/Jogjakarta.m3u8'),
    ],
    'Daerah',
  ),
  TvChannel(
    'TVRI Bali',
    'https://ott-balancer.tvri.go.id/live/eds/Bali/hls/Bali.m3u8',
    'Daerah • Bali',
    {},
    'TVRI.id',
    [
      TvStreamCandidate(
          'https://ott-balancer.tvri.go.id/live/eds/Bali/hls/Bali.m3u8'),
    ],
    'Daerah',
  ),
  TvChannel(
    'Jogja TV',
    'https://stream.jogjatv.co.id/jtvlive/stream/index.m3u8',
    'Daerah • Yogyakarta',
    {},
    'JogjaTV.id',
    [
      TvStreamCandidate('https://stream.jogjatv.co.id/jtvlive/stream/index.m3u8'),
    ],
    'Daerah',
  ),
  TvChannel(
    'Bandung TV',
    'http://202.150.153.254:65500/bandungtvWEBSITE.m3u8',
    'Daerah • Jawa Barat',
    {},
    'BandungTV.id',
    [
      TvStreamCandidate('http://202.150.153.254:65500/bandungtvWEBSITE.m3u8'),
    ],
    'Daerah',
  ),

  // --- BERITA & SAINS DUNIA ---
  TvChannel(
    'Al Jazeera English',
    'https://live-hls-apps-aje-fa.getaj.net/AJE/index.m3u8',
    'Berita Internasional HD',
    {},
    'AlJazeeraEnglish.qa',
    [
      TvStreamCandidate('https://live-hls-apps-aje-fa.getaj.net/AJE/index.m3u8'),
    ],
    'Dunia',
  ),
  TvChannel(
    'DW English',
    'https://dwamdstream102.akamaized.net/hls/live/2015525/dwstream102/index.m3u8',
    'Berita & Dokumenter Jerman HD',
    {},
    'DWEnglish.de',
    [
      TvStreamCandidate(
          'https://dwamdstream102.akamaized.net/hls/live/2015525/dwstream102/index.m3u8'),
    ],
    'Dunia',
  ),
  TvChannel(
    'CNA Singapore',
    'https://www.youtube.com/@channelnewsasia/live',
    'Berita Asia HD',
    {},
    'CNA.sg',
    [
      TvStreamCandidate('https://www.youtube.com/@channelnewsasia/live',
          kind: TvSourceKind.youtubeLive),
    ],
    'Dunia',
  ),
  TvChannel(
    'France 24 English',
    'https://www.youtube.com/@France24_en/live',
    'Berita Global Eropa HD',
    {},
    'France24English.fr',
    [
      TvStreamCandidate('https://www.youtube.com/@France24_en/live',
          kind: TvSourceKind.youtubeLive),
    ],
    'Dunia',
  ),
  TvChannel(
    'Bloomberg Television',
    'https://www.youtube.com/@markets/live',
    'Ekonomi & Pasar Global HD',
    {},
    'BloombergTV.us',
    [
      TvStreamCandidate('https://www.youtube.com/@markets/live',
          kind: TvSourceKind.youtubeLive),
    ],
    'Dunia',
  ),
  TvChannel(
    'NASA Live',
    'https://www.youtube.com/@NASA/live',
    'Luar Angkasa & Sains HD',
    {},
    'NASA.us',
    [
      TvStreamCandidate('https://www.youtube.com/@NASA/live',
          kind: TvSourceKind.youtubeLive),
    ],
    'Dunia',
  ),
];

String _cleanTitle(String raw) {
  var s = raw
      .replaceAll('[Not 24/7]', '')
      .replaceAll('[Geo-blocked]', '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  // Bersihkan tanda kutip nyasar bila atribut M3U sumber rusak
  final lastComma = s.lastIndexOf('",');
  if (lastComma >= 0 && lastComma + 2 < s.length) {
    s = s.substring(lastComma + 2).trim();
  }
  return s;
}

List<TvChannel> parseM3u(String text, {int limit = 600}) {
  final out = <TvChannel>[];
  String? name;
  var group = '';
  var id = '';
  var blocked = false;
  var headers = <String, String>{};
  for (var line in const LineSplitter().convert(text)) {
    line = line.trim();
    if (line.startsWith('#EXTINF')) {
      headers = {};
      blocked = line.toLowerCase().contains('[geo-blocked]');
      // Cari koma setelah atribut yang berada di luar tanda kutip
      var quoted = false;
      name = null;
      for (var i = 0; i < line.length; i++) {
        if (line[i] == '"') {
          quoted = !quoted;
        } else if (line[i] == ',' && !quoted) {
          name = _cleanTitle(line.substring(i + 1));
          break;
        }
      }
      if (name == null || name.isEmpty) {
        final idx = line.lastIndexOf(',');
        if (idx >= 0 && idx + 1 < line.length) {
          name = _cleanTitle(line.substring(idx + 1));
        }
      }
      id = RegExp(r'tvg-id="([^"]*)"').firstMatch(line)?[1] ?? '';
      group = RegExp(r'group-title="([^"]*)"').firstMatch(line)?[1] ?? '';
      if (group == 'Undefined' || group.isEmpty) group = 'Saluran TV';
      final ua = RegExp(r'http-user-agent="([^"]*)"').firstMatch(line)?[1];
      final ref = RegExp(r'http-referrer="([^"]*)"').firstMatch(line)?[1];
      if (ua != null && ua.isNotEmpty) headers['User-Agent'] = ua;
      if (ref != null && ref.isNotEmpty) headers['Referer'] = ref;
    } else if (line.startsWith('#EXTVLCOPT:http-user-agent=')) {
      headers['User-Agent'] = line.substring(line.indexOf('=') + 1).trim();
    } else if (line.startsWith('#EXTVLCOPT:http-referrer=')) {
      headers['Referer'] = line.substring(line.indexOf('=') + 1).trim();
    } else if (line.isNotEmpty && !line.startsWith('#')) {
      if (!blocked &&
          name != null &&
          name.isNotEmpty &&
          (line.startsWith('http://') || line.startsWith('https://'))) {
        out.add(TvChannel(name, line, group, headers, id,
            [TvStreamCandidate(line, headers: headers)]));
        if (out.length >= limit) break;
      }
      name = null;
      blocked = false;
      headers = {};
    }
  }
  return out;
}

final _cache = <String, List<TvChannel>>{};
final _resolvedCache = <String, ({DateTime at, List<TvStreamCandidate> list})>{};

Future<List<TvChannel>> loadChannels(String url) async {
  final cached = _cache[url];
  if (cached != null) return cached;

  String text;
  try {
    text = await rust_yt.fetchTvText(url: url);
  } catch (_) {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
    try {
      final res = await (await client.getUrl(Uri.parse(url))).close();
      if (res.statusCode != 200) {
        throw HttpException('Server menjawab ${res.statusCode}');
      }
      text = await res
          .transform(const Utf8Decoder(allowMalformed: true))
          .join()
          .timeout(const Duration(seconds: 25));
    } finally {
      client.close(force: true);
    }
  }

  final list = await Isolate.run(() => parseM3u(text));
  if (list.isNotEmpty) _cache[url] = list;
  return list;
}

/// Gabungkan daftar siaran resmi dengan tautan HLS langsung dari iptv-org (jika ada).
List<TvChannel> enrichOfficialChannels(
    List<TvChannel> base, List<TvChannel> idChannels) {
  if (idChannels.isEmpty) return base;
  return base.map((official) {
    final norm = official.name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    final extra = <TvStreamCandidate>[];
    for (final idCh in idChannels) {
      final idNorm =
          idCh.name.toLowerCase().replaceAll(RegExp(r'\(.*?\)'), '').replaceAll(RegExp(r'[^a-z0-9]'), '');
      final matches = idNorm == norm ||
          (norm.length >= 3 &&
              idNorm.startsWith(norm) &&
              !idNorm.contains('aceh') &&
              !idNorm.contains('jawa') &&
              !idNorm.contains('bali'));
      if (matches && idCh.url.contains('.m3u8')) {
        extra.add(TvStreamCandidate(idCh.url, headers: idCh.headers));
      }
    }
    if (extra.isEmpty) return official;
    // Letakkan cadangan M3U langsung setelah kandidat utama directMedia yang sudah ada,
    // atau di depan webEmbed jika sebelumnya hanya punya webEmbed.
    final directFirst = official.allCandidates
        .where((c) => c.kind != TvSourceKind.webEmbed)
        .toList();
    final webRest = official.allCandidates
        .where((c) => c.kind == TvSourceKind.webEmbed)
        .toList();
    return TvChannel(
      official.name,
      official.url,
      official.group,
      official.headers,
      official.id,
      [...directFirst, ...extra, ...webRest],
    );
  }).toList();
}

/// Mengurai setiap kandidat siaran menjadi daftar putar siap eksekusi (HLS langsung
/// diutamakan agar tanpa beralih aplikasi; embed HTML bersih hanya sebagai cadangan akhir).
Future<List<TvStreamCandidate>> resolveCandidateStep(
    TvStreamCandidate cand) async {
  if (cand.kind == TvSourceKind.directMedia || cand.kind == TvSourceKind.webEmbed) {
    return [cand];
  }

  final cacheKey = '${cand.kind.name}:${cand.url}';
  final hit = _resolvedCache[cacheKey];
  if (hit != null && DateTime.now().difference(hit.at).inMinutes < 4) {
    return hit.list;
  }

  final out = <TvStreamCandidate>[];
  if (cand.kind == TvSourceKind.transmediaHtml) {
    try {
      final html = await rust_yt.fetchTvText(
        url: cand.url,
        referer: cand.headers['Referer'],
        userAgent: _chromeUa,
      );
      final normalized = html.replaceAll('\\/', '/');
      final m = RegExp(
        r'''["']?(?:videoUrl|hls|stream|file|src)["']?\s*[:=]\s*["'](https?://[^"'\s<>]+\.m3u8[^"'\s<>]*)["']''',
        caseSensitive: false,
      ).firstMatch(normalized);
      final urlMatch = m?[1] ??
          RegExp(r'''https?://[^\s"'<>]+\.m3u8[^\s"'<>]*''',
                  caseSensitive: false)
              .firstMatch(normalized)?[0];
      if (urlMatch != null && urlMatch.isNotEmpty) {
        out.add(TvStreamCandidate(
          urlMatch,
          kind: TvSourceKind.directMedia,
          headers: {
            if (cand.headers['Referer'] != null)
              'Referer': cand.headers['Referer']!,
            'User-Agent': _chromeUa,
          },
        ));
      }
    } catch (_) {}
  } else if (cand.kind == TvSourceKind.youtubeLive) {
    try {
      final live =
          await rust_yt.resolveYoutubeLiveStream(channelOrUrl: cand.url);
      if (live != null) {
        if (live.hlsUrl != null && live.hlsUrl!.isNotEmpty) {
          out.add(TvStreamCandidate(
            live.hlsUrl!,
            kind: TvSourceKind.directMedia,
            headers: {
              if (live.userAgent.isNotEmpty) 'User-Agent': live.userAgent,
            },
          ));
        }
        // Cadangan in-app bersih tanpa UI m.youtube.com dan tanpa buka aplikasi luar.
        out.add(TvStreamCandidate(
          'https://www.youtube.com/embed/${live.videoId}?autoplay=1&playsinline=1&controls=1&fs=0&modestbranding=1&rel=0&iv_load_policy=3',
          kind: TvSourceKind.webEmbed,
        ));
      }
    } catch (_) {}
  }

  if (out.isNotEmpty) {
    _resolvedCache[cacheKey] = (at: DateTime.now(), list: out);
  }
  return out;
}

/// Favorit di atas, siaran yang gagal sementara di bawah, sisanya urutan asli.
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

/// Siaran yang gagal diputar sementara, hanya diingat selama sesi aplikasi terbuka.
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
