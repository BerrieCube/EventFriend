#!/usr/bin/env python3
"""Zet een gebouwde Companion-module klaar als download op de website.

  python3 tool/companion.py <pad naar showfriend-x.y.z.tgz>
  python3 tool/companion.py --controle      (draait mee in build_web.sh)

Het pakket wordt opnieuw ingepakt zonder de gebruikersnaam en tijden van de
computer waarop het is gemaakt. Het versienummer komt uit het pakket zelf en
staat verder alleen in web_start/adressen.js.
"""
import gzip, io, json, re, sys, tarfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ADRESSEN = ROOT / 'web_start/adressen.js'
MAP = ROOT / 'web_start/showfriend'
REGEL = re.compile(r"companionVersie = '([^']*)'")
# Openbare sleutels (sb_publishable_…) mogen; die staan ook in ShowFriend zelf.
VERBODEN = [rb'/Users/[^/\s"\']+', rb'/home/[^/\s"\']+', rb'[A-Z]:\\\\?Users', rb'sb_secret_\w{8,}',
            rb'eyJ[\w-]{15,}\.[\w-]{15,}', rb'BEGIN [A-Z ]*PRIVATE KEY',
            rb'[\w.+-]+@(?!users\.noreply\.github\.com)[\w-]+\.(?:nl|com|net|org|eu)\b']


def stop(tekst):
    sys.exit('Companion-module: ' + tekst)


def lees(pad):
    """Alle bestanden uit het pakket, zonder iets uit te pakken op schijf."""
    with tarfile.open(pad, 'r:gz') as t:
        leden = [m for m in t.getmembers() if not m.isdir()]
        if any(not m.isfile() for m in leden):
            stop('er zit iets anders dan gewone bestanden in')
        return {m.name: t.extractfile(m).read() for m in leden}, t.getmembers()


def controle(bestanden):
    for naam, inhoud in bestanden.items():
        for patroon in VERBODEN:
            # Naamsvermelding van gebruikte bouwstenen hoort erin, met adres.
            if naam.endswith('/LICENSE') and rb'@' in patroon:
                continue
            if re.search(patroon, inhoud):
                stop(f'{naam} bevat mogelijk iets persoonlijks of geheims ({patroon.decode()})')
    manifest = next((v for k, v in bestanden.items() if k.endswith('companion/manifest.json')), None)
    if not manifest:
        stop('companion/manifest.json ontbreekt')
    versie = json.loads(manifest)['version']
    if not re.fullmatch(r'\d+\.\d+\.\d+', versie):
        stop(f'vreemd versienummer {versie!r}')
    return versie


if len(sys.argv) != 2:
    stop('geef het pakket (.tgz) op, of --controle')

if sys.argv[1] == '--controle':
    versie = REGEL.search(ADRESSEN.read_text())[1]
    pad = MAP / f'showfriend-companion-{versie}.tgz'
    if not pad.is_file():
        stop(f'{pad.name} ontbreekt. Zet hem klaar met tool/companion.py <pakket>.')
    bestanden, leden = lees(pad)
    if controle(bestanden) != versie:
        stop('de versie in het pakket is anders dan in adressen.js')
    if not any(m.isdir() for m in leden):
        stop('de map-regels ontbreken; Companion weigert het pakket dan')
    if any(m.uname or m.gname or m.uid or m.gid for m in leden):
        stop('er staat nog een gebruikersnaam in het pakket')
    print(f'Companion-module {versie} staat klaar')
else:
    bestanden, _ = lees(sys.argv[1])
    versie = controle(bestanden)
    uit = io.BytesIO()
    with gzip.GzipFile(filename='', mode='wb', fileobj=uit, mtime=0) as z, tarfile.open(fileobj=z, mode='w', format=tarfile.USTAR_FORMAT) as t:
        # Companion leidt de hoofdmap af uit de map-regels; zonder die regels
        # meldt hij "missing manifest".
        mappen = {'/'.join(n.split('/')[:i]) for n in bestanden for i in range(1, n.count('/') + 1)}
        for naam in sorted(mappen):
            info = tarfile.TarInfo(naam)
            info.type, info.mode = tarfile.DIRTYPE, 0o755
            t.addfile(info)
        for naam in sorted(bestanden):
            info = tarfile.TarInfo(naam)
            info.size, info.mode = len(bestanden[naam]), 0o644
            t.addfile(info, io.BytesIO(bestanden[naam]))
    for oud in MAP.glob('showfriend-companion-*.tgz'):
        oud.unlink()
    (MAP / f'showfriend-companion-{versie}.tgz').write_bytes(uit.getvalue())
    ADRESSEN.write_text(REGEL.sub(f"companionVersie = '{versie}'", ADRESSEN.read_text()))
    print(f'Companion-module {versie} klaargezet in web_start/showfriend')
