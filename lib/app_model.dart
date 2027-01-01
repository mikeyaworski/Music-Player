import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'core/backup.dart';
import 'core/files.dart';
import 'core/importer.dart';
import 'core/later.dart';
import 'core/library.dart';
import 'core/loudness.dart';
import 'core/playlists.dart';
import 'core/remote_secret.dart';
import 'core/secure_link.dart';
import 'core/shortcuts.dart';
import 'core/song.dart';
import 'core/spotify.dart';
import 'core/spotify_account.dart';
import 'core/tags.dart';
import 'core/updater.dart';
import 'core/youtube_search.dart';
import 'controls.dart';
import 'mac_tools.dart';
import 'platform.dart' as platform;
import 'player.dart';
import 'remote.dart';
import 'termux.dart';
import 'ui/theme.dart';

enum SortBy { title, artist, album, newest }

bool noScreenKeys(
  Chord _,
  ShortcutAction? _, {
  required bool typing,
  required bool repeat,
}) => false;

/// Everything the screens share.
class AppModel {
  final Library library;
  final PlaylistStore playlists;

  /// The player on this device. Screens use [controls].
  final PlayerController player;

  /// The player that is shown and controlled, which can be another device's.
  late final controls = Controls(player, library);
  late final Remote remote = Remote(
    controls,
    secret: RemoteSecret(),
    volume: platform.isPhone ? null : volume,
    setVolume: (v) => _setVolumeHere(v, done: true),
    toggleMute: _toggleMuteHere,
  );
  final Loudness loudness;
  final importer = YoutubeImport();
  final SpotifyAccount spotify;
  final later = LaterList();
  final shortcuts = KeyShortcuts();

  /// Gives a key to the screen that is open, which returns false if it has no
  /// use for it. [action] is what the key is a shortcut for, if anything.
  bool Function(
    Chord key,
    ShortcutAction? action, {
    required bool typing,
    required bool repeat,
  })
  screenKeys = noScreenKeys;

  /// Goes to a song in the list of all songs. Set by the screen with that list.
  void Function(Song song) showSong = (_) {};

  /// Null where the app doesn't update itself.
  Updater? updater;
  final File _settings;

  final ValueNotifier<SortBy> sort = ValueNotifier(SortBy.title);
  final ValueNotifier<Accent> accent = ValueNotifier(Accent.purple);
  final ValueNotifier<double> volume = ValueNotifier(100);
  final messenger = GlobalKey<ScaffoldMessengerState>();

  AppModel(
    this.library,
    this.playlists,
    this.player,
    this.loudness,
    String dataDir,
  ) : spotify = SpotifyAccount(dataDir),
      _settings = File(joinPath(dataDir, 'settings.json')) {
    importer.account = spotify;
    if (Platform.isMacOS) {
      final tools = MacTools();
      importer
        ..startProcess = tools.start
        ..killProcess = tools.stop;
    }
    player.onMessage = say;
    remote
      ..onMessage = say
      ..onListening = platform.hearBroadcasts;
    playlists.onSaveFailed = _saveFailed;
    player.addListener(_updateMediaKeys);
    controls.addListener(_updateMediaKeys);
  }

  /// Null where yt-dlp and ffmpeg don't need it.
  Termux? termux;

  /// Whether [termux] was once found to have all that an import needs.
  bool termuxReady = false;
  void setTermuxReady() {
    if (termuxReady) return;
    termuxReady = true;
    _save();
  }

  void useTermux(Termux t) {
    termux = t;
    var awake = false;
    importer
      ..startProcess = t.start
      ..killProcess = t.stop
      ..createTemp = t.createTemp
      ..addListener(() {
        if (importer.running != awake) t.keepAwake(awake = importer.running);
      });
  }

  static Future<AppModel> load() async {
    final dir = await platform.dataDir();
    final library = Library(dir);
    final loudness = Loudness(platform.createLoudnessMeter(), dir)
      ..absolute = library.absolute;
    // A plugged-in computer can work ahead through the whole library.
    if (!Platform.isAndroid) loudness.spare = () => library.songs;
    final app = AppModel(
      library,
      PlaylistStore(),
      PlayerController(
        platform.createEngine(),
        library,
        dir,
        loudness: loudness,
      ),
      loudness,
      dir,
    );
    if (Platform.isAndroid) {
      app.useTermux(Termux(await platform.sharedStorage()));
    }
    await app._restore();
    void showIcon() => platform.showIcon(app.accent.value.name);
    app.accent.addListener(showIcon);
    showIcon();
    app.updater = platform.createUpdater(dir)?..setAutomatic(app.checkUpdates);
    return app;
  }

