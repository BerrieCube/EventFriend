// Alle adressen van de apps op één plek. Verhuizen de apps naar een eigen
// domeinnaam, dan hoeft alleen dit bestand te worden aangepast.
const release = 'https://github.com/BerrieCube/EventFriend/releases/latest/download/';
const vraag = 'https://github.com/BerrieCube/EventFriend/issues/new?template=';
export const apps = {
  event: { naam: 'EventFriend', feedback: vraag + '1-eventfriend.yml', web: new URL('../', import.meta.url).href, android: release + 'EventFriend.apk' },
  note: { naam: 'NoteFriend', feedback: vraag + '2-notefriend.yml', web: new URL('../notes/', import.meta.url).href, android: release + 'NoteFriend.apk' },
  show: { naam: 'ShowFriend', feedback: vraag + '3-showfriend.yml', web: new URL('../show/', import.meta.url).href },
};
export const code = 'https://github.com/BerrieCube/EventFriend';
