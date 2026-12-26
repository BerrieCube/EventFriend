import 'dart:async';
import 'dart:isolate';
import 'dart:ui';

import 'package:flutter/foundation.dart';

/// Werkt als een slot met een naam. WorkManager start de achtergrondtaak in
/// hetzelfde Android-proces als de app, en [IsolateNameServer] is binnen een
/// proces gedeeld. Registreren onder een bezette naam mislukt, dus er is
/// altijd hooguit één eigenaar.
///
/// - De app neemt het altijd over ([takeOver]); een lopende achtergrondtaak
///   sluit dan eerst netjes af.
/// - De achtergrondtaak vraagt het netjes ([tryAcquire]); leeft de app nog,
///   dan synchroniseert de app zelf en raakt de taak niets aan.
class DataOwner {
  static const _portName = 'eventfriend.data.owner';
  static const _controlName = 'eventfriend.data.control';

  ReceivePort? _port;

  /// Sluit de gegevens; daarna wordt het slot vrijgegeven.
  Future<void> Function()? onYield;

  /// Synchroniseren op verzoek van de achtergrondtaak.
  Future<void> Function()? onSyncRequest;

  /// Kleine opdracht (item afvinken vanaf de melding) terwijl de app leeft.
  Future<void> Function(String cmd)? onAction;

  bool get isOwner => _port != null;

  bool _register() {
    if (_port != null) return true;
    final port = ReceivePort();
    if (!IsolateNameServer.registerPortWithName(port.sendPort, _portName)) {
      port.close();
      return false;
    }
    _port = port;
    IsolateNameServer.removePortNameMapping(_controlName);
    IsolateNameServer.registerPortWithName(
        Isolate.current.controlPort, _controlName);
    port.listen(_onMessage);
    return true;
  }

  Future<void> _onMessage(dynamic message) async {
    // Een gewone lijst: app en achtergrondtaak draaien in losse engines en
    // die kunnen elkaar alleen eenvoudige gegevens sturen.
    final [cmd as String, reply as SendPort] = message as List;
    try {
      if (cmd == 'sync') await onSyncRequest?.call();
      if (cmd.startsWith('check|')) await onAction?.call(cmd);
      if (cmd == 'yield') {
        await onYield?.call();
        release();
      }
    } catch (e) {
      debugPrint('Overdracht van gegevens: $e');
      if (cmd == 'yield') release();
    }
    reply.send(true);
  }

  void release() {
    final port = _port;
    if (port == null) return;
    _port = null;
    // Alleen eigen registratie weghalen.
    if (IsolateNameServer.lookupPortByName(_portName) == port.sendPort) {
      IsolateNameServer.removePortNameMapping(_portName);
      IsolateNameServer.removePortNameMapping(_controlName);
    }
    port.close();
  }

  Future<bool> _ask(SendPort other, String cmd, Duration timeout) async {
    final reply = ReceivePort();
    other.send([cmd, reply.sendPort]);
    try {
      await reply.first.timeout(timeout);
      return true;
    } on TimeoutException {
      return false;
    } finally {
      reply.close();
    }
  }

  /// Bestaat de eigenaar nog? Sluit Android alleen het scherm maar niet het
  /// proces, dan blijft de naam bezet door een isolate die er niet meer is.
  /// Een 'ping' via de control-poort beantwoordt ook een drukke isolate.
  Future<bool> _alive() async {
    for (var i = 0; i < 3; i++) {
      final control = IsolateNameServer.lookupPortByName(_controlName);
      if (control != null) {
        final pong = ReceivePort();
        Isolate(control)
            .ping(pong.sendPort, response: true, priority: Isolate.immediate);
        try {
          await pong.first.timeout(const Duration(milliseconds: 1500));
          return true;
        } on TimeoutException {
          return false;
        } finally {
          pong.close();
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return false;
  }

  void _dropDead(SendPort dead) {
    if (IsolateNameServer.lookupPortByName(_portName) == dead) {
      IsolateNameServer.removePortNameMapping(_portName);
      IsolateNameServer.removePortNameMapping(_controlName);
    }
  }

  /// Voor de app: eigenaar worden. Wacht tot een achtergrondtaak klaar is.
  Future<void> takeOver() async {
    while (!_register()) {
      final other = IsolateNameServer.lookupPortByName(_portName);
      if (other == null) continue;
      if (!await _alive() ||
          !await _ask(other, 'yield', const Duration(seconds: 15))) {
        _dropDead(other);
      }
    }
  }

  /// Voor de achtergrondtaak. `false`: de app leeft nog en heeft op verzoek
  /// zelf gesynchroniseerd (of [ask] uitgevoerd); blijf van de gegevens af.
  Future<bool> tryAcquire(
      {String ask = 'sync', Duration syncTimeout = const Duration(minutes: 4)}) async {
    for (var i = 0; i < 5; i++) {
      if (_register()) return true;
      final other = IsolateNameServer.lookupPortByName(_portName);
      if (other == null) continue;
      if (await _alive()) {
        await _ask(other, ask, syncTimeout);
        return false;
      }
      _dropDead(other);
    }
    return false;
  }
}

final dataOwner = DataOwner();