  Future<void> _restore() async {
    String? root;
    var remoteOn = false;
    try {
      final j =
          jsonDecode(_settings.readAsStringSync()) as Map<String, dynamic>;
      root = j['root'] as String?;
      sort.value = SortBy.values.byName(j['sort'] as String);
      volume.value = (j['volume'] as num).toDouble();
      accent.value = Accent.values.byName(j['accent'] as String);
      loudness.enabled = j['normalize'] as bool;
      loudness.skipSilence = j['skipSilence'] as bool? ?? true;
      player.songHidden = j['hideSong'] as bool? ?? false;
      checkUpdates = j['checkUpdates'] as bool? ?? true;
      remoteOn = j['remote'] as bool? ?? false;
      remote.id = j['deviceId'] as String? ?? '';
      _ownMediaKeys = j['ownMediaKeys'] as bool;
      searchMusic = j['searchMusic'] as bool? ?? false;
      termuxReady = j['termuxReady'] as bool? ?? false;
      closedFolders.addAll([
        for (final f in j['closedFolders'] as List? ?? const []) '$f',
      ]);
      if (j['replacing'] case [final String old, final String by]) {
        replacing.value = (original: old, replacement: by);
      }
    } catch (_) {
      // First start, or damaged settings: use the defaults.
    }
    player.engine.setVolume(volume.value);
    if (root != null && await platform.hasStorageAccess()) {
      library.open(root);
      playlists.open(root);
      later.open(root);
      shortcuts.open(root);
      remote.secret.open(root);
      player.restore();
      if (remoteOn) await setRemote(true);
      refresh(quiet: true);
    }
  }

  void _save() => writeAtomically(
    _settings,
    jsonEncode({
      'root': library.root,
      'sort': sort.value.name,
      'volume': volume.value,
      'accent': accent.value.name,
      'normalize': loudness.enabled,
      'skipSilence': loudness.skipSilence,
      'ownMediaKeys': _ownMediaKeys,
      'hideSong': player.songHidden,
      'checkUpdates': checkUpdates,
      'remote': remote.on,
      if (remote.id.isNotEmpty) 'deviceId': remote.id,
      'searchMusic': searchMusic,
      if (termuxReady) 'termuxReady': true,
      'closedFolders': [...closedFolders],
      if (replacing.value case final r?)
        'replacing': [r.original, r.replacement],
    }),
  );

  /// The music folder and the volume are left out, as they belong to a device.
  Uint8List makeBackup() {
    playlists.reload();
    return Backup(
      playlists: {for (final p in playlists.all) p.name: p.entries},
      places: {for (final p in playlists.all) p.name: p.place},
      order: playlists.order,
      settings: {
        'sort': sort.value.name,
        'accent': accent.value.name,
        'normalize': loudness.enabled,
        'skipSilence': loudness.skipSilence,
        'ownMediaKeys': _ownMediaKeys,
        'hideSong': player.songHidden,
        'shortcuts': shortcuts.changes,
      },
      later: later.songs,
      loudness: loudness.measured,
    ).toZip();
  }

  /// [replace] says what happens to playlists that differ from the backup's.
  void restoreBackup(Backup b, {required bool replace}) {
    final n = b.playlists.length;
    final ok = tryEdit(() {
      playlists.restore(
        b.playlists,
        places: b.places,
        order: b.order,
        replace: replace,
      );
      later.add(b.later);
      if (b.settings['shortcuts'] case final Map<String, dynamic> keys) {
        shortcuts.restore({for (final e in keys.entries) e.key: '${e.value}'});
      }
    });
    if (!ok) return;
    final s = b.settings;
    sort.value = SortBy.values.asNameMap()[s['sort']] ?? sort.value;
    accent.value = Accent.values.asNameMap()[s['accent']] ?? accent.value;
    if (s['ownMediaKeys'] case final bool on) setOwnMediaKeys(on);
    if (s['hideSong'] case final bool on) player.songHidden = on;
    loudness.addMeasured(b.loudness);
    if (s['normalize'] case final bool on) loudness.enabled = on;
    player.normalizationChanged();
    if (s['skipSilence'] case final bool on when on != loudness.skipSilence) {
      setSkipSilence(on);
    }
    _save();
    say('Imported ${n == 1 ? '1 playlist' : '$n playlists'} and settings');
  }

