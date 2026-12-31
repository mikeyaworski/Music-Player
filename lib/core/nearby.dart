import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'secure_link.dart';

/// Another device of the user, with the app open.
class NearbyDevice {
  final String id, name;
  final InternetAddress address;
  final int port;

  /// Where it hears who asks for it.
  final int listens;
  final DateTime seen;
  const NearbyDevice(
    this.id,
    this.name,
    this.address,
    this.port,
    this.listens,
    this.seen,
  );
}

/// Whether an address is one of a home network, or this device's own. Those of the
/// internet aren't.
bool isPrivate(InternetAddress address) {
  final a = address.rawAddress;
  return address.isLoopback ||
      a.length == 4 &&
          (a[0] == 10 ||
              a[0] == 192 && a[1] == 168 ||
              a[0] == 172 && a[1] >= 16 && a[1] < 32);
}

/// Finds the devices on this network that have the same secret. Each says every
/// few seconds that it is there, to everyone on the network, but only those with
/// the secret can read it.
///
/// Anyone could record that and send it again later, from elsewhere. So it has a
/// random challenge, and a device only counts as there once it has answered with
/// ours. Who hears of a device that way asks it in turn.
class Nearby {
  static const port = 47321;
  static const _every = Duration(seconds: 4);
  static const _gone = Duration(seconds: 14);
  static final _magic = ascii.encode('MPR1');

  final String id, name;

  /// Where this device can be connected to.
  final int linkPort;
  final Uint8List _key;
  final void Function() onChanged;

  /// Whether others may know of this device now. Not while a phone is idle:
  /// Android keeps the app running for a while after it is closed.
  final bool Function() announce;

  /// Tests set these, to have several devices in one.
  final int listenPort;
  final List<(InternetAddress, int)>? sendTo;

  final devices = <String, NearbyDevice>{};

  /// Our latest challenges, the current one last, each with the devices that have
  /// answered it. Only the first answer counts; another may be a recording.
  final _challenges = <String, Set<String>>{};
  RawDatagramSocket? _socket;
  Timer? _timer;
  bool _stopped = false;

  Nearby({
    required Uint8List secret,
    required this.id,
    required this.name,
    required this.linkPort,
    required this.onChanged,
    required this.announce,
    this.listenPort = port,
    this.sendTo,
  }) : _key = deriveKey(secret, 'nearby');

  void start() {
    _timer = Timer.periodic(_every, (_) => look());
    look();
  }

  void stop() {
    _stopped = true;
    _timer?.cancel();
    _socket?.close();
    _socket = null;
  }

  /// Says that we are here, and asks who else is.
  Future<void> look() async {
    final before = devices.length;
    final now = DateTime.now();
    devices.removeWhere((_, d) => now.difference(d.seen) > _gone);
    if (devices.length != before) onChanged();
    // The one before still counts, as an answer may be on its way.
    if (_challenges.length > 1) _challenges.remove(_challenges.keys.first);
    _challenges[base64Url.encode(randomBytes(12))] = {};
    if (!announce()) return;
    try {
      await _open();
      if (sendTo case final to?) {
        return await _send(InternetAddress.anyIPv4, to, ask: true);
      }
      for (final i in await NetworkInterface.list(
        type: InternetAddressType.IPv4,
      )) {
        for (final a in i.addresses.where(isPrivate)) {
          await _send(a, [
            // Everyone on this network, assuming that it has the usual size.
            (
              InternetAddress.fromRawAddress(
                Uint8List.fromList([...a.rawAddress.take(3), 255]),
              ),
              listenPort,
            ),
            // The same for any size, but some systems send it to one network
            // only, which can be that of a virtual machine, or not at all.
            (InternetAddress('255.255.255.255'), listenPort),
          ], ask: true);
        }
      }
    } on SocketException {
      // No network right now. The next time may go better.
    }
  }

