class LocalPlaylist {
  final String id;
  final String name;
  final List<String> songIds;
  final int createdAtMs;
  final String? coverUrl;
  final String source; // 'local', 'spotify', 'youtube'

  const LocalPlaylist({
    required this.id,
    required this.name,
    required this.songIds,
    required this.createdAtMs,
    this.coverUrl,
    this.source = 'local',
  });

  LocalPlaylist copyWith({
    String? name,
    List<String>? songIds,
    String? coverUrl,
    String? source,
  }) {
    return LocalPlaylist(
      id: id,
      name: name ?? this.name,
      songIds: songIds ?? this.songIds,
      createdAtMs: createdAtMs,
      coverUrl: coverUrl ?? this.coverUrl,
      source: source ?? this.source,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'name': name,
      'songIds': songIds,
      'createdAtMs': createdAtMs,
      'coverUrl': coverUrl,
      'source': source,
    };
  }

  factory LocalPlaylist.fromMap(Map<dynamic, dynamic> map) {
    final rawIds = map['songIds'];
    final ids = rawIds is List
        ? rawIds.map((e) => e.toString()).toList()
        : <String>[];
    return LocalPlaylist(
      id: (map['id'] ?? '').toString(),
      name: (map['name'] ?? 'Playlist').toString(),
      songIds: ids,
      createdAtMs: (map['createdAtMs'] as num?)?.toInt() ?? 0,
      coverUrl: map['coverUrl']?.toString(),
      source: (map['source'] ?? 'local').toString(),
    );
  }
}
