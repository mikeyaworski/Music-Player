import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import 'files.dart';
import 'importer.dart';
import 'spotify.dart';

typedef SpotifyAnswer = ({int status, String body, int? retryAfter});

/// The user's own connection to Spotify's Web API, which has all songs of long
/// and private playlists. It can only read playlists.
///
/// Spotify wants everybody who builds an app to register it, and only lets a few
/// people use each one, so users register their own and give its client ID here.
class SpotifyAccount extends ChangeNotifier {
  /// What the user has to register. The port is only there because Spotify's form
  /// wants one: [connect] takes any that is free, which Spotify accepts.
  static const redirect = 'http://127.0.0.1:8000/callback';
  static final dashboard = Uri.https('developer.spotify.com', '/dashboard');

  // Not in the settings, as those can be exported.
  final File _file;
  String clientId = '', _refreshToken = '', _accessToken = '';
  DateTime _expires = DateTime(0);

  /// Whether the browser is open for the user to agree.
  bool connecting = false;
  HttpServer? _server;

  /// Tests put a stand-in for Spotify here.
  Future<SpotifyAnswer> Function(
    Uri url, {
    String? token,
    Map<String, String>? form,
  })
  send = _send;
  Future<void> Function(Duration) wait = Future.delayed;

  SpotifyAccount(String dataDir)
    : _file = File(joinPath(dataDir, 'spotify.json')) {
    try {
      final j = jsonDecode(_file.readAsStringSync()) as Map<String, dynamic>;
      clientId = j['clientId'] as String;
      _refreshToken = j['refreshToken'] as String;
    } catch (_) {
      // Not connected yet, or damaged: the user can connect again.
    }
  }

  bool get connected => _refreshToken.isNotEmpty;

  void _save() => writeAtomically(
    _file,
    jsonEncode({'clientId': clientId, 'refreshToken': _refreshToken}),
  );

  /// Forgets the user's permission, but not the client ID.
  void disconnect() {
    _refreshToken = _accessToken = '';
    _save();
    notifyListeners();
  }

  static String _random() {
    final random = Random.secure();
    return _base64([for (var i = 0; i < 64; i++) random.nextInt(256)]);
  }

  static String _base64(List<int> bytes) =>
      base64Url.encode(bytes).replaceAll('=', '');

  /// Has the user agree in the browser. False if that was cancelled; throws an
  /// [ImportProblem] if it doesn't work out.
  Future<bool> connect(String id, Future<void> Function(Uri) open) async {
    if (connecting) return false;
    id = id.trim();
    if (!RegExp(r'^[0-9a-fA-F]{32}$').hasMatch(id)) {
      throw const ImportProblem(
        'That isn\'t a client ID. It has 32 digits and letters from a to f.',
      );
    }
    connecting = true;
    notifyListeners();
    Timer? limit;
    try {
      final server = _server = await HttpServer.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      limit = Timer(const Duration(minutes: 10), cancel);
      final back = 'http://127.0.0.1:${server.port}/callback';
      final verifier = _random(), state = _random();
      await open(
        Uri.https('accounts.spotify.com', '/authorize', {
          'client_id': id,
          'response_type': 'code',
          'redirect_uri': back,
          'state': state,
          'scope': 'playlist-read-private playlist-read-collaborative',
          'code_challenge_method': 'S256',
          'code_challenge': _base64(
            sha256.convert(ascii.encode(verifier)).bytes,
          ),
        }),
      );
      final answer = await _comeBack(server, state);
      if (answer == null) return false;
      final code = answer['code'];
      if (code == null) {
        throw ImportProblem(
          answer['error'] == 'access_denied'
              ? 'You didn\'t allow it on Spotify\'s page.'
              : 'Spotify said no: ${answer['error']}',
        );
      }
      await _getTokens({
        'grant_type': 'authorization_code',
        'code': code,
        'redirect_uri': back,
        'client_id': id,
        'code_verifier': verifier,
      }, id);
      return true;
    } on SocketException catch (e) {
      throw ImportProblem('Couldn\'t wait for Spotify\'s answer: ${e.message}');
    } on FileSystemException catch (e) {
      throw ImportProblem(
        'Couldn\'t save the connection: ${e.osError?.message ?? e.message}',
      );
    } finally {
      limit?.cancel();
      cancel();
      connecting = false;
      notifyListeners();
    }
  }

  /// Ends [connect] while it waits for the user.
  void cancel() {
    _server?.close(force: true);
    _server = null;
  }

