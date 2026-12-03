# EventFriend

De werkapp voor de freelance event technicus. Android-app (APK) en webversie uit één codebase (Flutter).

## Wat zit erin

| Tab | Inhoud |
|---|---|
| **Vandaag** | Klus van vandaag uit Rentman: tijden, locatie met route, bellen, in-/uitklokken |
| **Klussen** | Komende en afgelopen klussen uit al je Rentman-agenda's (+ eigen klussen), per klus notities, foto's en PDF-export |
| **Uren** | In-/uitklokken, pauze, kilometers, overzicht per week |
| **Notities** | Alle notities, doorzoekbaar, los of gekoppeld aan een klus |
| **Tools** | Offline calculators, elk met uitklapbare uitleg "Zo is het berekend" |

**Calculators:** LED-wall, beeld schalen, projectie, opname/bitrate, bridle (op hoek of op apex-diepte), truss-puntlast, vermogen ↔ stroom, spanningsval en kabel, delay, dB optellen en afstand, DMX-adressen, DIP-switch.

## NoteFriend

**NoteFriend** is een aparte app met alleen het notitiegedeelte (Werk, Privé met pincode, Klussen, archief, prullenbak, Keep-import). Hij komt uit dezelfde code (`lib/main_notes.dart`) en gebruikt hetzelfde account en dezelfde synchronisatie: een notitie die je in NoteFriend maakt staat ook in EventFriend, en andersom.

- Klusnotities tonen in NoteFriend alleen de klusnaam; de klus zelf open je in EventFriend.
- Staan beide apps op je telefoon, dan kies je onder **Instellingen → Vergrendelscherm en widget** welke app de vastgezette notities en de notitie-widget verzorgt (standaard EventFriend).
- Op de laptop: open de NoteFriend-webversie in Chrome of Edge en kies **App installeren** (adresbalk of menu). Dan heb je een eigen venster en icoon, en werkt hij ook offline.

## Rentman koppelen

Als crewlid krijg je per opdrachtgever een iCal-link (agenda-synchronisatie). Voeg die toe via **Klussen → +** of het tandwiel rechtsboven. Je kunt op elk moment nieuwe agenda's toevoegen.

## Installeren

- **Android:** download `EventFriend.apk` en/of `NoteFriend.apk` van de nieuwste [release](../../releases/latest) en open hem op je telefoon (sta "installeren uit onbekende bron" toe).
- **Web:** EventFriend staat op `…/EventFriend/`, NoteFriend op `…/EventFriend/notes/` (links in de release). Na het eerste bezoek werken beide ook offline.

## Bouwen

Elke push naar `main` draait de tests, bouwt beide APK's (als release) en zet beide webversies op GitHub Pages. Zie `.github/workflows/build.yml`.

Lokaal:

```bash
flutter test
flutter run                                              # EventFriend
flutter run --flavor notefriend -t lib/main_notes.dart   # NoteFriend
tool/build_web.sh                                        # beide webversies in build/site
```

## Nog niet gedaan

- Synchronisatie tussen telefoon en webversie (account met online opslag). Nu bewaart elk apparaat zijn eigen gegevens.
- In de webversie kan de Rentman-agenda niet direct worden opgehaald (de browser blokkeert dat); daarvoor komt een kleine server-koppeling.
