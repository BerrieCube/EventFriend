-- Een oudere versie mag een nieuwere niet overschrijven.
-- Elk apparaat stuurt bij een wijziging het tijdstip van wijzigen mee
-- (updated_at). Komt er een upload binnen die ouder is dan wat er al staat,
-- dan blijft de bestaande (nieuwere) versie staan. server_updated_at wordt
-- wel bijgewerkt, zodat het apparaat de nieuwere versie bij de volgende
-- sync weer ophaalt.
create or replace function public.records_touch()
returns trigger language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'UPDATE' and new.updated_at < old.updated_at then
    new.data := old.data;
    new.deleted := old.deleted;
    new.updated_at := old.updated_at;
  end if;
  new.server_updated_at := clock_timestamp();
  return new;
end $$;
