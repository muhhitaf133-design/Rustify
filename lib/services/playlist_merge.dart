/// Gabungkan hasil sinkron Spotify dengan isi playlist lama.
/// [allKeys] urutan lagu di Spotify sekarang, [oldMap] kunci -> id dari sinkron
/// lalu, [newMap] kunci -> id lagu yang baru dicocokkan.
({List<String> ids, Map<String, String> map}) mergeSynced({
  required List<String> allKeys,
  required Map<String, String> oldMap,
  required Map<String, String> newMap,
  required List<String> oldIds,
}) {
  final map = <String, String>{};
  final ids = <String>[];
  for (final key in allKeys) {
    final id = newMap[key] ?? oldMap[key];
    if (id == null) continue;
    map[key] = id;
    if (!ids.contains(id)) ids.add(id);
  }
  // Lagu yang ditambahkan manual (bukan dari Spotify) tetap dipertahankan.
  final fromSpotify = oldMap.values.toSet();
  if (oldMap.isNotEmpty) {
    for (final id in oldIds) {
      if (!fromSpotify.contains(id) && !ids.contains(id)) ids.add(id);
    }
  }
  return (ids: ids, map: map);
}
