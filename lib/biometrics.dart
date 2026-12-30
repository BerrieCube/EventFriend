/// Privé openen met vinger of gezicht (alleen Android), naast de pincode.
/// Alles wat hier misgaat betekent: gewoon de pincode vragen.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:local_auth/local_auth.dart';
import 'package:local_auth_android/local_auth_android.dart';

const _channel = MethodChannel('eventfriend/biometric');

bool get _supported =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

/// Staat er een vinger of gezicht ingesteld op deze telefoon?
Future<bool> biometricsAvailable() async {
  if (!_supported) return false;
  try {
    return (await LocalAuthentication().getAvailableBiometrics()).isNotEmpty;
  } catch (e) {
    debugPrint('Vinger of gezicht niet beschikbaar: $e');
    return false;
  }
}

/// Laat het venster van de telefoon zien. true = herkend. Nooit met de
/// schermcode van de telefoon: wie die kent mag niet zomaar in Privé.
Future<bool> askBiometrics({required String title}) async {
  if (!_supported) return false;
  try {
    final ok = await LocalAuthentication().authenticate(
      localizedReason: 'Gebruik je vinger of gezicht',
      authMessages: [
        AndroidAuthMessages(
            signInTitle: title,
            signInHint: '',
            cancelButton: 'Pincode gebruiken'),
      ],
      biometricOnly: true,
      sensitiveTransaction: false,
    );
    return ok && await _inFront();
  } catch (e) {
    debugPrint('Vinger- of gezichtscontrole niet gelukt: $e');
    return false;
  }
}

/// Is de app intussen naar de achtergrond gegaan, dan telt de controle niet
/// meer. Sommige telefoons zetten de app achter hun eigen venster; dan is hij
/// zo weer terug.
Future<bool> _inFront() async {
  bool away() => const {
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.detached,
      }.contains(WidgetsBinding.instance.lifecycleState);
  for (var i = 0; i < 10 && away(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  return !away();
}

/// Onthoudt welke vingers en gezichten er nu op de telefoon staan. false = dat
/// kan op dit toestel niet worden bijgehouden.
Future<bool> rememberEnrollment() async {
  try {
    return await _channel.invokeMethod<bool>('remember') ?? false;
  } catch (e) {
    debugPrint('Vingers onthouden mislukt: $e');
    return false;
  }
}

/// Is er sinds [rememberEnrollment] een vinger of gezicht bij gekomen? Bij
/// twijfel ja, dan is de pincode nodig.
Future<bool> enrollmentChanged() async {
  try {
    return await _channel.invokeMethod<bool>('changed') ?? true;
  } catch (e) {
    debugPrint('Vingers vergelijken mislukt: $e');
    return true;
  }
}
