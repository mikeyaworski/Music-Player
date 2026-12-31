import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'controls.dart';
import 'core/nearby.dart';
import 'core/remote_secret.dart';
import 'core/secure_link.dart';
import 'core/song.dart';
import 'player.dart';

/// Another device that shows and controls this one.
class _Guest {
  late final SecureLink link;
  bool known = false;
  String? sentState, sentQueue;
}

/// Lets the user's devices on one network control each other: finds them, and
/// connects [controls] to the chosen one. Off until [setOn].
class Remote extends ChangeNotifier {
  final Controls controls;
  final RemoteSecret secret;

  /// The volume of this device. Null if it has only its own buttons for it.
  final ValueListenable<double>? volume;
  final void Function(double volume) setVolume;
  final void Function() toggleMute;
  void Function(String message) onMessage = (_) {};

  /// Called when this starts or stops being able to hear other devices.
  void Function(bool on) onListening = (_) {};

  /// Tests set these, to have several devices in one.
  final int listenPort;
  final List<(InternetAddress, int)>? sendTo;

  Remote(
    this.controls, {
    required this.secret,
    required this.volume,
    required this.setVolume,
    required this.toggleMute,
    this.listenPort = Nearby.port,
    this.sendTo,
  }) {
    secret.addListener(_update);
  }

  PlayerController get _here => controls.here;

  bool _on = false, _visible = true, _listening = false;
  bool get on => _on;
  String id = '', name = '';

  /// What the current server was started with.
  String? _using;
  Uint8List _key = Uint8List(0);
  ServerSocket? _server;
  Nearby? _nearby;
  Timer? _positionTimer;
  bool _telling = false;
  final _links = <SecureLink>{};

  /// The connections from others that haven't proved yet that they have the
  /// secret, oldest first, and where they come from.
  final _strangers = <SecureLink, String>{};
  static const _mostStrangers = 16;
  final _guests = <_Guest>{};

  /// Why it doesn't work, if so.
  String? problem;

  void setOn(bool on) {
    _on = on;
    _update();
    notifyListeners();
  }

  /// Whether the app is on the screen. A phone keeps to itself while it isn't,
  /// unless it plays or is being controlled.
  void setVisible(bool visible) {
    _visible = visible;
    _updateListening();
    if (!visible) return;
    _nearby?.look();
    if (_target != null && !connected) _dial();
  }

  void _updateListening() {
    final listening = _nearby != null && _visible;
    if (listening != _listening) onListening(_listening = listening);
  }

  /// Starts, stops or starts again, whichever the setting and secret ask for.
  void _update() {
    final want = _on ? secret.value : null;
    if (want == _using) return;
    _stop();
    _using = want;
    if (want != null) _start(want);
    notifyListeners();
  }

  Future<void> _start(String want) async {
    _key = Uint8List.fromList(utf8.encode(want));
    problem = null;
    final ServerSocket server;
    try {
      server = await ServerSocket.bind(InternetAddress.anyIPv4, 0);
    } on SocketException catch (e) {
      if (_using == want) {
        _using = null; // So that turning it on again tries again.
        problem = 'Can\'t use the network: ${e.osError?.message ?? e.message}';
        notifyListeners();
      }
      return;
    }
    if (_using != want || _server != null) {
      await server.close();
      return;
    }
    _server = server..listen(_welcome, onError: (_) {});
    _here.addListener(_tell);
    volume?.addListener(_tell);
    _here.position.addListener(_tellPosition);
    _nearby = Nearby(
      secret: _key,
      id: id,
      name: name,
      linkPort: server.port,
      onChanged: _nearbyChanged,
      announce: () =>
          _visible || _here.playing || _guests.isNotEmpty || _target != null,
      listenPort: listenPort,
      sendTo: sendTo,
    )..start();
    _updateListening();
    notifyListeners();
  }

  void _stop() {
    choose(null);
    _server?.close();
    _server = null;
    _nearby?.stop();
    _nearby = null;
    _here.removeListener(_tell);
    volume?.removeListener(_tell);
    _here.position.removeListener(_tellPosition);
    _positionTimer?.cancel();
    _positionTimer = null;
    for (final link in [..._links]) {
      link.close();
    }
    _updateListening();
  }

  // ------------------------------------------------- being controlled

  void _welcome(Socket socket) {
    // Anyone on the network can connect, though only our devices get further.
    final InternetAddress from;
    try {
      from = socket.remoteAddress;
    } on SocketException {
      return socket.destroy(); // Gone already.
    }
    if (!isPrivate(from)) return socket.destroy();
    _makeRoom();
    final guest = _Guest();
    late final SecureLink link;
    link = SecureLink(
      socket,
      _key,
      server: true,
      onMessage: (m) => _onAsked(guest, m),
      onClosed: () {
        _links.remove(link);
        _strangers.remove(link);
        _guests.remove(guest);
      },
    );
    guest.link = link;
    _links.add(link);
    _strangers[link] = from.address;
  }

