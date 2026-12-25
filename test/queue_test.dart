import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_player/core/play_queue.dart';

void main() {
  late PlayQueue q;
  setUp(() => q = PlayQueue(Random(1)));
  List<String> rest() => [
    ...q.queued,
    for (var i = 0; i < q.upNextCount; i++) q.upNextAt(i),
  ];

  test('queued songs play before the rest of the list', () {
    q.playFrom(['a', 'b', 'c'], 0);
    q.addToQueue(['x', 'y']);
    q.playNext(['z']);
    expect(rest(), ['z', 'x', 'y', 'b', 'c']);
    expect(
      [for (var i = 0; i < 6; i++) q.advance()],
      ['z', 'x', 'y', 'b', 'c', null],
    );
  });

  test('starting another list keeps the queue', () {
    q.playFrom(['a', 'b'], 0);
    q.addToQueue(['x']);
    q.playFrom(['m', 'n'], 0);
    expect(rest(), ['x', 'n']);
  });

  test('previous from a queued song returns to where it cut in', () {
    q.playFrom(['a', 'b'], 0);
    q.addToQueue(['x']);
    q.advance();
    expect(q.previous(), 'a');
    expect(q.previous(), isNull);
    expect(q.advance(), 'b');
  });

  test('shuffle plays each song once; turning it off keeps the place', () {
    final songs = List.generate(20, (i) => '$i');
    q.playFrom(songs, 5);
    q.setShuffle(true);
    expect(q.current, '5');
    expect({q.current!, ...rest()}, songs.toSet());
    expect(rest(), isNot(songs.where((s) => s != '5')));
    q.setShuffle(false);
    expect(rest().first, '6');
  });

  test('repeat', () {
    q.playFrom(['a', 'b'], 1);
    expect(q.peekNext(), isNull);
    q.repeat = LoopMode.all;
    expect(q.advance(), 'a');
    q.repeat = LoopMode.one;
    expect(q.advance(), 'a');
    expect(q.advance(auto: false), 'b');
  });

  test('skips songs that are not on this device', () {
    q.playFrom(['a', 'gone', 'c'], 0);
    q.addToQueue(['gone']);
    q.playable = (p) => p != 'gone';
    expect(q.peekNext(), 'c');
    expect(q.advance(), 'c');
    expect(q.previous(), 'a');
  });

  test('peek always agrees with advance', () {
    final r = Random(7);
    q.playFrom(List.generate(8, (i) => '$i'), 3);
    for (var i = 0; i < 2000; i++) {
      switch (r.nextInt(9)) {
        case 0:
          q.addToQueue(['q$i']);
        case 1:
          q.playNext(['n$i']);
        case 2:
          q.setShuffle(!q.shuffle);
        case 3:
          q.repeat = LoopMode.values[r.nextInt(3)];
        case 4:
          q.previous();
        case 5 when q.upNextCount > 1:
          q.moveUpNext(0, q.upNextCount - 1);
        case 6 when q.upNextCount > 0:
          q.jumpToUpNext(r.nextInt(q.upNextCount));
        default:
          final auto = r.nextBool();
          final peek = q.peekNext(auto: auto);
          expect(q.advance(auto: auto), peek);
      }
    }
  });

  test('clearing leaves nothing to play, also after a restart', () {
    q.playFrom(['a', 'b'], 0);
    q.setShuffle(true);
    q.repeat = LoopMode.all;
    q.addToQueue(['x']);
    q.clear();
    final copy = PlayQueue()
      ..restore(jsonDecode(jsonEncode(q)) as Map<String, dynamic>);
    for (final each in [q, copy]) {
      expect(each.current, isNull);
      expect(each.queued, isEmpty);
      expect(each.upNextCount, 0);
      expect(each.advance(), isNull);
      expect(each.previous(), isNull);
      expect(each.shuffle, isTrue);
      expect(each.repeat, LoopMode.all);
    }
  });

  test('survives a restart', () {
    q.playFrom(['a', 'b', 'c'], 0);
    q.setShuffle(true);
    q.addToQueue(['x']);
    final copy = PlayQueue()
      ..restore(jsonDecode(jsonEncode(q)) as Map<String, dynamic>);
    expect(jsonEncode(copy), jsonEncode(q));
    expect(copy.advance(), 'x');
  });
}
