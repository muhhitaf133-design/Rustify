import 'dart:convert';
import 'dart:io';
import '../models/song.dart';

/// Qari: nama -> folder di everyayah.com. Yasser Al-Dosari sebagai bawaan.
const qaris = <String, String>{
  'Yasser Al-Dosari': 'Yasser_Ad-Dussary_128kbps',
  'Mishary Alafasy': 'Alafasy_128kbps',
  'Abdurrahman As-Sudais': 'Abdurrahmaan_As-Sudais_192kbps',
  'Saud Asy-Syuraim': 'Saood_ash-Shuraym_128kbps',
  'Abu Bakr Asy-Syatri': 'Abu_Bakr_Ash-Shaatree_128kbps',
  'Maher Al-Muaiqly': 'MaherAlMuaiqly128kbps',
  'Nasser Al-Qatami': 'Nasser_Alqatami_128kbps',
  'Abdul Basit (Murattal)': 'Abdul_Basit_Murattal_192kbps',
  'Al-Husary': 'Husary_128kbps',
  'Al-Minshawi': 'Minshawy_Murattal_128kbps',
  'Muhammad Ayyub': 'Muhammad_Ayyoub_128kbps',
  'Muhammad Jibreel': 'Muhammad_Jibreel_128kbps',
  'Ali Al-Hudhaify': 'Hudhaify_128kbps',
  'Hani Ar-Rifai': 'Hani_Rifai_192kbps',
  'Ahmed Al-Ajamy': 'ahmed_ibn_ali_al_ajamy_128kbps',
  'Yasser Salamah': 'Yaser_Salamah_128kbps',
  'Salah Al-Budair': 'Salah_Al_Budair_128kbps',
  'Abdullah Basfar': 'Abdullah_Basfar_192kbps',
  'Saad Al-Ghamdi': 'Ghamadi_40kbps',
  'Khalid Al-Qahtani': 'Khaalid_Abdullaah_al-Qahtaanee_192kbps',
};

const surahNames = <String>[
  'Al-Fatihah', 'Al-Baqarah', 'Ali Imran', 'An-Nisa', 'Al-Maidah', "Al-An'am",
  "Al-A'raf", 'Al-Anfal', 'At-Taubah', 'Yunus', 'Hud', 'Yusuf', "Ar-Ra'd",
  'Ibrahim', 'Al-Hijr', 'An-Nahl', 'Al-Isra', 'Al-Kahf', 'Maryam', 'Taha',
  'Al-Anbiya', 'Al-Hajj', "Al-Mu'minun", 'An-Nur', 'Al-Furqan', "Asy-Syu'ara",
  'An-Naml', 'Al-Qasas', 'Al-Ankabut', 'Ar-Rum', 'Luqman', 'As-Sajdah',
  'Al-Ahzab', 'Saba', 'Fatir', 'Yasin', 'As-Saffat', 'Sad', 'Az-Zumar',
  'Gafir', 'Fussilat', 'Asy-Syura', 'Az-Zukhruf', 'Ad-Dukhan', 'Al-Jasiyah',
  'Al-Ahqaf', 'Muhammad', 'Al-Fath', 'Al-Hujurat', 'Qaf', 'Az-Zariyat',
  'At-Tur', 'An-Najm', 'Al-Qamar', 'Ar-Rahman', "Al-Waqi'ah", 'Al-Hadid',
  'Al-Mujadalah', 'Al-Hasyr', 'Al-Mumtahanah', 'As-Saff', "Al-Jumu'ah",
  'Al-Munafiqun', 'At-Tagabun', 'At-Talaq', 'At-Tahrim', 'Al-Mulk',
  'Al-Qalam', 'Al-Haqqah', "Al-Ma'arij", 'Nuh', 'Al-Jinn', 'Al-Muzzammil',
  'Al-Muddassir', 'Al-Qiyamah', 'Al-Insan', 'Al-Mursalat', 'An-Naba',
  "An-Nazi'at", 'Abasa', 'At-Takwir', 'Al-Infitar', 'Al-Mutaffifin',
  'Al-Insyiqaq', 'Al-Buruj', 'At-Tariq', "Al-A'la", 'Al-Gasyiyah', 'Al-Fajr',
  'Al-Balad', 'Asy-Syams', 'Al-Lail', 'Ad-Duha', 'Asy-Syarh', 'At-Tin',
  "Al-'Alaq", 'Al-Qadr', 'Al-Bayyinah', 'Az-Zalzalah', "Al-'Adiyat",
  "Al-Qari'ah", 'At-Takasur', "Al-'Asr", 'Al-Humazah', 'Al-Fil', 'Quraisy',
  "Al-Ma'un", 'Al-Kausar', 'Al-Kafirun', 'An-Nasr', 'Al-Lahab', 'Al-Ikhlas',
  'Al-Falaq', 'An-Nas',
];