  /// Hangs up on a stranger if there are too many: the oldest from the address
  /// that has the most. So one that keeps connecting only gets in its own way.
  void _makeRoom() {
    _strangers.removeWhere((link, _) => link.proved);
    if (_strangers.length < _mostStrangers) return;
    final count = <String, int>{};
    for (final a in _strangers.values) {
      count[a] = (count[a] ?? 0) + 1;
    }
    final most = count.values.reduce(max);
    _strangers.entries.firstWhere((e) => count[e.value] == most).key.close();
  }

  void _onAsked(_Guest guest, Map<String, dynamic> m) {
    if (!guest.known) {
      guest.known = true;
      _guests.add(guest);
      _tellGuest(guest);
    }
    final what = m['do'];
    if (what == null) return;
    void say(String message) => guest.link.send({'say': message});
    final command = Command.values.asNameMap()[what];
    // What the player says about it is for whoever asked.
    final before = _here.onMessage;
    _here.onMessage = say;
    try {
      if (command == null) throw const FormatException();
      _perform(command, m['args'] as List, say);
    } catch (_) {
      // The arguments made no sense, so the other has another version.
      say('$name needs the same version of the app for that');
    } finally {
      _here.onMessage = before;
    }
  }

  /// How many songs others can put in the queue here.
  static const mostQueued = 50000;

  VoidCallback? _undoClear;

  void _perform(
    Command command,
    List<dynamic> args,
    void Function(String) say,
  ) {
    final player = _here, queue = player.queue;

    /// The songs that are here, and says so if none are.
    List<Song> songs() {
      final paths = (args[0] as List).cast<String>();
      final found = [for (final p in paths) ?player.library.find(p)];
      if (found.isEmpty && paths.isNotEmpty) {
        say(
          paths.length == 1
              ? '${baseTitle(paths.first)} isn\'t on $name'
              : 'None of these songs are on $name',
        );
      }
      return found;
    }

    /// Whether the song is still where the other device saw it.
    bool same(int count, String Function(int) at) {
      final i = args[1] as int;
      if (i < 0 || i >= count) return false;
      final there = args[0] as String, path = at(i);
      return path == there ||
          player.library.find(path)?.path == player.library.find(there)?.path;
    }

    /// A device that went wrong, or isn't ours, can't fill the memory.
    bool fits(List<Song> more) {
      if (queue.queued.length + more.length <= mostQueued) return true;
      say('The queue on $name is full');
      return false;
    }

    bool queued() => same(queue.queued.length, (i) => queue.queued[i]);
    bool upNext() => same(queue.upNextCount, queue.upNextAt);
    int within(int i, int count) => i.clamp(0, count - 1);

    switch (command) {
      case Command.play:
        player.play();
      case Command.pause:
        player.pause();
      case Command.next:
        player.next();
      case Command.previous:
        player.previous();
      case Command.seek:
        final end = player.durationMs;
        player.seek((args[0] as int).clamp(0, end < 0 ? 0 : end));
        _tell();
      case Command.shuffle:
        player.setShuffle(args[0] as bool);
      case Command.repeat:
        player.cycleRepeat();
      case Command.playFrom:
        final paths = (args[0] as List).cast<String>(), i = args[1] as int;
        final first = player.library.find(paths[i]);
        if (first == null) {
          say('${baseTitle(paths[i])} isn\'t on $name');
          return;
        }
        final before = [for (final p in paths.take(i)) ?player.library.find(p)];
        player.playFrom([
          ...before,
          first,
          for (final p in paths.skip(i + 1)) ?player.library.find(p),
        ], before.length);
      case Command.shuffleAll:
        player.shuffleAll(songs());
      case Command.playNow:
        if (songs() case [final song]) player.playNow(song);
      case Command.playNext:
        final all = songs();
        if (all.isNotEmpty && fits(all)) player.playNext(all);
      case Command.addToQueue:
        final all = songs();
        if (all.isNotEmpty && fits(all)) player.addToQueue(all);
      case Command.clearQueued:
        player.clearQueued();
      case Command.removeQueued:
        if (queued()) player.removeQueued(args[1] as int);
      case Command.moveQueued:
        if (queued()) {
          final to = within(args[2] as int, queue.queued.length);
          player.moveQueued(args[1] as int, to);
        }
      case Command.jumpToQueued:
        if (!queued()) return;
        if (player.library.find(args[0] as String) == null) {
          return say('${baseTitle(args[0] as String)} isn\'t on $name');
        }
        player.jumpToQueued(args[1] as int);
      case Command.removeUpNext:
        if (upNext()) player.removeUpNext(args[1] as int);
      case Command.moveUpNext:
        if (upNext()) {
          final to = within(args[2] as int, queue.upNextCount);
          player.moveUpNext(args[1] as int, to);
        }
      case Command.jumpToUpNext:
        if (!upNext()) return;
        if (player.library.find(args[0] as String) == null) {
          return say('${baseTitle(args[0] as String)} isn\'t on $name');
        }
        player.jumpToUpNext(args[1] as int);
      case Command.clear:
        _undoClear = player.clear();
      case Command.undoClear:
        _undoClear?.call();
        _undoClear = null;
      case Command.volume:
        setVolume((args[0] as num).toDouble().clamp(0, 100));
      case Command.mute:
        toggleMute();
    }
  }