  /// What Spotify's page sends the browser back with. Null if cancelled.
  static Future<Map<String, String>?> _comeBack(
    HttpServer server,
    String state,
  ) async {
    await for (final request in server) {
      final query = request.uri.queryParameters;
      // Any program or web page could send something here.
      final ours = request.uri.path == '/callback' && query['state'] == state;
      final response = request.response
        ..statusCode = ours ? 200 : 404
        ..headers.contentType = ContentType.html;
      if (ours) {
        response.write(
          '<!doctype html><title>Music Player</title>'
          '<p>You can close this page and go back to Music Player.</p>',
        );
      }
      await response.close();
      if (ours) return query;
    }
    return null;
  }

  Future<void> _getTokens(Map<String, String> form, String id) async {
    final r = await send(
      Uri.https('accounts.spotify.com', '/api/token'),
      form: form,
    );
    final j = _json(r.body);
    if (r.status != 200) {
      if (j['error'] == 'invalid_grant' && form['refresh_token'] != null) {
        disconnect(); // It was withdrawn, or is too old.
        throw const ImportProblem(
          'The connection to Spotify has ended. Connect again.',
        );
      }
      final why = j['error_description'] ?? j['error'] ?? r.status;
      throw ImportProblem('Spotify didn\'t accept the connection: $why');
    }
    clientId = id;
    _accessToken = '${j['access_token']}';
    // Each one may only work once, in which case there is a new one.
    if (j['refresh_token'] case final String next) _refreshToken = next;
    _expires = DateTime.now().add(
      Duration(seconds: (j['expires_in'] as num? ?? 0).toInt() - 60),
    );
    _save();
    notifyListeners();
  }

  /// Null if Spotify doesn't show it, as with its own playlists.
  Future<Map<String, dynamic>?> _get(Uri url) async {
    if (DateTime.now().isAfter(_expires)) {
      await _getTokens({
        'grant_type': 'refresh_token',
        'refresh_token': _refreshToken,
        'client_id': clientId,
      }, clientId);
    }
    for (var tries = 1; ; tries++) {
      final r = await send(url, token: _accessToken);
      if (r.status == 200) return _json(r.body);
      if (r.status == 404) return null;
      final error = _json(r.body)['error'];
      final details = error is Map ? error : const {};
      if (r.status == 429) {
        final seconds = r.retryAfter ?? 1;
        if (details['reason'] != 'QUOTA_EXCEEDED' &&
            tries < 4 &&
            seconds <= 60) {
          await wait(Duration(seconds: seconds));
          continue;
        }
        throw const ImportProblem(
          'Spotify doesn\'t allow more requests for now. Try again later.',
        );
      }
      throw ImportProblem(
        'Spotify answered with ${r.status}: ${details['message'] ?? ''}',
      );
    }
  }

  static Map<String, dynamic> _json(String text) {
    try {
      if (jsonDecode(text) case final Map<String, dynamic> j) return j;
    } on FormatException {
      // Not from Spotify's API.
    }
    return const {};
  }

  /// All of a playlist, or null if Spotify doesn't show it here, which goes for
  /// those it made itself.
  Future<SpotifyPlaylist?> load(String id) async {
    Uri at(String path, Map<String, String> query) =>
        Uri.https('api.spotify.com', '/v1/playlists/$id$path', query);
    final about = await _get(at('', {'fields': 'name'}));
    if (about == null) return null;
    const size = 100;
    final tracks = <SpotifyTrack>[];
    var total = 1;
    for (var from = 0; from < total; from += size) {
      final page = await _get(
        at('/items', {'limit': '$size', 'offset': '$from'}),
      );
      if (page == null) return null;
      if (page case {'total': final int n, 'items': final List items}) {
        total = n;
        for (final i in items) {
          // It is null for a song that no longer exists.
          final t = i is Map ? i['item'] ?? i['track'] : null;
          if (t case {'type': 'track', 'name': final String title}
              when title.trim().isNotEmpty) {
            final artists = [
              for (final a in t['artists'] as List? ?? const [])
                if (a case {'name': final String name}
                    when name.trim().isNotEmpty)
                  name.trim(),
            ];
            tracks.add(
              SpotifyTrack(
                '${t['uri'] ?? '$artists $title'}',
                title.trim(),
                artists,
                durationMs: (t['duration_ms'] as num? ?? 0).round(),
              ),
            );
          }
        }
      } else {
        throw const ImportProblem(
          'Spotify gave an answer that couldn\'t be read.',
        );
      }
    }
    return SpotifyPlaylist('${about['name'] ?? ''}'.trim(), tracks);
  }

  static Future<SpotifyAnswer> _send(
    Uri url, {
    String? token,
    Map<String, String>? form,
  }) => askSpotify((client) async {
    final request = await client.openUrl(form == null ? 'GET' : 'POST', url);
    if (token != null) {
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    }
    if (form != null) {
      request.headers.contentType = ContentType(
        'application',
        'x-www-form-urlencoded',
      );
      request.write(Uri(queryParameters: form).query);
    }
    return request.close();
  });

  @override
  void dispose() {
    cancel();
    super.dispose();
  }
}
