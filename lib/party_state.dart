import 'dart:async';

import 'package:flutter/foundation.dart';

import 'api.dart';
import 'models.dart';

class PartyState extends ChangeNotifier {
  PartyState(this.api);
  final SongVoterApi api;
  Party? party;
  List<Song> favourites = [], results = [];
  String? listId, error, unavailableVideo;
  List<String> searchWarnings = [];
  bool ready = false, busy = false, searching = false;
  bool youtubeMode = false, remoteConnected = false;
  Timer? _poll;
  bool _refreshing = false, _disposed = false;
  int _generation = 0;
  // The exact error message refresh() itself last set, if any. A later
  // successful refresh only clears `error` when it still matches this —
  // so an unrelated action error the user hasn't seen yet is left alone.
  String? _lastRefreshError;
  bool get isOwner => party != null && party!.ownerId == api.userId;

  void changed() {
    if (!_disposed) notifyListeners();
  }

  Future<void> perform(Future<void> Function() action) async {
    if (busy) return;
    _generation++;
    busy = true;
    error = null;
    changed();
    try {
      await action();
    } catch (e) {
      error = e is ApiError
          ? e.message
          : 'Connection interrupted. Please try again.';
    } finally {
      busy = false;
      changed();
    }
  }

  Future<void> initialize([String? invite]) => perform(() async {
    await api.connect();
    await loadFavourites();
    ready = true;
    _poll?.cancel();
    _poll = Timer.periodic(const Duration(seconds: 4), (_) {
      if (party != null && !busy) unawaited(refresh());
    });
    if (invite != null) {
      party = Party.fromJson(
        await api.request('POST', '/api/party/$invite/join')
            as Map<String, dynamic>,
      );
    } else {
      await refresh();
    }
  });

  Future<void> loadFavourites() async {
    final data = await api.request(
      'GET',
      '/api/lists/favourites',
    ) as Map<String, dynamic>;
    listId = data['id'] as String;
    favourites = (data['songs'] as List)
        .map((s) => Song.fromJson(s as Map<String, dynamic>))
        .toList();
  }

  Future<void> refresh() async {
    if (_refreshing) return;
    _refreshing = true;
    final generation = _generation;
    try {
      final data =
          await api.request('GET', '/api/party') as Map<String, dynamic>;
      if (generation == _generation) {
        party = Party.fromJson(data);
        if (error != null && error == _lastRefreshError) error = null;
        _lastRefreshError = null;
      }
    } on ApiError catch (e) {
      if (generation == _generation && e.status == 404) {
        // A party that just disappeared (ended or a kick) deserves an
        // explanation; a guest who was never in one, or who left/ended it
        // themselves, should not see a notice at all.
        final hadParty = party != null;
        party = null;
        _lastRefreshError = null;
        if (hadParty) {
          error = 'This party has ended. Your favourites are saved for the next one.';
        }
      } else if (generation == _generation) {
        error = e.message;
        _lastRefreshError = e.message;
      }
    } catch (_) {
      if (generation == _generation) {
        error = 'Reconnecting to the party…';
        _lastRefreshError = error;
      }
    } finally {
      _refreshing = false;
      changed();
    }
  }

  Future<void> join(String input) => perform(() async {
    final code = inviteCode(input);
    if (code == null) {
      throw ApiError('Enter the party code or paste its invite link.');
    }
    _generation++;
    party = Party.fromJson(
      await api.request('POST', '/api/party/$code/join')
          as Map<String, dynamic>,
    );
    ready = true;
  });

  static String? inviteCode(String input) {
    final value = input.trim();
    final uri = Uri.tryParse(value);
    final code =
        uri != null &&
            uri.scheme == 'https' &&
            uri.host == 'songvoter.party' &&
            uri.pathSegments.length == 2 &&
            uri.pathSegments.first == 'join'
        ? uri.pathSegments.last
        : value;
    return RegExp(r'^[a-f0-9]{12}$', caseSensitive: false).hasMatch(code)
        ? code.toLowerCase()
        : null;
  }

