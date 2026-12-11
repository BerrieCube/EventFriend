/// Welke app er draait. EventFriend (lib/main.dart) heeft alles,
/// NoteFriend (lib/main_notes.dart) alleen het notitiegedeelte.
/// Beide delen dezelfde code, hetzelfde account en dezelfde sync.
library;

enum AppMode { eventFriend, noteFriend }

/// Wordt in main_notes.dart vóór het opstarten op noteFriend gezet.
AppMode appMode = AppMode.eventFriend;

bool get isNoteFriend => appMode == AppMode.noteFriend;

String get appName => isNoteFriend ? 'NoteFriend' : 'EventFriend';

/// Android-pakketnamen, om te zien of de andere app ook geïnstalleerd is.
const eventFriendPackage = 'nl.eventfriend.eventfriend';
const noteFriendPackage = 'nl.eventfriend.notefriend';

/// Soorten gegevens die NoteFriend synchroniseert. Agenda's, uren,
/// documenten e.d. blijven in EventFriend. Eigen klussen komen mee,
/// zodat je een notitie aan een klus kunt koppelen.
const noteFriendKinds = {'note', 'photo', 'setting', 'job'};

/// Versienummer, bij het bouwen meegegeven met --dart-define=APP_VERSION=…
/// (GitHub Actions: 0.1.<run>). Lokaal gebouwd: "ontwikkelversie".
const appVersion =
    String.fromEnvironment('APP_VERSION', defaultValue: 'ontwikkelversie');
