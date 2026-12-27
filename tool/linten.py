"""Tekent de linten op de achtergrond van de presentatiepagina's
(web_start/img/lint-*.svg), in de stijl van de achtergronden voor telefoon en
laptop. Gebruik: python3 tool/linten.py"""
import math
import os

UIT = os.path.join(os.path.dirname(__file__), '..', 'web_start', 'img')
# licht, midden, donker, schaduw in de vouw
AMBER = ('#FFC868', '#EF9F27', '#A8620F', '#2A1500')
TURQUOISE = ('#7FE0D8', '#3DBFB8', '#15716C', '#00201E')
KORAAL = ('#FFA08F', '#F0654F', '#98301F', '#2A0700')


def normaal(a, b):
    dx, dy = b[0] - a[0], b[1] - a[1]
    n = math.hypot(dx, dy)
    return -dy / n, dx / n


def rand(p, d):
    """Lijn p, d opzij geschoven, met verstek in de hoeken."""
    uit = []
    for i, (x, y) in enumerate(p):
        ns = []
        if i:
            ns.append(normaal(p[i - 1], p[i]))
        if i < len(p) - 1:
            ns.append(normaal(p[i], p[i + 1]))
        nx, ny = sum(n[0] for n in ns) / len(ns), sum(n[1] for n in ns) / len(ns)
        k = d / (nx * nx + ny * ny)
        uit.append((x + nx * k, y + ny * k))
    return uit


class Tekening:
    def __init__(self, w, h):
        self.w, self.h, self.defs, self.delen, self.n = w, h, [], [], 0

    def lint(self, p, breed, kleur, midden=0.0):
        """Rechte stukken licht, schuine stukken donker met schaduw bij de vouw."""
        a, b = rand(p, midden - breed / 2), rand(p, midden + breed / 2)
        m = rand(p, midden)
        rechte, stuk = 0, []
        for i in range(len(p) - 1):
            q = ' '.join(f'{x:.1f},{y:.1f}' for x, y in (a[i], a[i + 1], b[i + 1], b[i]))
            if abs(p[i][0] - p[i + 1][0]) > 1 and abs(p[i][1] - p[i + 1][1]) > 1:
                self.n += 1
                (x1, y1), (x2, y2) = m[i], m[i + 1]
                r = min(.45, breed * 1.5 / math.dist(m[i], m[i + 1]))
                stops = ''
                if i:
                    stops += f'<stop offset="0" stop-color="{kleur[3]}" stop-opacity=".62"/><stop offset="{r:.2f}" stop-color="{kleur[3]}" stop-opacity="0"/>'
                if i < len(p) - 2:
                    stops += f'<stop offset="{1 - r:.2f}" stop-color="{kleur[3]}" stop-opacity="0"/><stop offset="1" stop-color="{kleur[3]}" stop-opacity=".62"/>'
                self.defs.append(f'<linearGradient id="v{self.n}" gradientUnits="userSpaceOnUse" x1="{x1:.0f}" y1="{y1:.0f}" x2="{x2:.0f}" y2="{y2:.0f}">{stops}</linearGradient>')
                stuk.append(f'<polygon points="{q}" fill="{kleur[2]}"/><polygon points="{q}" fill="url(#v{self.n})"/>')
            else:
                stuk.append(f'<polygon points="{q}" fill="{kleur[rechte % 2]}"/>')
                rechte += 1
        self.delen.append(f'<g filter="url(#s)">{"".join(stuk)}</g>')

    def toon(self, p, breed=112):
        """Groot lint, toon op toon."""
        self.lint(p, breed, ('#26324f', '#222c49', '#1a233c', '#0d1220'))

    def bewaar(self, naam):
        s = (f'<svg xmlns="http://www.w3.org/2000/svg" width="{self.w}" height="{self.h}" viewBox="0 0 {self.w} {self.h}"><defs>'
             '<filter id="s" x="-5%" y="-5%" width="110%" height="115%"><feDropShadow dx="0" dy="5" stdDeviation="7" flood-color="#060912" flood-opacity=".5"/></filter>'
             + ''.join(self.defs) + '</defs>' + ''.join(self.delen) + '</svg>\n')
        with open(os.path.join(UIT, naam), 'w') as f:
            f.write(s)


# Breed: 2800 px, midden van de pagina op x = 1400 (inhoud loopt 840..1960).
def achter(t):
    t.toon([(-60, 560), (420, 560), (1040, -60)])
    t.toon([(2290, -60), (2290, 300), (1700, 890), (1700, 1300)])


BANEN = ((TURQUOISE, 0), (AMBER, -56), (KORAAL, 56))
t = Tekening(2800, 1200)
achter(t)
for kleur, d in BANEN:
    t.lint([(2860, 170), (1880, 170), (1080, 970)], 44, kleur, d)
t.bewaar('lint-start.svg')

for naam, kleur in (('event', AMBER), ('note', TURQUOISE), ('show', KORAAL)):
    t = Tekening(2800, 1200)
    achter(t)
    t.lint([(2860, 190), (1890, 190), (1110, 970)], 66, kleur)
    t.bewaar(f'lint-{naam}.svg')
    # Telefoon: het lint verdwijnt achter het schermbeeld.
    t = Tekening(800, 220)
    t.lint([(-40, 40), (150, 40), (330, 220)], 36, kleur)
    t.bewaar(f'lint-{naam}-klein.svg')

t = Tekening(800, 200)
for kleur, d in BANEN:
    t.lint([(-40, 120), (150, 120), (330, -60)], 22, kleur, d / 2)
t.bewaar('lint-start-klein.svg')

# Onderaan de startpagina: de drie banen als berg.
t = Tekening(2800, 300)
for kleur, d in BANEN:
    t.lint([(1180, 360), (1440, 100), (1820, 100), (2080, 360)], 44, kleur, d)
t.bewaar('lint-onder.svg')
