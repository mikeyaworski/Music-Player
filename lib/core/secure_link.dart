import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:pointycastle/export.dart'
    show
        AEADParameters,
        ChaCha20Poly1305,
        ChaCha7539Engine,
        ECCurve_secp256r1,
        ECPoint,
        KeyParameter,
        Poly1305;

final _random = Random.secure();

Uint8List randomBytes(int n) =>
    Uint8List.fromList([for (var i = 0; i < n; i++) _random.nextInt(256)]);

/// A key for one purpose, made from the [secret] that devices share.
Uint8List deriveKey(List<int> secret, String purpose, [List<int>? salt]) =>
    Uint8List.fromList(
      Hmac(sha256, secret).convert([
        ...utf8.encode('music-player remote 2 $purpose'),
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

/// One side of a Diffie-Hellman exchange on the curve P-256, for one connection.
class KeyExchange {
  static final _curve = ECCurve_secp256r1();

  /// Of [public]: a byte that says which of two points it is, and its x.
  static const length = 33;

  final BigInt _private;
  late final Uint8List public = (_curve.G * _private)!.getEncoded(true);

  KeyExchange() : _private = _randomPrivate();

  @visibleForTesting
  KeyExchange.of(this._private);

  static BigInt _randomPrivate() {
    while (true) {
      final n = _number(randomBytes(32));
      if (n > BigInt.zero && n < _curve.n) return n;
    }
  }

  static BigInt _number(Uint8List bytes) =>
      bytes.fold(BigInt.zero, (n, b) => n << 8 | BigInt.from(b));

  /// What only the two sides know. Null if [other] isn't a point of the curve.
  Uint8List? sharedWith(Uint8List other) {
    if (other.length != length || other[0] != 2 && other[0] != 3) return null;
    final ECPoint? shared;
    try {
      // Only x is sent, so this can't be a point of another curve.
      shared = _curve.curve.decodePoint(other)! * _private;
    } catch (_) {
      return null;
    }
    if (shared == null || shared.isInfinity) return null;
    return Uint8List.sublistView(shared.getEncoded(true), 1);
  }
}

bool _same(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var different = 0;
  for (var i = 0; i < a.length; i++) {
    different |= a[i] ^ b[i];
  }
  return different == 0;
}

/// Messages between two devices with the same secret, which nobody else can
/// read, change or send. The secret itself is never sent. It starts like this:
///
/// 1. The server sends random bytes.
/// 2. The client sends its half of a key exchange, and a proof that it has the
///    secret, made from both.
/// 3. The server does the same.
///
/// So each side knows that the other has the secret and that this isn't a
/// recording, before it does or keeps anything for it. The keys for the messages
/// are made from the secret and the exchange. What is needed for the latter is
/// never sent and soon forgotten, so whoever records this and gets the secret
/// later can't read it either.
class SecureLink {
  final Socket _socket;
  final Uint8List _secret;
  final bool _server;
  final void Function(Map<String, dynamic> message) onMessage;
  final void Function() onClosed;

  static const _nonceLength = 32, _proofLength = 32;

  /// What was sent so far in the steps above, by both.
  final _said = BytesBuilder();
  KeyExchange? _exchange = KeyExchange();
  Uint8List? _sendKey, _receiveKey;
  int _sent = 0, _received = 0;
  final _waiting = <Map<String, dynamic>>[];

  final _in = BytesBuilder(copy: false);

  /// How many bytes the next part has: a step of the above, then in turn the
  /// length of a message and the message.
  late int _need = _server ? KeyExchange.length + _proofLength : _nonceLength;
  bool _inMessage = false;

  /// Whether the other side has shown that it has the secret.
  bool get proved => _receiveKey != null;

  bool _closed = false;
  bool get closed => _closed;
  late final Timer _pulse;
  final _quiet = Stopwatch()..start();

  static const _pulseEvery = Duration(seconds: 4);
  static const _tooQuiet = Duration(seconds: 13);

  /// Enough for the paths of some 80,000 songs.
  static const _max = 8 << 20;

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
    if (_server) _say(randomBytes(_nonceLength));
    _socket.listen(_onData, onError: (_) => close(), onDone: close);
    _pulse = Timer.periodic(_pulseEvery, (_) {
      final limit = proved ? _tooQuiet : _pulseEvery;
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

  void _say(Uint8List bytes) {
    _said.add(bytes);
    _socket.add(bytes);
  }

  /// Sends our half of the exchange, with the proof.
  void _sayHalf() {
    _say(_exchange!.public);
    _say(_proof(server: _server));
  }

  /// Of having the secret, for all that was said until now.
  Uint8List _proof({required bool server}) =>
      deriveKey(_secret, server ? 'server' : 'client', _said.toBytes());

  void _onStep(Uint8List part) {
    if (!_server && _said.isEmpty) {
      _said.add(part);
      _need = KeyExchange.length + _proofLength;
      return _sayHalf();
    }
    final half = part.sublist(0, KeyExchange.length);
    final proof = part.sublist(KeyExchange.length);
    _said.add(half);
    // Before the exchange, which takes some time. A stranger gets no further.
    if (!_same(proof, _proof(server: !_server))) return close();
    _said.add(proof);
    final shared = _exchange!.sharedWith(half);
    if (shared == null) return close();
    if (_server) _sayHalf();
    final all = [..._said.takeBytes(), ...shared];
    final toServer = deriveKey(_secret, 'to server', all);
    final toClient = deriveKey(_secret, 'to client', all);
    _exchange = null;
    _receiveKey = _server ? toServer : toClient;
    _sendKey = _server ? toClient : toServer;
    _quiet.reset();
    _need = 4;
    final waiting = [..._waiting];
    _waiting.clear();
    waiting.forEach(send);
  }

  void _onPart(Uint8List part) {
    if (!proved) return _onStep(part);
    if (!_inMessage) {
      final length = part.buffer.asByteData().getUint32(0);
      if (length < _tag || length > _max) {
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
    final Object? message;
    try {
      message = jsonDecode(utf8.decode(plain));
    } on FormatException {
      return close();
    }
    if (message is! Map<String, dynamic>) return close();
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