  void setSort(SortBy by) {
    sort.value = by;
    _save();
  }

  /// Whether this device and the user's others can control each other.
  Future<void> setRemote(bool on) async {
    if (on) {
      if (remote.id.isEmpty) remote.id = base64Url.encode(randomBytes(9));
      if (remote.name.isEmpty) remote.name = await platform.deviceName();
      if (!tryEdit(remote.secret.ensure)) return;
    }
    remote.setOn(on);
    _save();
  }

  bool checkUpdates = true;
  void setCheckUpdates(bool on) {
    checkUpdates = on;
    updater?.setAutomatic(on);
    _save();
  }

  Future<void> openLink(Uri link) async {
    if (!await platform.openLink(link)) say('Couldn\'t open the browser');
  }

  /// Installs the newer version, or restarts into it once that is done.
  /// Returns what went wrong, if anything.
  Future<String?> continueUpdate() async {
    player.save();
    playlists.flush();
    if (updater!.stage != UpdateStage.installed) return updater!.update();
    return await platform.restart()
        ? null
        : 'Close the player and open it again.';
  }

  void setAccent(Accent a) {
    accent.value = a;
    _save();
  }

  bool _ownMediaKeys = true, _claimed = false;
  bool get ownMediaKeys => _ownMediaKeys;
  void setOwnMediaKeys(bool on) {
    _ownMediaKeys = on;
    _updateMediaKeys();
    _save();
  }

  void setHideSong(bool on) {
    player.songHidden = on;
    _save();
  }

  void _updateMediaKeys() {
    final claim = _ownMediaKeys && (player.hasSong || controls.hasSong);
    if (claim != _claimed) platform.claimMediaKeys(_claimed = claim);
  }

  Future<void> _findNewSongs() async {
    // A scan that is already running may have missed the newest files.
    while (library.scanning) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    await library.refresh();
    player.libraryChanged();
    loudness.poke();
  }

  /// Changes the title, artist or album in the song's file; [edits] has only
  /// the ones to change. Returns what went wrong, if anything.
  Future<String?> editTags(Song song, Map<String, String> edits) async {
    if (edits.isEmpty) return null;
    // What another device plays can have any path, also outside of the folder.
    if (library.find(song.path) == null) return 'That song isn\'t here.';
    try {
      await _writeInBackground(library.absolute(song), edits);
    } on TagWriteException catch (e) {
      return e.message;
    } on FileSystemException catch (e) {
      return 'Couldn\'t save: ${e.osError?.message ?? e.message}';
    }
    try {
      while (library.scanning) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      await library.refresh();
    } on FileSystemException {
      return null; // Saved; the next refresh will show it.
    }
    if (library.find(song.path) case final after?) {
      loudness.retagged(song, after);
      player.retagged(song.path);
      loudness.poke();
    }
    return null;
  }

  /// Songs by the ID of their video, or by their path.
  List<Song> _withIds(List<String> ids) {
    if (ids.isEmpty) return const [];
    final byId = {for (final s in library.songs) ?youtubeIdOf(s.path): s};
    return [for (final id in ids) ?(byId[id] ?? library.find(id))];
  }

  /// The songs of the last import that are in the library now.
  List<Song> get imported => _withIds(importer.ids);

  /// [links] can be several, separated by spaces or new lines.
  Future<void> importFromYoutube(
    String links, {
    required bool wholePlaylist,
    required bool makePlaylist,
    List<SpotifyPlaylist> files = const [],
    bool quiet = false,
  }) async {
    final root = library.root;
    if (root == null || importer.running) return;
    Set<String> have() => {for (final s in library.songs) ?youtubeIdOf(s.path)};
    await library.refresh(); // Files may have been added since the last look.
    final matcher = TrackMatcher(library.songs);
    final finished = await importer.run(
      links,
      root,
      have(),
      wholePlaylist: wholePlaylist,
      files: files,
      findHere: (track) => matcher.find(track)?.path,
      onPlaylist: (name, ids) async {
        if (!makePlaylist || name.isEmpty || library.root != root) return;
        await _findNewSongs();
        tryEdit(() => playlists.addMissing(name, _withIds(ids)));
      },
    );
    if (library.root != root) return;
    await _findNewSongs();
    if (!finished || quiet) return;
    say(
      'Import finished: ${importer.added} downloaded, '
      '${importer.alreadyHere} already here'
      '${importer.failures.isEmpty ? '' : ', ${importer.failures.length} failed'}'
      '${importer.notice == null ? '' : '. ${importer.notice}'}',
    );
  }

