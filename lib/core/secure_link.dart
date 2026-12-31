import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:pointycastle/export.dart'
    show
        AEADParameters,
        ChaCha20Poly1305,
        ChaCha7539Engine,
        KeyParameter,
        Poly1305;

final _random = Random.secure();

Uint8List randomBytes(int n) =>
    Uint8List.fromList([for (var i = 0; i < n; i++) _random.nextInt(256)]);

/// A key for one purpose, made from the [secret] that devices share.
Uint8List deriveKey(List<int> secret, String purpose, [List<int>? salt]) =>
    Uint8List.fromList(
      Hmac(sha256, secret).convert([
        ...utf8.encode('music-player remote 1 $purpose'),
        0,
        ...?salt,
      ]).bytes,
    );

/// ChaCha20-Poly1305. Never use a [nonce] twice with the same key.
Uint8List seal(Uint8List key, Uint8List nonce, Uint8List plain) =>
    _run(true, key, nonce, plain);

/// Null if it wasn't sealed with the same key and nonce, or was changed.
Uint8List? unseal(Uint8List key, Uint8List nonce, Uint8List sealed) {
  if (sealed.length < _tag) return null;
  try {
    return _run(false, key, nonce, sealed);
  } catch (_) {
    return null;
  }
}

const _tag = 16;

/// Not with process(), which leaves out the tag, and doesn't check it either.
Uint8List _run(bool encrypt, Uint8List key, Uint8List nonce, Uint8List data) {
  final cipher = ChaCha20Poly1305(ChaCha7539Engine(), Poly1305())
    ..init(
      encrypt,
      AEADParameters(KeyParameter(key), _tag * 8, nonce, Uint8List(0)),
    );
  final out = Uint8List(data.length + (encrypt ? _tag : -_tag));
  final n = cipher.processBytes(data, 0, data.length, out, 0);
  cipher.doFinal(out, n); // Throws if the tag isn't right.
  return out;
}

/// Messages between two devices with the same secret, which nobody else can
/// read, change or send. The secret itself is never sent: each side sends random
/// bytes, and the keys for this one connection are made from those and the
/// secret. So whatever can be opened came from a device that has the secret, and
/// can't be a recording of an earlier connection.
class SecureLink {
  final Socket _socket;
  final Uint8List _secret;
  final bool _server;
  final void Function(Map<String, dynamic> message) onMessage;
  final void Function() onClosed;

  final _mine = randomBytes(32);
  Uint8List? _sendKey, _receiveKey;
  int _sent = 0, _received = 0;
  final _waiting = <Map<String, dynamic>>[];

  final _in = BytesBuilder(copy: false);

  /// How many bytes the next part has: the other side's random bytes, then in
  /// turn the length of a message and the message.
  int _need = 32;
  bool _inMessage = false;

  /// Whether the other side has shown that it has the secret.
  bool get proved => _received > 0;

  bool _closed = false;
  bool get closed => _closed;
  late final Timer _pulse;
  final _quiet = Stopwatch()..start();

  static const _pulseEvery = Duration(seconds: 4);
  static const _tooQuiet = Duration(seconds: 13);

  /// Until the other side has proved itself, it can't make us wait for much. So
  /// the first message of each side has to be a short one.
  static const _firstMax = 4096, _max = 32 << 20;

  SecureLink(
    this._socket,
    this._secret, {
    required this._server,
    required this.onMessage,
    required this.onClosed,
  }) {
    _socket.done.ignore();
    try {
      _socket.setOption(SocketOption.tcpNoDelay, true);
    } on SocketException {
      // Only slower.
    }
    _socket
      ..add(_mine)
      ..listen(_onData, onError: (_) => close(), onDone: close);
    _pulse = Timer.periodic(_pulseEvery, (_) {
      final limit = _received == 0 ? _pulseEvery : _tooQuiet;
      _quiet.elapsed > limit ? close() : send(const {});
    });
  }

  void send(Map<String, dynamic> message) {
    if (_closed) return;
    final key = _sendKey;
    if (key == null) return _waiting.add(message);
    final sealed = seal(
      key,
      _nonce(_sent++),
      Uint8List.fromList(utf8.encode(jsonEncode(message))),
    );
    _socket
      ..add(Uint8List(4)..buffer.asByteData().setUint32(0, sealed.length))
      ..add(sealed);
  }

  static Uint8List _nonce(int count) =>
      Uint8List(12)..buffer.asByteData().setUint64(4, count);

  void _onData(Uint8List data) {
    _in.add(data);
    while (!_closed && _in.length >= _need) {
      final all = _in.takeBytes();
      final part = Uint8List.fromList(Uint8List.sublistView(all, 0, _need));
      _in.add(Uint8List.sublistView(all, _need));
      _onPart(part);
    }
  }

  void _onPart(Uint8List part) {
    if (_receiveKey == null) {
      final salt = _server ? [...part, ..._mine] : [..._mine, ...part];
      final toServer = deriveKey(_secret, 'to server', salt);
      final toClient = deriveKey(_secret, 'to client', salt);
      _receiveKey = _server ? toServer : toClient;
      _sendKey = _server ? toClient : toServer;
      _need = 4;
      final waiting = [..._waiting];
      _waiting.clear();
      return waiting.forEach(send);
    }
    if (!_inMessage) {
      final length = part.buffer.asByteData().getUint32(0);
      if (length < _tag || length > (_received == 0 ? _firstMax : _max)) {
        return close();
      }
      _need = length;
      _inMessage = true;
      return;
    }
    final plain = unseal(_receiveKey!, _nonce(_received), part);
    if (plain == null) return close();
    _received++;
    _quiet.reset();
    _need = 4;
    _inMessage = false;
    final message = jsonDecode(utf8.decode(plain)) as Map<String, dynamic>;
    if (message.isNotEmpty) onMessage(message);
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _pulse.cancel();
    _socket.destroy();
    onClosed();
  }
}
