// Alle adressen van de apps op één plek. De apps staan op hetzelfde domein als
// deze pagina's, zodat ze een inlog kunnen delen.
const release = 'https://github.com/BerrieCube/EventFriend/releases/latest/download/';
const vraag = 'https://github.com/BerrieCube/EventFriend/issues/new?template=';
export const apps = {
  event: { naam: 'EventFriend', feedback: vraag + '1-eventfriend.yml', web: new URL('friend/', import.meta.url).href, android: release + 'EventFriend.apk' },
  note: { naam: 'NoteFriend', feedback: vraag + '2-notefriend.yml', web: new URL('notes/', import.meta.url).href, android: release + 'NoteFriend.apk' },
  show: { naam: 'ShowFriend', feedback: vraag + '3-showfriend.yml', web: new URL('show/', import.meta.url).href },
};
// De module voor Companion staat op de website zelf. Een nieuwe versie zet je
// klaar met tool/companion.py; dat past ook dit nummer aan.
export const companionVersie = '0.2.1';
export const companion = new URL(`showfriend/showfriend-companion-${companionVersie}.tgz`, import.meta.url).href;
export const code = 'https://github.com/BerrieCube/EventFriend';