  /// Whether songs are looked up on YouTube Music rather than YouTube.
  bool searchMusic = false;
  void setSearchMusic(bool on) {
    searchMusic = on;
    _save();
  }

  YoutubeSearch newSearch() => YoutubeSearch(
    startProcess: importer.startProcess,
    killProcess: importer.killProcess,
    createTemp: importer.createTemp,
  );

  /// True once the video is in the library.
  Future<bool> importVideo(String id, {bool quiet = false}) async {
    if (importer.running) return false;
    await importFromYoutube(
      '${platform.youtubeVideo(id)}',
      wholePlaylist: false,
      makePlaylist: false,
      quiet: quiet,
    );
    return importer.problem == null && imported.isNotEmpty;
  }

  /// The paths of a song and of the one imported to take its place, until the
  /// user has decided which to keep. Remembered across restarts.
  final ValueNotifier<({String original, String replacement})?> replacing =
      ValueNotifier(null);

  void _setReplacing(({String original, String replacement})? r) {
    replacing.value = r;
    _save();
  }

  /// Both songs of [replacing]. Null if one of them is gone by now.
  ({Song original, Song replacement})? get replacingSongs {
    final r = replacing.value;
    if (r == null) return null;
    final a = library.find(r.original), b = library.find(r.replacement);
    return a == null || b == null ? null : (original: a, replacement: b);
  }

  /// Imports a video to replace [song] with. Nothing happens to [song] until
  /// [keepReplacement].
  Future<bool> importReplacement(Song song, String id) async {
    final root = library.root;
    // Only a file that this brought may be discarded again.
    // The bar that asks what to keep says enough, and a message would cover it.
    if (!await importVideo(id, quiet: true) || importer.added == 0) {
      return false;
    }
    if (library.root != root) return false;
    _setReplacing((original: song.path, replacement: imported.first.path));
    return true;
  }

  /// Deletes the original, and has the new song take its place in the
  /// playlists and the queue.
  Future<void> keepReplacement() async {
    final r = replacingSongs;
    if (r == null) return;
    // The playlists first: if anything fails, no song is lost.
    if (!tryEdit(() => playlists.replace(r.original, r.replacement))) return;
    player.replace(r.original, r.replacement);
    await _deleteOneOf(r.original, 'Replaced ${r.original.title}');
  }

  /// Deletes the new song again.
  Future<void> discardReplacement() async {
    final r = replacingSongs;
    if (r == null) return;
    final ok = tryEdit(() {
      for (final p in playlists.all) {
        if (PlaylistStore.countIn(p, [r.replacement]) > 0) {
          playlists.remove(p, [r.replacement]);
        }
      }
    });
    if (!ok) return;
    player.drop(r.replacement);
    await _deleteOneOf(r.replacement, 'Kept ${r.original.title}');
  }