  /// Asks all devices again, and forgets those that don't answer.
  Future<void> refresh() async {
    final start = DateTime.now();
    // Twice, as what is sent this way can get lost.
    for (var i = 0; i < 2; i++) {
      await look();
      // Directly too, for phones that don't hear what is sent to everyone.
      if (announce() && devices.isNotEmpty) {
        await _send(InternetAddress.anyIPv4, [
          for (final d in devices.values) (d.address, d.listens),
        ], ask: true);
      }
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    if (_stopped) return;
    final before = devices.length;
    devices.removeWhere((_, d) => d.seen.isBefore(start));
    if (devices.length != before) onChanged();
  }

  Future<void> _open() async {
    if (_socket != null || _stopped) return;
    final socket = await RawDatagramSocket.bind(
      InternetAddress.anyIPv4,
      listenPort,
    );
    if (_stopped || _socket != null) return socket.close();
    _socket = socket;
    void lost() {
      if (_socket == socket) _socket = null; // look() opens another.
      socket.close();
    }

    socket.listen(
      (e) {
        if (e != RawSocketEvent.read) return;
        try {
          for (Datagram? d; (d = socket.receive()) != null;) {
            _onPacket(d!);
          }
        } on SocketException {
          // Windows says so here if a device that we answered is gone.
        }
      },
      onError: (_) => lost(),
      onDone: lost,
    );
  }

  /// Not with the socket that listens: Dart closes a socket for good when it
  /// can't reach one address.
  Future<void> _send(
    InternetAddress from,
    List<(InternetAddress, int)> to, {
    required bool ask,
    String? answer,
  }) async {
    final nonce = randomBytes(12);
    final text = jsonEncode({
      'id': id,
      'name': name,
      'port': linkPort,
      'listen': listenPort,
      'ask': ask,
      'challenge': _challenges.keys.last,
      'answer': ?answer,
    });
    final packet = [
      ..._magic,
      ...nonce,
      ...seal(_key, nonce, Uint8List.fromList(utf8.encode(text))),
    ];
    RawDatagramSocket? socket;
    try {
      socket = await RawDatagramSocket.bind(from, 0);
      socket
        ..broadcastEnabled = true
        ..listen((_) {}, onError: (_) {});
      for (final (address, port) in to) {
        socket.send(packet, address, port);
      }
    } on SocketException {
      // That network doesn't allow it; there may be others.
    } finally {
      socket?.close();
    }
  }

  void _onPacket(Datagram d) {
    final data = d.data;
    if (!isPrivate(d.address)) return;
    if (data.length < 16 || data.length > 2048) return;
    for (var i = 0; i < 4; i++) {
      if (data[i] != _magic[i]) return;
    }
    final plain = unseal(
      _key,
      Uint8List.fromList(data.sublist(4, 16)),
      Uint8List.fromList(data.sublist(16)),
    );
    if (plain == null) return; // Someone else's.
    final NearbyDevice device;
    final bool ask;
    final String challenge;
    final String? answer;
    try {
      final j = jsonDecode(utf8.decode(plain)) as Map<String, dynamic>;
      device = NearbyDevice(
        j['id'] as String,
        j['name'] as String,
        d.address,
        j['port'] as int,
        j['listen'] as int,
        DateTime.now(),
      );
      ask = j['ask'] as bool;
      challenge = j['challenge'] as String;
      answer = j['answer'] as String?;
    } catch (_) {
      return;
    }
    if (device.id == id) return;
    final answered = _challenges[answer];
    // Not every phone hears what is sent to everyone, so answer it directly. And
    // ask back, unless this was the answer to that.
    if (ask && announce()) {
      _send(
        InternetAddress.anyIPv4,
        [(d.address, device.listens)],
        ask: answered == null,
        answer: challenge,
      );
    }
    if (answered == null || !answered.add(device.id)) return;
    final before = devices[device.id];
    devices[device.id] = device;
    if (before?.name != device.name ||
        before?.address != device.address ||
        before?.port != device.port) {
      onChanged();
    }
  }
}
