// Alle adressen van de apps op één plek. Verhuizen de apps naar een eigen
// domeinnaam, dan hoeft alleen dit bestand te worden aangepast.
const release = 'https://github.com/BerrieCube/EventFriend/releases/latest/download/';
export const apps = {
  event: { naam: 'EventFriend', web: new URL('../', import.meta.url).href, android: release + 'EventFriend.apk' },
  note: { naam: 'NoteFriend', web: new URL('../notes/', import.meta.url).href, android: release + 'NoteFriend.apk' },
  show: { naam: 'ShowFriend', web: new URL('../show/', import.meta.url).href },
};
export const code = 'https://github.com/BerrieCube/EventFriend';