  Future<void> _deleteOneOf(Song song, String done) async {
    final file = File(library.absolute(song));
    for (var tries = 1; ; tries++) {
      try {
        if (file.existsSync()) file.deleteSync();
        break;
      } on FileSystemException catch (e) {
        // Windows doesn't delete a file until the player has let go of it.
        if (tries == 10) {
          return say(
            'Couldn\'t delete ${song.path}: ${e.osError?.message ?? e.message}',
          );
        }
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
    }
    _setReplacing(null);
    say(done);
    try {
      await _findNewSongs();
    } on FileSystemException {
      // The next refresh will notice.
    }
  }

  void setNormalize(bool on) {
    loudness.enabled = on;
    player.normalizationChanged();
    _save();
  }

  void setSkipSilence(bool on) {
    loudness.skipSilence = on;
    player.silenceChanged();
    loudness.poke();
    _save();
  }

  Future<void> showInFolder(Song song) async {
    if (library.find(song.path) == null ||
        !await platform.showInFolder(library.absolute(song))) {
      say('That file is no longer there. Try refreshing the library.');
    }
  }

  Future<void> openMusicFolder() async {
    if (!await platform.openFolder(library.root!)) {
      say('Can\'t open the music folder.');
    }
  }

  /// Does what a shortcut for the player says. False if it is for something
  /// else.
  bool control(ShortcutAction action) {
    switch (action) {
      case ShortcutAction.playPause:
        controls.toggle();
      case ShortcutAction.next:
        controls.next();
      case ShortcutAction.previous:
        controls.previous();
      case ShortcutAction.forward:
        controls.seekBy(5000);
      case ShortcutAction.back:
        controls.seekBy(-5000);
      case ShortcutAction.volumeUp:
        _stepVolume(5);
      case ShortcutAction.volumeDown:
        _stepVolume(-5);
      case ShortcutAction.mute:
        toggleMute();
      case ShortcutAction.shuffle:
        controls.setShuffle(!controls.queue.shuffle);
      case ShortcutAction.repeat:
        controls.cycleRepeat();
      default:
        return false;
    }
    return true;
  }

  Timer? _saveVolume;
  void _stepVolume(double by) {
    if (controls.elsewhere) {
      final now = shownVolume;
      if (now != null) setVolume((now + by).clamp(0, 100));
      return;
    }
    setVolume((volume.value + by).clamp(0, 100));
    // The key may be held down.
    _saveVolume?.cancel();
    _saveVolume = Timer(const Duration(milliseconds: 500), _save);
  }

  double _beforeMute = 100;
  void toggleMute() =>
      controls.elsewhere ? controls.toggleMuteElsewhere() : _toggleMuteHere();

  void _toggleMuteHere() {
    if (volume.value > 0) {
      _beforeMute = volume.value;
      _setVolumeHere(0, done: true);
    } else {
      _setVolumeHere(_beforeMute, done: true);
    }
  }

  /// Of the device that is controlled. Null if it can't be changed from here.
  double? get shownVolume =>
      controls.elsewhere ? controls.volumeElsewhere : volume.value;

  void setVolume(double v, {bool done = false}) => controls.elsewhere
      ? controls.setVolumeElsewhere(v)
      : _setVolumeHere(v, done: done);

  void _setVolumeHere(double v, {bool done = false}) {
    volume.value = v;
    player.engine.setVolume(v);
    if (done) _save();
  }

  void chooseRoot(String folder) {
    replacing.value = null;
    library.open(folder);
    playlists.open(folder);
    later.open(folder);
    shortcuts.open(folder);
    remote.secret.open(folder);
    if (remote.on) tryEdit(remote.secret.ensure);
    player.libraryChanged();
    _save();
    refresh();
  }

  Future<void> refresh({bool force = false, bool quiet = false}) async {
    try {
      final r = await library.refresh(force: force);
      if (r == null) return;
      player.libraryChanged();
      loudness.poke();
      playlists.reload();
      later.reload();
      shortcuts.reload();
      remote.secret.reload();
      final changes = [
        if (r.added > 0) '${r.added} added',
        if (r.updated > 0) '${r.updated} updated',
        if (r.removed > 0) '${r.removed} removed',
        if (r.problems.isNotEmpty) '${r.problems.length} couldn\'t be read',
      ];
      if (changes.isNotEmpty) {
        say('Library refreshed: ${changes.join(', ')}');
      } else if (!quiet) {
        say('Library is up to date');
      }
    } on FileSystemException {
      say('Can\'t read the music folder. Your library was left as it was.');
    }
  }

  /// Runs a playlist edit and reports a failed write instead of crashing.
  bool tryEdit(void Function() edit, [String? done]) {
    try {
      edit();
      if (done != null) say(done);
      return true;
    } on FileSystemException catch (e) {
      playlists.reload();
      _saveFailed(e);
      return false;
    }
  }

  void _saveFailed(FileSystemException e) =>
      say('Couldn\'t save the change: ${e.osError?.message ?? e.message}');

  void addToPlaylist(Playlist p, List<Song> songs) {
    var added = 0;
    if (!tryEdit(() => added = playlists.add(p, songs))) return;
    final there = songs.length - added;
    String n(int n) => n == 1 ? '1 song' : '$n songs';
    say(switch ((added, there)) {
      (_, 0) => 'Added ${n(added)} to ${p.name}',
      (0, 1) => 'Already in ${p.name}',
      (0, _) => 'All ${n(there)} are already in ${p.name}',
      _ => 'Added ${n(added)} to ${p.name}, $there already there',
    });
  }

  /// The folders whose playlists are hidden in the list.
  final Set<String> closedFolders = {};

  void setFolderOpen(String folder, bool open) {
    final changed = open
        ? closedFolders.remove(folder)
        : closedFolders.add(folder);
    if (changed) _save();
  }

  bool archivePlaylist(Playlist p) {
    final ok = tryEdit(() => playlists.archive(p));
    if (ok) {
      say(
        'Archived ${p.name}',
        undo: () {
          final now = playlists.named(p.name);
          if (now != null && now.archived) {
            tryEdit(() => playlists.unarchive(now));
          }
        },
      );
    }
    return ok;
  }

  void unarchivePlaylist(Playlist p) =>
      tryEdit(() => playlists.unarchive(p), 'Restored ${p.name}');

  /// Puts [songs] in the playlists set to true and takes them out of those
  /// set to false.
  void changePlaylists(List<Song> songs, Map<String, bool> changes) {
    final added = <String>[], removed = <String>[];
    final ok = tryEdit(() {
      changes.forEach((name, on) {
        // It may have been renamed or deleted on another device meanwhile.
        final p = playlists.named(name);
        if (p == null) return;
        on ? playlists.add(p, songs) : playlists.remove(p, songs);
        (on ? added : removed).add(name);
      });
    });
    if (!ok || added.isEmpty && removed.isEmpty) return;
    say(
      [
        if (added.isNotEmpty) 'Added to ${added.join(', ')}',
        if (removed.isNotEmpty) 'Removed from ${removed.join(', ')}',
      ].join('. '),
    );
  }

  /// Leaves no song active at all. Only offered while nothing plays, so that
  /// the music can't be stopped by accident.
  void clearPlayer() {
    say('Player cleared', undo: controls.clear());
    // Once there is a song again, the message would only cover the player.
    void close() {
      if (!controls.hasSong && controls.queue.queued.isEmpty) return;
      controls.removeListener(close);
      messenger.currentState?.hideCurrentSnackBar();
    }

    controls.addListener(close);
  }

  /// Says that [song] was imported, with buttons to play it and to go to it.
  void sayImported(Song song) {
    final bar = messenger.currentState;
    Widget button(String label, void Function(Song) act) => TextButton(
      onPressed: () {
        bar?.hideCurrentSnackBar();
        act(song);
      },
      child: Text(label),
    );
    bar
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Imported "${song.title}"'),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  button('Play', controls.playNow),
                  button('Show in library', showSong),
                ],
              ),
            ],
          ),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 10),
          persist: false,
          width: 360,
        ),
      );
  }

  void say(String message, {VoidCallback? undo}) {
    messenger.currentState
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          duration: Duration(seconds: undo == null ? 3 : 6),
          persist: false,
          width: 360,
          action: undo == null
              ? null
              : SnackBarAction(label: 'Undo', onPressed: undo),
        ),
      );
  }
}

