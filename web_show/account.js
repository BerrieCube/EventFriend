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
  constructor(live, { storage = globalThis.localStorage, fetch = (...a) => globalThis.fetch(...a), Channel = globalThis.BroadcastChannel, locks = globalThis.navigator?.locks, pause = 1000 } = {}) {
    Object.assign(this, authOf(live), { storage, fetch, Channel, locks, pause });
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

  /** Zelfde gegevens als bij inloggen, met een verlooptijd erbij. */
  whole(data) {
    return data?.access_token && data.refresh_token && data.user?.id
      ? { ...data, expires_at: data.expires_at ?? Math.floor(Date.now() / 1000) + (data.expires_in ?? 3600) } : null;
  }

  /**
   * Geldige toegang voor de database: { token, user } of { error }, met error
   * 'login' (opnieuw inloggen) of 'offline' (later nog eens). [bad]: token dat
   * de server net weigerde.
   *
   * EventFriend en NoteFriend vernieuwen dezelfde inlog. Daarom altijd uitgaan
   * van wat er nu is bewaard, nooit van iets uit het geheugen, en bij een
   * weigering nooit de andere apps uitloggen.
   */
  access(bad) {
    const run = () => this.refresh(bad);
    return this.locks ? this.locks.request('showfriend-' + this.name, run) : run();
  }

  async refresh(bad) {
    const ok = (s) => ({ token: s.access_token, user: s.user.id });
    const s = this.session();
    if (!s) return { error: 'login' };
    // Net zelf vernieuwd: ook goed als de klok van deze laptop verkeerd staat.
    const fresh = this.fresh?.token === s.access_token && Date.now() - this.fresh.at < 40 * 60_000;
    if (s.access_token !== bad && (fresh || s.expires_at * 1000 - Date.now() > 60_000)) return ok(s);
    let res, data = null;
    try { res = await this.post('/token?grant_type=refresh_token', { refresh_token: s.refresh_token }); } catch { return { error: 'offline' }; }
    try { data = this.whole(await res.json()); } catch { /* geen leesbaar antwoord */ }
    if (res.ok && data) {
      const now = this.session();
      // Intussen uitgelogd, of door een andere app vernieuwd: dat gaat voor.
      if (!now) return { error: 'login' };
      if (now.refresh_token !== s.refresh_token) return ok(now);
      try { this.storage.setItem(this.name, JSON.stringify(data)); } catch { return { error: 'offline' }; }
      this.fresh = { token: data.access_token, at: Date.now() };
      this.tell('TOKEN_REFRESHED', data);
      return ok(data);
    }
    if (res.ok || res.status >= 500 || res.status === 429) return { error: 'offline' };
    // Geweigerd. Misschien was een andere app net iets eerder.
    await new Promise((r) => setTimeout(r, this.pause));
    const now = this.session();
    return now && now.refresh_token !== s.refresh_token && now.expires_at * 1000 > Date.now() ? ok(now) : { error: 'login' };
  }

  /** Geeft null als het gelukt is, anders wat er misging. */
  async signIn(email, password) {
    let res, data;
    try { res = await this.post('/token?grant_type=password', { email, password }); } catch { return 'Geen verbinding. Controleer je internet en probeer het opnieuw.'; }
    try { data = await res.json(); } catch { data = {}; }
    if (!res.ok) return MESSAGES[data.error_code] ?? (res.status === 429 ? MESSAGES.over_request_rate_limit : res.status === 400 ? MESSAGES.invalid_credentials : 'Inloggen lukt nu niet. Probeer het later opnieuw.');
    const s = this.whole(data);
    if (!s) return 'Inloggen lukt nu niet. Probeer het later opnieuw.';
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
