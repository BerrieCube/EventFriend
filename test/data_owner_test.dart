import 'dart:async';
import 'dart:isolate';

import 'package:eventfriend/platform/data_owner_io.dart';
import 'package:flutter_test/flutter_test.dart';

/// Speelt de andere partij in een echte tweede isolate.
Future<void> _other((String, SendPort) args) async {
  final (role, out) = args;
  final o = DataOwner();
  if (role == 'dead') {
    await o.takeOver();
    out.send('owner');
    Isolate.exit();
  }
  o
    ..onSyncRequest = () async {
      out.send('synced');
    }
    ..onYield = () async {
      await Future<void>.delayed(const Duration(milliseconds: 300));
      out.send('closed');
    };
  if (role == 'try') {
    out.send('acquired ${await o.tryAcquire()}');
    return;
  }
  await o.takeOver();
  out.send('owner');
  if (role == 'busy') {
    // Rekent 2 seconden lang zonder pauze.
    final w = Stopwatch()..start();
    while (w.elapsedMilliseconds < 2000) {}
  }
}

void main() {
  Future<(StreamIterator, Isolate)> start(String role) async {
    final p = ReceivePort();
    final i = await Isolate.spawn(_other, (role, p.sendPort));
    return (StreamIterator(p), i);
  }

  Future<dynamic> next(StreamIterator s) async {
    await s.moveNext();
    return s.current;
  }

  test('achtergrondtaak laat de open app het werk doen', () async {
    final (s, i) = await start('app');
    expect(await next(s), 'owner');
    final me = DataOwner();
    expect(await me.tryAcquire(), isFalse);
    expect(await next(s), 'synced');
    expect(me.isOwner, isFalse);
    i.kill(priority: Isolate.immediate);
  });

  test('app wacht tot de achtergrondtaak is afgesloten', () async {
    final (s, i) = await start('app');
    expect(await next(s), 'owner');
    final me = DataOwner();
    await me.takeOver();
    expect(await next(s), 'closed'); // eerst afgesloten, dan pas van ons
    expect(me.isOwner, isTrue);
    me.release();
    i.kill();
  });

  test('een drukke eigenaar wordt niet voor dood aangezien', () async {
    final (s, i) = await start('busy');
    expect(await next(s), 'owner');
    final me = DataOwner();
    expect(await me.tryAcquire(), isFalse);
    expect(await next(s), 'synced');
    i.kill();
  });

  test('eigenaar die niet meer bestaat blokkeert niets', () async {
    final (s, _) = await start('dead');
    expect(await next(s), 'owner');
    await Future<void>.delayed(const Duration(milliseconds: 200));
    final me = DataOwner();
    expect(await me.tryAcquire(), isTrue);
    me.release();
  });

  test('nooit twee eigenaren tegelijk', () async {
    final runs = await Future.wait([for (var n = 0; n < 6; n++) start('try')]);
    final res = await Future.wait(runs.map((r) => next(r.$1)));
    // De eerste krijgt het; de rest laat hem synchroniseren.
    expect(res.where((r) => r == 'acquired true'), hasLength(1));
    for (final r in runs) {
      r.$2.kill(priority: Isolate.immediate);
    }
  });
}
