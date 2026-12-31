# EventFriend

De werkapp voor de freelance event technicus. Android-app (APK) en webversie uit één codebase (Flutter).

## Wat zit erin

| Tab | Inhoud |
|---|---|
| **Vandaag** | Zelf in te delen startscherm: klus van vandaag met vertrektijd, route en bellen, wijzigingen in Rentman, notitie maken |
| **Klussen** | Komende en afgelopen klussen uit al je Rentman-agenda's (+ eigen klussen), per klus uren, notities, foto's en PDF-export |
| **Uren** | Uren per klus, kilometers, overzicht per week |
| **Notities** | Alle notities, met herinneringen en eerdere versies |
| **Tools** | Offline calculators met uitleg "Zo is het berekend", contacten, jaaroverzicht, documenten en ShowFriend |

Verder: zoeken in alles, reservekopie maken en terugzetten, en meldingen als een klus verandert of vervalt.

**Calculators:** LED-wall, LED-poorten en datalijnen, beeld schalen, projectie, opname/bitrate, bridle (op hoek of op apex-diepte), truss-puntlast, vermogen en stroom, stroomgroepen verdelen, spanningsval en kabel, delay, dB optellen en afstand, DMX-adressen, DIP-switch.

## NoteFriend

**NoteFriend** is een aparte app met alleen het notitiegedeelte (Werk, Privé met pincode, Klussen, archief, prullenbak, Keep-import). Hij komt uit dezelfde code (`lib/main_notes.dart`) en gebruikt hetzelfde account en dezelfde synchronisatie: een notitie die je in NoteFriend maakt staat ook in EventFriend, en andersom.

- Klusnotities tonen in NoteFriend alleen de klusnaam; de klus zelf open je in EventFriend.
- Staan beide apps op je telefoon, dan kies je onder **Instellingen → Notities → Vergrendelscherm en widget** welke app de vastgezette notities en de notitie-widget verzorgt (standaard EventFriend).
- Op de laptop: open de NoteFriend-webversie in Chrome of Edge en kies **App installeren** (adresbalk of menu). Dan heb je een eigen venster en icoon, en werkt hij ook offline.

## ShowFriend

**ShowFriend** (`web_show/`, online op `eventfriend.app/show`) is een klok met draaiboek voor op locatie: bedienen vanaf je laptop of telefoon, tonen op een tweede scherm of via een link. Een gewone webpagina zonder Flutter; het tweede scherm werkt ook zonder internet. Eén draaiboek met twee schermen: **Voorbereiden** (onderdelen en punten om af te vinken) en **Live** (klok, timers en berichten). De crew krijgt een eigen link en kan alleen punten afvinken. Draaiboeken lees je in uit Excel of CSV, ook lijsten uit Cubelist. Met de module voor Companion bedien je de show vanaf een Stream Deck. Een nieuwe versie van die module zet je klaar als download met `tool/companion.py`.

## Offline of met je eigen database

De apps zijn gratis te gebruiken, zonder account. Bij het eerste gebruik kies je:

- **Offline:** alles blijft op je apparaat.
- **Eigen database:** je telefoon en laptop houden dezelfde gegevens via een eigen (gratis) project bij Supabase. ShowFriend deelt shows dan via dat project en bewaart ze er ook, als je inlogt. Valt je laptop tijdens een show uit, dan ga je op een ander apparaat verder.

Later wijzigen kan via het tandwiel: in EventFriend en NoteFriend onder **Account en gegevens → Database**, in ShowFriend op het beginscherm. De uitleg staat op de website onder `eventfriend.app/database`. Een nieuw project maak je klaar met `supabase/installatie.sql`. Wijzigt er iets in `supabase/migrations/`, pas dat bestand dan ook aan.

## Rentman koppelen

Als crewlid krijg je per opdrachtgever een iCal-link (agenda-synchronisatie). Voeg die toe via **Klussen → +** of het tandwiel rechtsboven, bij **Klussen en reistijd**. Je kunt op elk moment nieuwe agenda's toevoegen.

## Installeren

- **Android:** download `EventFriend.apk` en/of `NoteFriend.apk` van de nieuwste [release](../../releases/latest) en open hem op je telefoon (64-bit; sta "installeren uit onbekende bron" toe).
- **Web:** EventFriend staat op [eventfriend.app/friend](https://eventfriend.app/friend/), NoteFriend op [eventfriend.app/notes](https://eventfriend.app/notes/). Na het eerste bezoek werken beide ook offline.

## Bouwen

Elke push naar `main` draait de tests, bouwt beide APK's (als release) en zet de webversies en de presentatiepagina's op GitHub Pages. Zie `.github/workflows/build.yml`.

Lokaal:

```bash
flutter test
flutter run                                              # EventFriend
flutter run --flavor notefriend -t lib/main_notes.dart   # NoteFriend
tool/build_web.sh                                        # alle webversies en pagina's in build/site
```

De presentatiepagina's staan in `web_start/` (online op [eventfriend.app](https://eventfriend.app/)), met alle adressen in `web_start/adressen.js`. De linten op de achtergrond komen uit `tool/linten.py`. Nieuwe schermbeelden maak je met `tool/schermbeelden.dart`: dat start de app met verzonnen gegevens.

## Feedback

Mis je iets of werkt er iets niet? Vul een [kort formulier](../../issues/new/choose) in. Dat is openbaar, dus zet er geen persoonlijke gegevens in. Een antwoord of aanpassing is niet beloofd.

## Licentie

Copyright © 2026 BerrieCube. EventFriend, NoteFriend en ShowFriend zijn vrije software onder de [GNU Affero General Public License, versie 3](LICENSE). Je mag ze gratis gebruiken, aanpassen en verspreiden. Verspreid je een aangepaste versie of bied je die online aan, dan maak je de code daarvan ook beschikbaar, onder dezelfde licentie. Je krijgt de apps zoals ze zijn, zonder garantie.

Het lettertype Roboto heeft een eigen licentie, zie `assets/roboto/LICENSE.txt`.
