class SongSource {
  SongSource.fromJson(Map<String, dynamic> json)
    : platform = json['platform'] as String,
      id = json['externalId'] as String,
      artist = json['artist'] as String? ?? '',
      thumbnail = json['thumbnail'] as String?,
      durationMs = json['durationMs'] as int? ?? 0,
      bpm = (json['bpm'] as num?)?.toDouble();
  final String platform, id, artist;
  final String? thumbnail;
  final int durationMs;
  final double? bpm;
}

class Song {
  Song.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String,
      title = json['title'] as String,
      sources = (json['occurences'] as List? ?? [])
          .map((e) => SongSource.fromJson(e as Map<String, dynamic>))
          .toList();
  final String id, title;
  final List<SongSource> sources;
  String? get youtubeId => sources
      .where(
        (s) =>
            s.platform == 'youtube' &&
            RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(s.id),
      )
      .firstOrNull
      ?.id;
  String get artist => sources.firstOrNull?.artist ?? '';
}

class QueueEntry {
  QueueEntry.fromJson(Map<String, dynamic> json)
    : song = Song.fromJson(json['song'] as Map<String, dynamic>),
      favourite = json['favourite'] as bool,
      playable = json['playable'] as bool,
      votes = json['votes'] as int,
      positive = (json['score'] as num? ?? json['votes'] as int) > 0;
  final Song song;
  final bool favourite, playable, positive;
  final int votes;
}

class Party {
  Party.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String,
      name = json['name'] as String,
      ownerId = json['ownerId'] as String,
      joinUrl = json['joinUrl'] as String?,
      code = json['code'] as String?,
      version = json['version'] as int,
      members = json['members'] as int,
      platforms = (json['platforms'] as List).cast<String>(),
      currentSong = json['currentSong'] == null
          ? null
          : Song.fromJson(json['currentSong'] as Map<String, dynamic>),
      nextSong = json['nextSong'] == null
          ? null
          : Song.fromJson(json['nextSong'] as Map<String, dynamic>),
      queue = (json['queue'] as List)
          .map((e) => QueueEntry.fromJson(e as Map<String, dynamic>))
          .toList();
  final String id, name, ownerId;
  final String? joinUrl, code;
  final int version, members;
  final List<String> platforms;
  final Song? currentSong, nextSong;
  final List<QueueEntry> queue;

  // Mirror the saved YouTube playlist, including a request still playing
  // after its last voter leaves.
  List<String> get youtubeQueue => <String>{
    ?currentSong?.youtubeId,
    for (final entry in queue)
      if (entry.playable && entry.positive) ?entry.song.youtubeId,
  }.take(30).toList();
}
