import 'dart:async';
import 'dart:convert';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:url_launcher/url_launcher.dart';

import 'api.dart';
import 'host_stage.dart';
import 'import_sheet.dart';
import 'models.dart';
import 'party_state.dart';
import 'strings.dart';
import 'playback/native_adapters.dart';
import 'youtube_host.dart';

const ink = Color(0xff12101d);
const surface = Color(0xff211d30);
const muted = Color(0xffb2adc5);
const lime = Color(0xffd4ff71);

bool computeCanHost({required bool web, required TargetPlatform platform}) =>
    web || platform == TargetPlatform.android || platform == TargetPlatform.iOS;

class SongVoterApp extends StatelessWidget {
  const SongVoterApp({super.key, this.state});
  final PartyState? state;
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'SongVoter',
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    supportedLocales: const [Locale('en'), Locale('de')],
    locale: kIsWeb && ['en', 'de'].contains(Uri.base.queryParameters['lang'])
        ? Locale(Uri.base.queryParameters['lang']!)
        : null,
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      scaffoldBackgroundColor: ink,
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xffac8bfa),
        brightness: Brightness.dark,
        primary: lime,
        surface: surface,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surface,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide.none,
        ),
        contentPadding: const EdgeInsets.all(20),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
        ),
      ),
      dividerColor: const Color(0xff383147),
    ),
    home: PartyHome(state: state),
  );
}

class PartyHome extends StatefulWidget {
  const PartyHome({super.key, this.state});
  final PartyState? state;
  @override
  State<PartyHome> createState() => _PartyHomeState();
}

class _PartyHomeState extends State<PartyHome> {
  late final PartyState state;
  final search = TextEditingController(), code = TextEditingController();
  StreamSubscription<Uri>? _links;
  int tab = 0;
  String? initialInvite;
  (String, bool)? hostDraft;
  bool get canHost =>
      computeCanHost(web: kIsWeb, platform: defaultTargetPlatform);
  @override
  void initState() {
    super.initState();
    state = widget.state ?? PartyState(SongVoterApi());
    final path = Uri.base.pathSegments;
    initialInvite = path.length == 2 && path.first == "join"
        ? PartyState.inviteCode(path.last)
        : null;
    unawaited(start());
    if (!kIsWeb) {
      _links = AppLinks().uriLinkStream.listen((uri) {
        unawaited(handleLink(uri));
      });
    }
  }

  Future<void> start() async {
    if (!state.ready) await state.initialize(initialInvite);
    if (!mounted || !state.ready) return;
    if (kIsWeb) {
      await handleLink(Uri.base);
    } else {
      final link = await AppLinks().getInitialLink();
      if (link != null && mounted) await handleLink(link);
    }
  }

  Future<void> handleLink(Uri uri) async {
    if (!state.ready) return;
    final invite = PartyState.inviteCode(uri.toString());
    if (invite != null && invite != initialInvite) await state.join(invite);
    if (uri.queryParameters['oauthError'] != null) {
      state.error = 'Connection expired. Choose a service to try again.';
      state.changed();
    }
    final provider = uri.queryParameters['import'];
    if (provider != 'youtube' && !(spotifyTest && provider == 'spotify')) {
      return;
    }
    final saved = await state.api.storage.read(key: 'musicImport');
    if (saved == null) return;
    final pending = jsonDecode(saved) as Map<String, dynamic>;
    if (pending['state'] != uri.queryParameters['state'] ||
        pending['provider'] != provider) {
      return;
    }
    await state.perform(() async {
      await state.api.request('POST', '/api/import/$provider/complete', {
        'state': pending['state'],
        'proof': pending['proof'],
        'receipt': uri.queryParameters['receipt'],
      });
      await state.api.storage.delete(key: 'musicImport');
      if (pending['playlist'] == true) state.youtubeMode = true;
    });
    if (pending['playlist'] == true) return;
    if (mounted) await showImport(provider!, autoConnect: false);
  }

