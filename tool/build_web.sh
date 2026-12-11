#!/usr/bin/env bash
# Bouwt beide webversies in build/site:
#   build/site/           EventFriend   (lib/main.dart, map web/)
#   build/site/notes/     NoteFriend    (lib/main_notes.dart, map web_notes/)
# Gebruik: tool/build_web.sh [/EventFriend/]   (basispad op de server)
set -euo pipefail
cd "$(dirname "$0")/.."
BASE="${1:-/EventFriend/}"
VERSION="${APP_VERSION:-ontwikkelversie}"

rm -rf build/site
flutter build web --release --no-web-resources-cdn --base-href "$BASE" \
  --dart-define=APP_VERSION="$VERSION"
python3 tool/precache.py build/web
cp -R build/web build/site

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
echo "Klaar: build/site (EventFriend) en build/site/notes (NoteFriend)"