// Top level so the isolate captures only these arguments.
Future<void> _writeInBackground(String path, Map<String, String> edits) =>
    Isolate.run(() => writeTags(File(path), edits));

/// Makes the [AppModel] available to every screen.
class AppScope extends InheritedWidget {
  final AppModel app;
  const AppScope({super.key, required this.app, required super.child});

  static AppModel of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<AppScope>()!.app;

  @override
  bool updateShouldNotify(AppScope old) => app != old.app;
}

List<Song> sortSongs(List<Song> songs, SortBy by) {
  int text(String a, String b) =>
      a.isEmpty == b.isEmpty ? a.compareTo(b) : (a.isEmpty ? 1 : -1);
  int title(Song a, Song b) => text(a.titleKey, b.titleKey);
  int album(Song a, Song b) {
    var c = text(a.albumKey, b.albumKey);
    if (c == 0) c = a.disc.compareTo(b.disc);
    if (c == 0) c = a.track.compareTo(b.track);
    return c == 0 ? title(a, b) : c;
  }

  return [...songs]..sort(switch (by) {
    SortBy.title => title,
    SortBy.artist => (a, b) {
      final c = text(a.artistKey, b.artistKey);
      return c == 0 ? album(a, b) : c;
    },
    SortBy.album => album,
    SortBy.newest => (a, b) {
      final c = b.modifiedMs.compareTo(a.modifiedMs);
      return c == 0 ? title(a, b) : c;
    },
  });
}