  Future<void> showImport(
    String provider, {
    bool autoConnect = true,
    bool linkMode = false,
  }) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => ImportSheet(
      state: state,
      provider: provider,
      autoConnect: autoConnect,
      linkMode: linkMode,
    ),
  );

  Widget importActions(bool hosting) => Container(
    // Refresh web accessibility bounds when the saved-favourites action appears.
    key: ValueKey(state.favourites.isNotEmpty),
    padding: EdgeInsets.all(hosting ? 8 : 20),
    margin: const EdgeInsets.only(bottom: 24),
    decoration: BoxDecoration(
      color: surface,
      borderRadius: BorderRadius.circular(22),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!hosting) ...[
          Text(
            context.german
                ? 'Deine Musik ist schon da.'
                : 'Your music is already out there.',
            style: const TextStyle(fontSize: 21, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          Text(
            context.german
                ? 'Bring eine Lieblingsliste mit – ohne jeden Song einzeln zu suchen.'
                : 'Bring a favourite list — no need to search for every song.',
            style: const TextStyle(color: muted),
          ),
          const SizedBox(height: 16),
        ],
        if (!hosting && state.favourites.isNotEmpty && state.party != null) ...[
          FilledButton.icon(
            onPressed: state.busy
                ? null
                : () async {
                    await state.useFavourites();
                    if (mounted && state.error == null) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            context.tr('Your favourites are in the party.'),
                          ),
                        ),
                      );
                    }
                  },
            icon: const Icon(Icons.favorite),
            label: Text(context.tr('Use my favourites')),
          ),
          const SizedBox(height: 12),
        ],
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            OutlinedButton.icon(
              onPressed: state.busy ? null : () => showImport('youtube'),
              icon: const Icon(Icons.smart_display_outlined),
              label: const Text('YouTube'),
            ),
            if (spotifyTest)
              OutlinedButton.icon(
                onPressed: state.busy ? null : () => showImport('spotify'),
                icon: const Icon(Icons.music_note),
                label: const Text('Spotify'),
              ),
          ],
        ),
        if (!hosting)
          TextButton(
            onPressed: state.busy
                ? null
                : () =>
                      showImport('youtube', autoConnect: false, linkMode: true),
            child: Text(
              context.german
                  ? 'YouTube-Playlistlink verwenden'
                  : 'Use a YouTube playlist link',
            ),
          ),
      ],
    ),
  );

  @override
  void dispose() {
    unawaited(_links?.cancel());
    if (widget.state == null) state.dispose();
    search.dispose();
    code.dispose();
    super.dispose();
  }

  Future<void> host() async {
    var (name, spotify) = hostDraft ?? (context.tr('My house party'), false);
    final result = await showDialog<(String, bool)>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: Text(context.tr('Make room for everyone’s music')),
          scrollable: true,
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  initialValue: name,
                  onChanged: (value) => update(() => name = value),
                  onFieldSubmitted: (value) {
                    if (value.trim().isNotEmpty) {
                      Navigator.pop(context, (value.trim(), spotify));
                    }
                  },
                  maxLength: 30,
                  decoration: InputDecoration(
                    labelText: context.tr('Party name'),
                    errorText: name.trim().isEmpty
                        ? context.tr('Enter a party name.')
                        : null,
                  ),
                ),
                if (kIsWeb)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.library_music_outlined),
                    title: Text(context.tr('Local MP3s')),
                    subtitle: Text(
                      context.tr('Mix files here or open requests in YouTube.'),
                    ),
                  )
                else if (!spotify)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.smart_display_outlined),
                    title: Text('YouTube'),
                    subtitle: Text(context.tr('Play videos on this device')),
                  ),
                if (spotifyTest && !kIsWeb)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: spotify,
                    onChanged: (value) => update(() => spotify = value),
                    title: Text(context.tr('Test Spotify instead')),
                    subtitle: Text(
                      context.tr(
                        'Uses the Spotify app and your Premium account',
                      ),
                    ),
                  ),
                if (!kIsWeb)
                  Text(
                    context.tr(
                      'You can also play music files from this device.',
                    ),
                    style: const TextStyle(color: muted),
                  ),
                const SizedBox(height: 8),
                Text(
                  context.tr(
                    'Keep this screen open and connect your speakers. Guests only need the QR code.',
                  ),
                  style: TextStyle(color: muted),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(context.tr('Cancel')),
            ),
            FilledButton(
              onPressed: name.trim().isEmpty
                  ? null
                  : () => Navigator.pop(context, (name.trim(), spotify)),
              child: Text(context.tr('Create party')),
            ),
          ],
        ),
      ),
    );
    if (result != null) {
      hostDraft = result;
      if (result.$2) {
        await state.perform(() => SpotifyPlayback.authorize(state.api));
        if (state.error != null) return;
      }
      await state.create(result.$1, [result.$2 ? 'spotify' : 'youtube']);
      if (state.party != null) hostDraft = null;
    }
  }

  void submitJoin() {
    final trimmed = code.text.trim();
    if (trimmed != code.text) code.text = trimmed;
    unawaited(state.join(trimmed));
  }

  Future<void> leave() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          state.isOwner
              ? context.tr('End this party?')
              : context.tr('Leave this party?'),
        ),
        content: Text(
          state.isOwner
              ? context.tr(
                  state.youtubeMode
                      ? 'The invite closes and sync ends. YouTube keeps playing in its own tab.'
                      : 'Playback stops and the invite closes. Everyone keeps their favourites.',
                )
              : context.tr('Your favourites stay saved for the next party.'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.tr('Stay')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              state.isOwner ? context.tr('End party') : context.tr('Leave'),
            ),
          ),
        ],
      ),
    );
    if (yes == true) await state.leave();
  }

  Future<void> showAccountInfo() async {
    final status = state.api.request('GET', '/api/import/spotify/lists');
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.tr('Your device profile')),
        content: Text(
          context.tr(
            'SongVoter saves favourites on the server for this device profile. Joining a party adds them to its queue.',
          ),
        ),
        actions: [
          FutureBuilder(
            future: status,
            builder: (context, result) {
              if (result.data?['connected'] != true) {
                return const SizedBox.shrink();
              }
              return TextButton(
                onPressed: () async {
                  Navigator.pop(context);
                  await state.perform(
                    () => state.api.request('DELETE', '/api/import/spotify'),
                  );
                  if (mounted && state.error == null) {
                    ScaffoldMessenger.of(this.context).showSnackBar(
                      SnackBar(
                        content: Text(this.context.tr('Spotify disconnected.')),
                      ),
                    );
                  }
                },
                child: Text(context.tr('Disconnect Spotify')),
              );
            },
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.tr('Close')),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: state,
    builder: (context, _) {
      final party = state.party;
      final hosting = canHost && state.isOwner;
      final queue = hosting && state.youtubeMode
          ? party!.queue
                .where((entry) => entry.positive && entry.playable)
                .toList()
          : party?.queue ?? const <QueueEntry>[];
      return Scaffold(
        appBar: AppBar(
          backgroundColor: ink,
          surfaceTintColor: ink,
          centerTitle: false,
          title: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.graphic_eq_rounded, color: lime),
              SizedBox(width: 10),
              Flexible(
                child: Text(
                  'songvoter',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.w900,
                    letterSpacing: -1,
                  ),
                ),
              ),
            ],
          ),
          actions: [
            if (party != null)
              TextButton(
                onPressed: state.busy ? null : leave,
                child: Text(
                  state.isOwner ? context.tr('End party') : context.tr('Leave'),
                ),
              ),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: IconButton(
                tooltip: context.tr('Your device profile'),
                onPressed: state.ready && !state.busy ? showAccountInfo : null,
                icon: const Icon(Icons.account_circle_outlined, color: muted),
              ),
            ),
          ],
        ),
        body: SafeArea(
          child: !state.ready
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(28),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Never an empty screen: spin while there is nothing
                        // to explain, and only ask to retry once there is an
                        // actual error to retry from.
                        if (state.error == null)
                          const CircularProgressIndicator(),
                        const SizedBox(height: 24),
                        Text(
                          state.error == null
                              ? context.tr('Getting your guest profile ready…')
                              : context.tr(state.error!),
                          textAlign: TextAlign.center,
                        ),
                        if (state.error != null) ...[
                          const SizedBox(height: 16),
                          FilledButton(
                            onPressed: () => state.initialize(initialInvite),
                            child: Text(context.tr('Try again')),
                          ),
                        ],
                      ],
                    ),
                  ),
                )
              : Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1120),
                    child: Column(
                      children: [
                        if (state.busy)
                          const LinearProgressIndicator(minHeight: 2),
                        if (state.error != null)
                          Container(
                            width: double.infinity,
                            margin: const EdgeInsets.fromLTRB(20, 8, 20, 8),
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: const Color(0xff452b35),
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Row(
                              children: [
                                const Icon(Icons.info_outline),
                                const SizedBox(width: 12),
                                Expanded(child: Text(context.tr(state.error!))),
                                IconButton(
                                  tooltip: context.tr('Dismiss'),
                                  onPressed: () {
                                    state.error = null;
                                    state.changed();
                                  },
                                  icon: const Icon(Icons.close),
                                ),
                              ],
                            ),
                          ),
                        Expanded(
                          child: RefreshIndicator(
                            onRefresh: state.refresh,
                            child: partyScroll(
                              party: party,
                              hosting: hosting,
                              children: [
                                if (!hosting) ...[
                                  Row(
                                    children: [
                                      Container(
                                        width: 8,
                                        height: 8,
                                        decoration: const BoxDecoration(
                                          color: lime,
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          party == null
                                              ? context.tr(
                                                  'GOOD MUSIC. GREAT COMPANY.',
                                                )
                                              : context.german
                                              ? 'LIVE-PARTY · ${party.members} ${party.members == 1 ? 'PERSON' : 'PERSONEN'}'
                                              : 'LIVE PARTY · ${party.members} ${party.members == 1 ? 'PERSON' : 'PEOPLE'}',
                                          style: const TextStyle(
                                            color: lime,
                                            fontSize: 12,
                                            fontWeight: FontWeight.w800,
                                            letterSpacing: 1.2,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 14),
                                  Text(
                                    party?.name ??
                                        context.tr(
                                          'Your favourites.\nEveryone’s party.',
                                        ),
                                    style: TextStyle(
                                      fontSize:
                                          MediaQuery.sizeOf(context).width < 500
                                          ? 38
                                          : 58,
                                      fontWeight: FontWeight.w900,
                                      height: 1.05,
                                      letterSpacing: -1.5,
                                    ),
                                  ),
                                  const SizedBox(height: 16),
                                  Text(
                                    party == null
                                        ? context.tr(
                                            'Bring the songs you love. Let the room choose what’s next.',
                                          )
                                        : context.tr(
                                            'Add a song. Heart your favourites. We’ll take care of the queue.',
                                          ),
                                    style: const TextStyle(
                                      color: muted,
                                      fontSize: 17,
                                      height: 1.5,
                                    ),
                                  ),
                                  const SizedBox(height: 28),
                                ],
                                if (party == null) ...[
                                  Container(
                                    padding: const EdgeInsets.all(20),
                                    decoration: BoxDecoration(
                                      color: surface,
                                      borderRadius: BorderRadius.circular(22),
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        Text(
                                          context.tr('Got an invite?'),
                                          style: TextStyle(
                                            fontSize: 21,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                        const SizedBox(height: 8),
                                        Text(
                                          context.tr(
                                            'Scan the host’s QR or enter the party code.',
                                          ),
                                          style: TextStyle(color: muted),
                                        ),
                                        const SizedBox(height: 16),
                                        joinControls(),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(height: 16),
                                  if (canHost)
                                    FilledButton.icon(
                                      onPressed: state.busy ? null : host,
                                      icon: const Icon(
                                        Icons.speaker_group_outlined,
                                      ),
                                      label: Text(context.tr('Host a party')),
                                    )
                                  else
                                    OutlinedButton.icon(
                                      onPressed: () => launchUrl(
                                        Uri.parse(
                                          'https://songvoter.party/downloads/songvoter.apk',
                                        ),
                                        mode: LaunchMode.externalApplication,
                                      ),
                                      icon: const Icon(Icons.phone_android),
                                      label: Text(
                                        context.tr('Get the Android host app'),
                                      ),
                                    ),
                                  if (kIsWeb)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 8),
                                      child: TextButton(
                                        onPressed: () => launchUrl(
                                          Uri.parse(
                                            'https://songvoter.party/downloads/songvoter.apk',
                                          ),
                                          mode: LaunchMode.externalApplication,
                                        ),
                                        child: Text(
                                          context.tr(
                                            'Prefer the Android app? Download it here.',
                                          ),
                                        ),
                                      ),
                                    ),
                                  const SizedBox(height: 32),
                                ],
                                if (party?.currentSong != null && !hosting)
                                  Container(
                                    padding: const EdgeInsets.all(18),
                                    margin: const EdgeInsets.only(bottom: 28),
                                    decoration: BoxDecoration(
                                      gradient: const LinearGradient(
                                        colors: [
                                          Color(0xff3c2b60),
                                          Color(0xff242037),
                                        ],
                                      ),
                                      borderRadius: BorderRadius.circular(18),
                                    ),
                                    child: Row(
                                      children: [
                                        const Icon(
                                          Icons.equalizer,
                                          color: lime,
                                          size: 32,
                                        ),
                                        const SizedBox(width: 16),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                context.tr('NOW PLAYING'),
                                                style: TextStyle(
                                                  color: lime,
                                                  fontSize: 11,
                                                  letterSpacing: 1.5,
                                                ),
                                              ),
                                              Text(
                                                party!.currentSong!.title,
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.bold,
                                                  fontSize: 17,
                                                ),
                                              ),
                                              Text(
                                                party.currentSong!.artist,
                                                style: const TextStyle(
                                                  color: muted,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                if (party == null) importActions(hosting),
                                TextField(
                                  controller: search,
                                  textInputAction: TextInputAction.search,
                                  decoration: InputDecoration(
                                    labelText: context.tr(
                                      'Find a song or paste a link',
                                    ),
                                    hintText: context.tr(
                                      spotifyTest
                                          ? 'YouTube or Spotify'
                                          : 'YouTube or YouTube Music',
                                    ),
                                    prefixIcon: const Icon(Icons.search),
                                    suffixIcon: IconButton(
                                      tooltip: context.tr('Search songs'),
                                      onPressed: state.searching
                                          ? null
                                          : () => state.search(search.text),
                                      icon: const Icon(
                                        Icons.arrow_forward_rounded,
                                      ),
                                    ),
                                  ),
                                  onSubmitted: state.search,
                                ),
                                if (state.searching)
                                  Padding(
                                    padding: EdgeInsets.all(16),
                                    child: LinearProgressIndicator(),
                                  ),
                                for (final warning in state.searchWarnings)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 12),
                                    child: Text(
                                      context.tr(warning),
                                      style: const TextStyle(color: muted),
                                    ),
                                  ),
                                if (state.unavailableVideo case final video?)
                                  Align(
                                    alignment: Alignment.centerLeft,
                                    child: YouTubeMusicButton(video),
                                  ),
                                if (state.results.isNotEmpty) ...[
                                  const SizedBox(height: 22),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          context.tr('Search results'),
                                          style: TextStyle(
                                            fontSize: 20,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ),
                                      TextButton(
                                        onPressed: () {
                                          state.results = [];
                                          state.searchWarnings = [];
                                          search.clear();
                                          state.changed();
                                        },
                                        child: Text(context.tr('Clear')),
                                      ),
                                    ],
                                  ),
                                  for (final song in state.results)
                                    songRow(song),
                                ],
                                const SizedBox(height: 30),
                                if (party != null)
                                  Row(
                                    children: [
                                      Expanded(
                                        child: SegmentedButton<int>(
                                          showSelectedIcon: false,
                                          segments: [
                                            ButtonSegment(
                                              value: 0,
                                              label: Text(
                                                context.tr('Up next'),
                                              ),
                                              icon: Icon(Icons.queue_music),
                                            ),
                                            ButtonSegment(
                                              value: 1,
                                              label: Text(
                                                context.tr('Your favourites'),
                                              ),
                                              icon: Icon(
                                                Icons.favorite_outline,
                                              ),
                                            ),
                                          ],
                                          selected: {tab},
                                          onSelectionChanged: (value) =>
                                              setState(() => tab = value.first),
                                        ),
                                      ),
                                    ],
                                  )
                                else
                                  Text(
                                    context.tr('Your favourites'),
                                    style: const TextStyle(
                                      fontSize: 20,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                const SizedBox(height: 18),
                                if (party != null && tab == 0) ...[
                                  if (queue.isEmpty)
                                    empty(
                                      context.tr('The dance floor is yours.'),
                                      context.tr(
                                        'Add the first song and get everyone moving.',
                                      ),
                                    ),
                                  for (var i = 0; i < queue.length; i++)
                                    songRow(
                                      queue[i].song,
                                      entry: queue[i],
                                      position: i + 1,
                                    ),
                                ] else ...[
                                  if (state.favourites.isEmpty)
                                    empty(
                                      context.tr(
                                        'Every party starts with a favourite.',
                                      ),
                                      context.tr(
                                        'Search for a song above. Your picks will follow you to the next party.',
                                      ),
                                    ),
                                  for (final song in state.favourites)
                                    songRow(song),
                                ],
                                if (party != null) importActions(hosting),
                                const SizedBox(height: 22),
                                Text(
                                  context.tr(
                                    'Free to join. Free to add. Everyone gets a say.',
                                  ),
                                  textAlign: TextAlign.center,
                                  style: TextStyle(color: muted, fontSize: 12),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
        ),
      );
    },
  );

  Widget joinControls() => LayoutBuilder(
    builder: (context, constraints) {
      final stacked = constraints.maxWidth < 300;
      final field = TextField(
        controller: code,
        autocorrect: false,
        textInputAction: TextInputAction.go,
        decoration: InputDecoration(
          labelText: context.tr('Party code or invite link'),
          floatingLabelBehavior: FloatingLabelBehavior.always,
          fillColor: ink,
        ),
        onSubmitted: (_) => submitJoin(),
      );
      return Flex(
        direction: stacked ? Axis.vertical : Axis.horizontal,
        crossAxisAlignment: stacked
            ? CrossAxisAlignment.stretch
            : CrossAxisAlignment.center,
        children: [
          if (stacked) field else Expanded(child: field),
          const SizedBox(width: 12, height: 12),
          FilledButton(
            onPressed: state.busy ? null : submitJoin,
            child: Text(context.tr('Join')),
          ),
        ],
      );
    },
  );

  Widget partyScroll({
    required Party? party,
    required bool hosting,
    required List<Widget> children,
  }) => CustomScrollView(
    key: ValueKey(party?.id ?? 'home'),
    slivers: [
      // Keep playback mounted when the host scrolls away.
      if (hosting)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: HostStage(key: ValueKey(party!.id), state: state),
          ),
        ),
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 40),
        sliver: SliverList.list(children: children),
      ),
    ],
  );

  Widget empty(String title, String description) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 32),
    child: Column(
      children: [
        const Icon(
          Icons.music_note_rounded,
          size: 42,
          color: Color(0xffac8bfa),
        ),
        const SizedBox(height: 16),
        Text(
          title,
          textAlign: TextAlign.center,
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
        ),
        const SizedBox(height: 8),
        Text(
          description,
          textAlign: TextAlign.center,
          style: const TextStyle(color: muted, height: 1.5),
        ),
      ],
    ),
  );

  Future<void> toggleSong(Song song, bool selected, bool queued) async {
    if (state.busy) return;
    final inParty = state.party != null;
    await state.favourite(song, !selected);
    if (!mounted || state.error != null || !inParty) return;
    final message = selected
        ? 'Vote removed'
        : queued
        ? 'Vote added'
        : 'Song requested';
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(context.tr(message))));
  }

  Widget songRow(Song song, {QueueEntry? entry, int? position}) {
    final queueEntry =
        entry ??
        state.party?.queue.where((e) => e.song.id == song.id).firstOrNull;
    final favourite = state.party != null
        ? queueEntry?.favourite ?? false
        : state.favourites.any((s) => s.id == song.id);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Container(
        decoration: BoxDecoration(
          color: surface,
          borderRadius: BorderRadius.circular(16),
        ),
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 6,
          ),
          leading:
              position != null &&
                  state.isOwner &&
                  state.youtubeMode &&
                  song.youtubeId != null
              ? IconButton(
                  tooltip: context.tr('Play request'),
                  onPressed: () => openYoutube(state, [song.youtubeId!]),
                  icon: const Icon(Icons.play_circle_outline, color: lime),
                )
              : position != null
              ? SizedBox(
                  width: 28,
                  child: Text(
                    '$position',
                    style: const TextStyle(color: muted, fontSize: 18),
                  ),
                )
              : ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: song.sources.firstOrNull?.thumbnail != null
                      ? Image.network(
                          song.sources.first.thumbnail!,
                          width: 48,
                          height: 48,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) =>
                              const Icon(Icons.music_note, size: 36),
                        )
                      : const Icon(
                          Icons.music_note,
                          size: 36,
                          color: Color(0xffac8bfa),
                        ),
                ),
          title: Text(
            song.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          subtitle: Text(
            '${song.artist}\n${song.sources.map((s) => s.platform == 'youtube' ? 'YouTube' : 'Spotify').join(' · ')}${entry != null && !entry.playable
                ? context.german
                      ? ' · Wartet auf die Verbindung des Hosts'
                      : ' · Waiting for host to connect'
                : ''}',
            style: const TextStyle(color: muted, fontSize: 12, height: 1.5),
          ),
          trailing: IconButton.filledTonal(
            tooltip: state.party != null
                ? context.tr(
                    favourite
                        ? 'Remove vote'
                        : queueEntry == null
                        ? 'Request song'
                        : 'Vote for song',
                  )
                : favourite
                ? context.german
                      ? '${song.title} aus Favoriten entfernen'
                      : 'Remove ${song.title} from favourites'
                : context.german
                ? '${song.title} zu Favoriten hinzufügen'
                : 'Add ${song.title} to favourites',
            onPressed: state.busy
                ? null
                : () => toggleSong(song, favourite, queueEntry != null),
            icon: Icon(
              favourite ? Icons.favorite : Icons.favorite_border,
              color: favourite ? lime : null,
            ),
          ),
        ),
      ),
    );
  }
}