  Future<void> create(String name, List<String> platforms) => perform(() async {
    _generation++;
    youtubeMode = false;
    party = Party.fromJson(
      await api.request('POST', '/api/party', {
        'name': name,
        'supportedPlatforms': platforms,
      }) as Map<String, dynamic>,
    );
  });

  Future<void> search(String term) async {
    if (searching) return;
    final trimmed = term.trim();
    results = [];
    unavailableVideo = null;
    error = null;
    if (trimmed.length < 2) {
      searchWarnings = ['Enter at least two characters to search.'];
      changed();
      return;
    }
    searching = true;
    searchWarnings = [];
    changed();
    try {
      final data = await api.request(
        'GET',
        '/api/songs/search?term=${Uri.encodeQueryComponent(trimmed)}',
      ) as Map<String, dynamic>;
      results = data.containsKey('songs')
          ? (data['songs'] as List)
                .map((s) => Song.fromJson(s as Map<String, dynamic>))
                .toList()
          : [Song.fromJson(data)];
      searchWarnings = (data['warnings'] as List? ?? []).cast<String>();
      if (results.isEmpty && searchWarnings.isEmpty) {
        searchWarnings = [
          'No songs found. Try another artist or paste a song link.',
        ];
      }
    } catch (e) {
      if (e is ApiError &&
          e.message == 'This song is unavailable for playback.') {
        final uri = Uri.tryParse(trimmed);
        final id = uri?.queryParameters['v'] ?? uri?.pathSegments.lastOrNull;
        if (id != null && RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(id)) {
          unavailableVideo = id;
        }
        searchWarnings = [
          'YouTube can’t play this video here. Search for another version.',
        ];
      } else {
        error = e is ApiError
            ? e.message
            : 'Search is unavailable. Please retry.';
      }
    } finally {
      searching = false;
      changed();
    }
  }

  Future<void> favourite(Song song, bool value) => perform(() async {
    if (party != null) {
      final data = value
          ? await api.request('POST', '/api/party/add', [song.id])
          : await api.request('POST', '/api/party/removeVote/${song.id}');
      party = Party.fromJson(data as Map<String, dynamic>);
    } else {
      await api.request(
        value ? 'POST' : 'DELETE',
        value
            ? '/api/lists/$listId/songs'
            : '/api/lists/$listId/songs/${song.id}',
        value ? {'id': song.id} : null,
      );
    }
    await loadFavourites();
  });

  Future<void> useFavourites() => perform(() async {
    if (party == null || favourites.isEmpty) return;
    party = Party.fromJson(
      await api.request(
        'POST',
        '/api/party/add',
        favourites.take(30).map((s) => s.id).toList(),
      ) as Map<String, dynamic>,
    );
  });

  Future<Party> advance(
    int version, {
    bool local = false,
    Set<String> unavailable = const {},
  }) => _transition(local ? 'local' : 'next', {
    'version': version,
    if (!local && unavailable.isNotEmpty) 'unavailable': unavailable.toList(),
  });

  Future<Party> reportPlaying(String? songId) => _transition(
    songId == null ? 'local' : 'now-playing',
    {'version': party!.version, 'songId': ?songId},
  );

  Future<Party> _transition(String route, Map<String, dynamic> body) async {
    final generation = ++_generation;
    final updated = Party.fromJson(
      await api.request('POST', '/api/party/$route', body)
          as Map<String, dynamic>,
    );
    if (generation != _generation) {
      throw ApiError('The party changed. Please retry.', 409);
    }
    _generation++;
    party = updated;
    changed();
    return updated;
  }

  Future<void> leave() => perform(() async {
    await api.request('POST', '/api/party/leave');
    _generation++;
    party = null;
  });

  @override
  void dispose() {
    _disposed = true;
    _poll?.cancel();
    api.dispose();
    super.dispose();
  }
}