/// What a list can be sorted by with a click, for as long as the app runs.
enum SongColumn {
  title('Title'),
  artist('Artist'),
  album('Album'),
  added('Date added'),
  length('Length');

  final String label;
  const SongColumn(this.label);
}

typedef ColumnSort = ({SongColumn by, bool down});

/// What a click on [column] changes the sorting to: one way, then the other,
/// then back to the list's own order. The newest come first.
ColumnSort? nextSort(ColumnSort? now, SongColumn column) {
  final first = column == SongColumn.added;
  if (now?.by != column) return (by: column, down: first);
  return now!.down == first ? (by: column, down: !first) : null;
}

/// Sorts rows that may lack a song. Those where the column is empty go last
/// either way, and equal ones stay in the order they were in, except that an
/// artist's albums stay together, and their songs in order.
List<T> sortByColumn<T>(
  List<T> rows,
  ColumnSort sort, {
  required Song? Function(T) song,
  required String Function(T) title,
  required int Function(Song) length,
  DateTime? Function(T)? added,
}) {
  Comparable<Object>? key(T row) {
    final s = song(row);
    final key = switch (sort.by) {
      SongColumn.title => s?.titleKey ?? fold(title(row)),
      SongColumn.artist => s?.artistKey,
      SongColumn.album => s?.albumKey,
      SongColumn.added => added?.call(row)?.millisecondsSinceEpoch,
      SongColumn.length => s == null || s.durationMs == 0 ? null : length(s),
    };
    return key == '' ? null : key as Comparable<Object>?;
  }

  final keyed = [for (final (i, r) in rows.indexed) (i, r, key(r))];
  keyed.sort((a, b) {
    final (i, x, p) = a;
    final (j, y, q) = b;
    if (p == null || q == null) {
      if (p != null) return -1;
      return q != null ? 1 : i.compareTo(j);
    }
    var c = sort.down ? q.compareTo(p) : p.compareTo(q);
    if (sort.by == SongColumn.artist || sort.by == SongColumn.album) {
      final s = song(x)!, t = song(y)!;
      if (c == 0) c = s.albumKey.compareTo(t.albumKey);
      if (c == 0) c = s.disc.compareTo(t.disc);
      if (c == 0) c = s.track.compareTo(t.track);
    }
    return c == 0 ? i.compareTo(j) : c;
  });
  return [for (final (_, r, _) in keyed) r];
}

/// What was typed into a search box: words that must all occur in the song,
/// or `artist:name` or `album:name` to look only there. With quotes, as in
/// `artist:"name"`, it has to be the whole name and not just a part of it.
class SongSearch {
  final List<String> _words;
  final RegExp? _artist, _album;
  SongSearch._(this._words, [this._artist, this._album]);

  factory SongSearch(String query) {
    final typed = fold(query).trim();
    if (typed.startsWith('artist:')) {
      // One of several artists counts too: "Queen, David Bowie".
      const between = r'\s*[,;&/·]\s*|\s+(?:feat|ft|featuring|x)\b\.?\s*';
      return SongSearch._(const [], _name(typed.substring(7), between));
    }
    if (typed.startsWith('album:')) {
      return SongSearch._(const [], null, _name(typed.substring(6)));
    }
    return SongSearch._(_split(typed));
  }

  static RegExp _name(String typed, [String? between]) {
    final name = typed.trim();
    if (name.length < 3 || !name.startsWith('"') || !name.endsWith('"')) {
      return RegExp(RegExp.escape(name));
    }
    final exact = RegExp.escape(name.substring(1, name.length - 1).trim());
    final or = between == null ? '' : '|$between';
    return RegExp('(?:^\\s*$or)$exact(?:\\s*\$$or)');
  }

  static String forArtist(String artist) => 'artist:"$artist"';
  static String forAlbum(String album) => 'album:"$album"';

  static List<String> _split(String s) =>
      s.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();

  bool get isEmpty => _words.isEmpty && _artist == null && _album == null;

  bool matches(Song song) =>
      _artist?.hasMatch(song.artistKey) ??
      _album?.hasMatch(song.albumKey) ??
      _words.every(song.searchText.contains);

  /// For a playlist line whose song isn't here, so that only a label is known.
  bool matchesLabel(String label) =>
      _artist == null && _album == null && _words.every(fold(label).contains);
}
