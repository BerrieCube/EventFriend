// Knoppen die een heel bestand naar het klembord kopiëren.
for (const knop of document.querySelectorAll('[data-kopieer]')) {
  const naam = knop.textContent;
  // Vooraf ophalen: sommige browsers staan kopiëren alleen direct na de klik toe.
  const tekst = fetch(knop.dataset.kopieer).then((r) => { if (!r.ok) throw new Error(r.status); return r.text(); });
  tekst.catch(() => {});
  let timer;
  knop.setAttribute('aria-live', 'polite');
  knop.addEventListener('click', async () => {
    try {
      await navigator.clipboard.writeText(await tekst);
      knop.textContent = 'Gekopieerd';
    } catch {
      // Kopiëren mag niet: dan het bestand openen, zodat het met de hand kan.
      open(knop.dataset.kopieer, '_blank', 'noopener');
    }
    clearTimeout(timer);
    timer = setTimeout(() => { knop.textContent = naam; }, 2500);
  });
}
