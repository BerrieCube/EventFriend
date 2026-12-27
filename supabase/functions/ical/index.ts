// Haalt een Rentman iCal-agenda op namens de ingelogde gebruiker.
// Nodig voor de webversie: de browser mag de agenda niet zelf ophalen (CORS).
// Alleen ingelogde gebruikers kunnen deze functie aanroepen. Dat controleert de
// functie zelf: de openbare sleutel van het project telt voor Supabase ook als
// geldig, en die staat in de app en in gedeelde links.

const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

async function loggedIn(req: Request): Promise<boolean> {
  const authorization = req.headers.get('Authorization');
  const base = Deno.env.get('SUPABASE_URL');
  if (!authorization || !base) return false;
  const res = await fetch(`${base}/auth/v1/user`, {
    headers: { authorization, apikey: req.headers.get('apikey') ?? Deno.env.get('SUPABASE_ANON_KEY') ?? '' },
  });
  await res.body?.cancel();
  return res.ok;
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors });
  try {
    if (!(await loggedIn(req))) {
      return new Response('Log eerst in', { status: 401, headers: cors });
    }
    const { url } = await req.json();
    if (typeof url !== 'string') throw new Error('url ontbreekt');
    const target = url.trim().replace(/^webcal:\/\//i, 'https://');
    const parsed = new URL(target);
    if (parsed.protocol !== 'https:' && parsed.protocol !== 'http:') {
      throw new Error('Alleen http(s)-links');
    }
    const res = await fetch(parsed, { headers: { 'User-Agent': 'EventFriend' } });
    const text = await res.text();
    if (!res.ok) {
      return new Response(`Agenda-server gaf status ${res.status}`, { status: 502, headers: cors });
    }
    if (!text.includes('BEGIN:VCALENDAR')) {
      return new Response('Dit lijkt geen iCal-agenda te zijn', { status: 422, headers: cors });
    }
    return new Response(text, {
      headers: { ...cors, 'Content-Type': 'text/plain; charset=utf-8' },
    });
  } catch (e) {
    return new Response(String(e instanceof Error ? e.message : e), { status: 400, headers: cors });
  }
});
