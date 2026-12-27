// ShowFriend: inloggen met je EventFriend-account.
//
// EventFriend, NoteFriend en ShowFriend staan op hetzelfde webadres en delen in
// de browser één inlog. De afspraak daarvoor komt van de inlogbibliotheek van
// EventFriend: de sessie staat onder een vaste naam in localStorage, en elke
// wijziging gaat over een kanaal met dezelfde naam naar de andere tabbladen.
// Wijk hier niet van af: dan loggen de apps elkaar uit.

/** Waar je inlogt, afgeleid van het live-kanaal ({ url, key }). */
export function authOf(live) {
  const u = new URL(live.url);
  return {
    url: `${u.protocol === 'ws:' ? 'http' : 'https'}://${u.host}/auth/v1`, key: live.key,
    name: `sb-${u.hostname.split('.')[0]}-auth-token`,
  };
}

const MESSAGES = {
  invalid_credentials: 'E-mailadres of wachtwoord klopt niet.',
  email_not_confirmed: 'Je e-mailadres is nog niet bevestigd.',
  user_banned: 'Dit account is geblokkeerd.',
  over_request_rate_limit: 'Te vaak geprobeerd. Wacht even en probeer het opnieuw.',
};

export class Account {
  constructor(live, { storage = globalThis.localStorage, fetch = (...a) => globalThis.fetch(...a), Channel = globalThis.BroadcastChannel } = {}) {
    Object.assign(this, authOf(live), { storage, fetch, Channel });
  }

  /** De bewaarde sessie, of null. Ook na lang offline blijf je ingelogd. */
  session() {
    try {
      const s = JSON.parse(this.storage.getItem(this.name));
      return s && typeof s.refresh_token === 'string' && typeof s.user?.id === 'string' ? s : null;
    } catch { return null; }
  }

  tell(event, session) {
    if (!this.Channel) return;
    const c = new this.Channel(this.name);
    c.postMessage({ event, session });
    // Meteen sluiten kan het bericht in sommige browsers tegenhouden.
    setTimeout(() => c.close(), 1000)?.unref?.();
  }

  post(path, body, token) {
    return this.fetch(this.url + path, {
      method: 'POST', signal: AbortSignal.timeout(15_000),
      headers: { apikey: this.key, 'Content-Type': 'application/json', ...(token ? { Authorization: `Bearer ${token}` } : {}) },
      body: JSON.stringify(body),
    });
  }

  /** Geeft null als het gelukt is, anders wat er misging. */
  async signIn(email, password) {
    let res, data;
    try { res = await this.post('/token?grant_type=password', { email, password }); } catch { return 'Geen verbinding. Controleer je internet en probeer het opnieuw.'; }
    try { data = await res.json(); } catch { data = {}; }
    if (!res.ok) return MESSAGES[data.error_code] ?? (res.status === 429 ? MESSAGES.over_request_rate_limit : res.status === 400 ? MESSAGES.invalid_credentials : 'Inloggen lukt nu niet. Probeer het later opnieuw.');
    if (!data.access_token || !data.refresh_token || !data.user?.id) return 'Inloggen lukt nu niet. Probeer het later opnieuw.';
    const s = { ...data, expires_at: data.expires_at ?? Math.floor(Date.now() / 1000) + (data.expires_in ?? 3600) };
    try { this.storage.setItem(this.name, JSON.stringify(s)); } catch { return 'Je inlog kan op dit apparaat niet worden bewaard.'; }
    this.tell('SIGNED_IN', s);
    return null;
  }

  /** Uitloggen in deze browser; je telefoon blijft ingelogd. Werkt ook zonder internet. */
  async signOut() {
    const s = this.session();
    this.storage.removeItem(this.name);
    this.tell('SIGNED_OUT', null);
    if (s) try { await this.post('/logout?scope=local', {}, s.access_token); } catch { /* hier is de inlog al weg */ }
  }
}
