# ShowFriend

Bedien de klok en het draaiboek van [ShowFriend](https://eventfriend.app/show/) vanaf je Stream Deck.

## Verbinden op dezelfde computer

Dit werkt ook zonder internet.

1. Kies hier **Op deze computer**. Je ziet een code, zoals `ABCD-2345`.
2. Open je show in ShowFriend en kies **Link delen** en dan **Companion**.
3. Vul de code in en klik op **Verbinden**.
4. Vraagt je browser of ShowFriend mag verbinden met apps op dit apparaat, kies dan **Toestaan**.

Dit doe je één keer. Daarna verbindt elke show die je op deze computer opent vanzelf. Staan er twee vensters open, dan bedien je de laatst geopende.

## Verbinden met een andere computer

**Via internet:** kies hier **Ergens anders, via internet**. Kopieer in ShowFriend bij **Link delen** de link onder **Bedienen** en plak hem hier. Wie die link heeft, kan je show bedienen. Deel hem niet, en let op als je een export van Companion doorgeeft.

**Via je netwerk, zonder internet:** zet hier **Ook vanaf een andere computer op dit netwerk** aan. Vul in ShowFriend, bij Companion, het IP-adres van deze computer in. Dit werkt in Chrome en Edge, niet in Firefox. De gegevens gaan onversleuteld over je netwerk, dus gebruik dit niet op een openbaar netwerk.

## Knoppen

Bij **Presets** staan kant-en-klare knoppen: de tijd met start en pauze, volgende, vorige, een minuut erbij of eraf, huidige tijd en zwart beeld. Onder **Uit deze show** staan je eigen berichten en timers. Die horen bij deze ene show; open je een andere, dan staan daar andere knoppen.

Is er geen verbinding, dan wordt de tekst op de knoppen grijs en doen ze niets. Zo kan de klok niet uit elkaar lopen.

Sinds versie 0.2.1 is de achtergrond zwart. Knoppen die je als **Linked** hebt geplaatst, veranderen vanzelf mee. Knoppen die je als **Copy** hebt geplaatst, houden hun oude kleur: sleep die opnieuw uit **Presets**.

## Bijwerken naar een nieuwe versie

Je knoppen en instellingen blijven staan. Doe het niet tijdens een show en houd ShowFriend open, want de module verbindt opnieuw.

1. Download de nieuwe module op [eventfriend.app](https://eventfriend.app/showfriend/#companion). Pak het bestand niet uit.
2. Kies in Companion bij **Modules** voor **Import module package** en kies het bestand.
3. Klik bij **Connections** op ShowFriend en dan op het potlood naast **Module Version**. Kies de nieuwe versie en klik op **Save**.

Sla stap 3 niet over: zonder die stap blijft Companion de oude versie gebruiken.

**Nieuw in 0.2.2:** bedien je via internet, dan loopt ook de nieuwe kloklink mee als ShowFriend nergens meer openstaat. Open de show wel eerst een keer in ShowFriend, zodat de module hem kan ophalen.

## Voor je eigen knoppen

| Variabele | Wat |
|---|---|
| `time` | Tijd op de klok |
| `title`, `speaker` | Timer die aan de beurt is |
| `next`, `next_start` | Volgende timer en verwachte start |
| `late` | Uitloop, bijvoorbeeld `+7 min` |
| `state` | `loopt`, `pauze` of `klaar` |
| `message`, `clock`, `show`, `length`, `link` | Bericht in beeld, huidige tijd, naam van de show, ingestelde duur, verbinding |