class Ayah {
  final int number;
  final String arabic, translation;
  const Ayah(this.number, this.arabic, this.translation);
}

bool isQuran(Song song) => song.id.startsWith('quran_');

String _three(int n) => n.toString().padLeft(3, '0');

Song ayahSong(int surah, int ayah, String qari) => Song(
      id: 'quran_${_three(surah)}_${_three(ayah)}',
      title: '${surahNames[surah - 1]} : $ayah',
      artist: qari,
      album: 'Murottal',
      thumbnailUrl: '',
      durationSecs: 0,
      localPath: 'https://everyayah.com/data/${qaris[qari]}/'
          '${_three(surah)}${_three(ayah)}.mp3',
    );

/// Nomor surah dan ayat dari id lagu.
(int, int) ayahOf(Song song) {
  final parts = song.id.split('_');
  return (int.parse(parts[1]), int.parse(parts[2]));
}

/// Folder dasar, diisi sekali saat aplikasi mulai.
late String quranCacheDir;

File quranFile(String url) {
  final parts = Uri.parse(url).pathSegments;
  return File(
      '$quranCacheDir/${parts[parts.length - 2]}/${parts.last}');
}

final _pending = <String, Future<File>>{};

/// Unduh sekali, simpan, lalu putar dari file: stabil dan bisa offline.
Future<File> fetchAyah(String url) => _pending[url] ??=
    _download(url).whenComplete(() => _pending.remove(url));

Future<File> _download(String url) async {
  final file = quranFile(url);
  if (await file.exists()) return file;
  await file.parent.create(recursive: true);
  final part = File('${file.path}.part');
  Object error = 'gagal';
  for (var attempt = 0; attempt < 3; attempt++) {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12);
    try {
      final res = await (await client.getUrl(Uri.parse(url))).close();
      if (res.statusCode != 200) {
        throw HttpException('Server menjawab ${res.statusCode}');
      }
      await res
          .timeout(const Duration(seconds: 20))
          .pipe(part.openWrite());
      return await part.rename(file.path);
    } catch (e) {
      error = e;
      await Future.delayed(Duration(seconds: attempt + 1));
    } finally {
      client.close(force: true);
    }
  }
  throw error;
}

List<Ayah> parseSurah(String json) => [
      for (final a in (jsonDecode(json)['result'] as List))
        Ayah(int.parse('${a['aya']}'), '${a['arabic_text']}',
            '${a['translation']}'),
    ];

/// Teks Arab dan terjemahan Indonesia (quranenc.com), disimpan untuk offline.
Future<List<Ayah>> loadSurah(int surah) async {
  final file = File('$quranCacheDir/text/$surah.json');
  if (await file.exists()) {
    try {
      return parseSurah(await file.readAsString());
    } catch (_) {}
  }
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
  try {
    final res = await (await client.getUrl(Uri.parse(
            'https://quranenc.com/api/v1/translation/sura/indonesian_affairs/$surah')))
        .close();
    if (res.statusCode != 200) {
      throw HttpException('Server menjawab ${res.statusCode}');
    }
    final body = await res
        .transform(utf8.decoder)
        .join()
        .timeout(const Duration(seconds: 30));
    final ayat = parseSurah(body);
    await file.parent.create(recursive: true);
    await file.writeAsString(body);
    return ayat;
  } finally {
    client.close(force: true);
  }
}
