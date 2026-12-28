# ShowFriend

Bedien de klok en het draaiboek van [ShowFriend](https://eventfriend.app/show/) vanaf je Stream Deck.

## Verbinden

1. Open je show in ShowFriend en kies **Link delen**.
2. Kopieer de link onder **Bedienen**.
3. Plak die link hier bij **Bedienlink** en klik op Save.

Staat er **Verbonden**, dan kun je beginnen. De verbinding loopt via internet; Companion mag dus op een andere computer staan. Laat ShowFriend openstaan op het apparaat dat de show bedient.

Staat je show alleen op één apparaat? Zet dan eerst links aan bij **Link delen**.

**Wie de bedienlink heeft, kan je show bedienen.** Deel hem niet, en let op als je een export van Companion doorgeeft.

## Knoppen

Bij **Presets** staan kant-en-klare knoppen: de tijd met start en pauze, volgende, vorige, een minuut erbij of eraf, huidige tijd en zwart beeld. Onder **Uit deze show** staan je eigen berichten en timers. Die horen bij deze ene show.

Is er geen verbinding, dan worden de knoppen grijs en doen ze niets. Zo kan de klok niet uit elkaar lopen.

## Voor je eigen knoppen

| Variabele | Wat |
|---|---|
| `time` | Tijd op de klok |
| `title`, `speaker` | Timer die aan de beurt is |
| `next`, `next_start` | Volgende timer en verwachte start |
| `late` | Uitloop, bijvoorbeeld `+7 min` |
| `state` | `loopt`, `pauze` of `klaar` |
| `message`, `clock`, `show`, `length`, `link` | Bericht in beeld, huidige tijd, naam van de show, ingestelde duur, verbinding |
