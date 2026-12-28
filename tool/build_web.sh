#!/usr/bin/env bash
# Bouwt de hele website in build/site:
#   build/site/           startpagina en informatie (map web_start/)
#   build/site/friend/    EventFriend   (lib/main.dart, map web/)
#   build/site/notes/     NoteFriend    (lib/main_notes.dart, map web_notes/)
#   build/site/show/      ShowFriend    (map web_show/)
# Gebruik: tool/build_web.sh [/]   (basispad op de server)
set -euo pipefail
cd "$(dirname "$0")/.."
BASE="${1:-/}"
VERSION="${APP_VERSION:-ontwikkelversie}"

python3 tool/companion.py --controle
rm -rf build/site
mkdir -p build/site
cp -R web_start/. build/site/
cp supabase/installatie.sql build/site/database/
cp supabase/functions/ical/index.ts build/site/database/ical.txt

flutter build web --release --no-web-resources-cdn --base-href "${BASE}friend/" \
  --dart-define=APP_VERSION="$VERSION"
python3 tool/precache.py build/web
cp -R build/web build/site/friend

# NoteFriend heeft een eigen index.html, manifest, iconen en service worker.
# Flutter leest die altijd uit web/, dus die map wordt tijdelijk gewisseld.
mv web web_eventfriend
restore() { rm -rf web; mv web_eventfriend web; }
trap restore EXIT
cp -R web_notes web
flutter build web --release --no-web-resources-cdn \
  -t lib/main_notes.dart --base-href "${BASE}notes/" \
  --dart-define=APP_VERSION="$VERSION"
python3 tool/precache.py build/web
cp -R build/web build/site/notes

# ShowFriend is een gewone webpagina, zonder Flutter: laadt snel op elke laptop.
mkdir -p build/site/show
cp -R web_show/*.html web_show/*.js web_show/*.css web_show/manifest.json web_show/icons build/site/show/
# Naam van de bewaarde bestanden volgt uit de inhoud: verandert er iets, dan
# halen telefoons en laptops vanzelf alles opnieuw op. Nooit met de hand ophogen.
python3 - <<'PY'
import hashlib, pathlib, re
show = pathlib.Path('build/site/show')
h = hashlib.sha256()
for f in sorted(p for p in show.rglob('*') if p.is_file()):
    h.update(str(f.relative_to(show)).encode() + f.read_bytes())
sw = show / 'offline_sw.js'
text, n = re.subn(r"const CACHE = 'showfriend-[^']*'", f"const CACHE = 'showfriend-{h.hexdigest()[:12]}'", sw.read_text())
assert n == 1, 'offline_sw.js: CACHE niet gevonden'
sw.write_text(text)
PY
echo "Klaar: build/site (startpagina), friend (EventFriend), notes (NoteFriend) en show (ShowFriend)"