  /// Tells everyone what changed, once for all changes made together.
  void _tell() {
    if (_guests.isEmpty || _telling) return;
    _telling = true;
    scheduleMicrotask(() {
      _telling = false;
      _guests.toList().forEach(_tellGuest);
    });
  }

  void _tellGuest(_Guest guest) {
    final queue = controls.describeQueue();
    final queueText = jsonEncode(queue);
    final state = controls.describe(volume: volume?.value);
    final newQueue = queueText != guest.sentQueue;
    final stateText = jsonEncode(state);
    if (!newQueue && stateText == guest.sentState) return;
    guest.sentQueue = queueText;
    guest.sentState = stateText;
    guest.link.send({if (newQueue) 'queue': queue, 'state': state});
  }

  void _tellPosition() {
    if (_guests.isEmpty || _positionTimer != null) return;
    _positionTimer = Timer(const Duration(milliseconds: 400), () {
      _positionTimer = null;
      for (final g in _guests.toList()) {
        g.link.send({'positionMs': _here.position.value});
      }
    });
  }

  // ----------------------------------------------------- controlling

  /// The other devices that are there now.
  List<NearbyDevice> get devices =>
      [...?_nearby?.devices.values]
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  bool _refreshing = false;
  bool get refreshing => _refreshing;

  /// Checks which of the other devices are still there.
  Future<void> refresh() async {
    final nearby = _nearby;
    if (nearby == null || _refreshing) return;
    _refreshing = true;
    notifyListeners();
    await nearby.refresh();
    _refreshing = false;
    if (!_disposed) notifyListeners();
  }

  NearbyDevice? _target;
  SecureLink? _link;
  bool _dialing = false, connected = false;
  Timer? _redial;

  /// The device that is controlled; null for this one. It stays chosen when the
  /// connection is lost, so that music doesn't suddenly play here instead.
  NearbyDevice? get target => _target;

  void choose(NearbyDevice? device) {
    if (device?.id == _target?.id) return;
    _target = device;
    _redial?.cancel();
    _dialing = connected = false;
    _waiting = null;
    final old = _link;
    _link = null;
    old?.close();
    controls.switchTo(
      device == null
          ? null
          : (command, [args = const []]) {
              if (_target?.id != device.id) return;
              if (!connected) {
                return onMessage('Not connected to ${device.name}');
              }
              _link!.send({'do': command.name, 'args': args});
            },
    );
    notifyListeners();
    if (device != null) _dial();
  }

  ({void Function() action, DateTime since})? _waiting;

  /// Does [action] now, or as soon as the connection is back. A phone may have
  /// slept when a button on its lock screen is pressed.
  void whenConnected(void Function() action) {
    if (_target == null || connected) return action();
    _waiting = (action: action, since: DateTime.now());
    _dial();
  }

  void _nearbyChanged() {
    final target = _target;
    if (target != null) {
      final now = _nearby?.devices[target.id];
      if (now != null) {
        _target = now;
        final moved = now.port != target.port || now.address != target.address;
        if (moved && !connected) _dial();
      }
    }
    notifyListeners();
  }

  Future<void> _dial() async {
    final target = _target;
    if (target == null || _dialing || _link != null) return;
    _redial?.cancel();
    _dialing = true;
    Socket? socket;
    try {
      socket = await Socket.connect(
        target.address,
        target.port,
        timeout: const Duration(seconds: 4),
      );
    } on SocketException {
      // It may be back in a moment.
    }
    // Another may have been chosen meanwhile, or this one again.
    if (_target?.id != target.id || _link != null) return socket?.destroy();
    _dialing = false;
    if (socket == null) return _dialSoon();
    late final SecureLink link;
    link = SecureLink(
      socket,
      _key,
      server: false,
      onMessage: (m) {
        if (_link == link) _onTold(m);
      },
      onClosed: () {
        if (_link != link) return;
        _link = null;
        connected = false;
        notifyListeners();
        _dialSoon();
      },
    );
    _link = link..send({'hello': id});
  }

  void _dialSoon() {
    _redial?.cancel();
    _redial = Timer(const Duration(seconds: 2), _dial);
  }

  void _onTold(Map<String, dynamic> m) {
    try {
      if (m['queue'] case final Map<String, dynamic> q) controls.showQueue(q);
      if (m['state'] case final Map<String, dynamic> s) {
        controls.show(s);
        if (!connected) {
          connected = true;
          notifyListeners();
          final waiting = _waiting;
          _waiting = null;
          // Later than this nobody expects it any more.
          if (waiting != null &&
              DateTime.now().difference(waiting.since).inSeconds < 10) {
            waiting.action();
          }
        }
      }
      if (m['positionMs'] case final int ms) controls.showPosition(ms);
      if (m['say'] case final String message) onMessage(message);
    } catch (_) {
      // Another version of the app. Show what can be shown.
    }
  }

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    secret.removeListener(_update);
    _on = false;
    _using = null;
    _stop();
    super.dispose();
  }
}
