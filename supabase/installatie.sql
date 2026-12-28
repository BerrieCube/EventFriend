-- EventFriend en NoteFriend: maakt een lege Supabase klaar voor gebruik.
-- Plak alles in de SQL Editor en klik op Run. Nog een keer uitvoeren kan geen
-- kwaad: er wordt niets gewist of overschreven.
--
-- Voor nieuwe databases, en om een bestaande bij te werken. Zelfde
-- eindresultaat als de bestanden in migrations/, met uitdrukkelijk toegang voor
-- ingelogde gebruikers. Wijzigt daar iets, pas dit bestand dan ook aan
-- (test/database_test.dart let daarop).

-- Alle gegevens staan in één tabel. Iedere gebruiker ziet alleen de eigen rijen.
create table if not exists public.records (
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  kind text not null,
  id text not null,
  data jsonb,
  deleted boolean not null default false,
  updated_at timestamptz not null,
  server_updated_at timestamptz not null default now(),
  primary key (user_id, kind, id),
  constraint records_kind_check
    check (kind in ('calendar', 'job', 'note', 'photo', 'hours', 'doc', 'app',
                    'jobmeta', 'setting', 'show', 'showprive'))
);

-- Bestond de tabel al van een eerdere keer, dan krijgt hij hier dezelfde lijst
-- met toegestane soorten. Je gegevens blijven staan.
alter table public.records drop constraint if exists records_kind_check;
alter table public.records add constraint records_kind_check
  check (kind in ('calendar', 'job', 'note', 'photo', 'hours', 'doc', 'app',
                  'jobmeta', 'setting', 'show', 'showprive'));

create index if not exists records_user_server_updated
  on public.records (user_id, server_updated_at);

-- Een oudere versie mag een nieuwere niet overschrijven.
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

create or replace trigger records_touch before insert or update on public.records
  for each row execute function public.records_touch();

alter table public.records enable row level security;

-- Alleen wie is ingelogd mag bij de tabel. Nieuwe Supabase-projecten geven die
-- toegang niet meer vanzelf.
grant usage on schema public to authenticated;
grant select, insert, update, delete on table public.records to authenticated;
revoke all on table public.records from anon;

-- Privémappen voor foto's en documenten.
insert into storage.buckets (id, name, public)
values ('photos', 'photos', false)
on conflict (id) do nothing;
insert into storage.buckets (id, name, public, file_size_limit)
values ('files', 'files', false, 52428800)
on conflict (id) do nothing;

-- Wie mag wat: altijd alleen de eigen gegevens.
do $$
begin
  if not exists (select from pg_policies where schemaname = 'public'
      and tablename = 'records' and policyname = 'eigen records lezen') then
    create policy "eigen records lezen" on public.records
      for select to authenticated
      using ((select auth.uid()) = user_id);
  end if;
  if not exists (select from pg_policies where schemaname = 'public'
      and tablename = 'records' and policyname = 'eigen records toevoegen') then
    create policy "eigen records toevoegen" on public.records
      for insert to authenticated
      with check ((select auth.uid()) = user_id);
  end if;
  if not exists (select from pg_policies where schemaname = 'public'
      and tablename = 'records' and policyname = 'eigen records wijzigen') then
    create policy "eigen records wijzigen" on public.records
      for update to authenticated
      using ((select auth.uid()) = user_id) with check ((select auth.uid()) = user_id);
  end if;
  if not exists (select from pg_policies where schemaname = 'public'
      and tablename = 'records' and policyname = 'eigen records verwijderen') then
    create policy "eigen records verwijderen" on public.records
      for delete to authenticated
      using ((select auth.uid()) = user_id);
  end if;
  if not exists (select from pg_policies where schemaname = 'storage'
      and tablename = 'objects' and policyname = 'eigen fotos lezen') then
    create policy "eigen fotos lezen" on storage.objects
      for select to authenticated
      using (bucket_id = 'photos' and (storage.foldername(name))[1] = (select auth.uid())::text);
  end if;
  if not exists (select from pg_policies where schemaname = 'storage'
      and tablename = 'objects' and policyname = 'eigen fotos uploaden') then
    create policy "eigen fotos uploaden" on storage.objects
      for insert to authenticated
      with check (bucket_id = 'photos' and (storage.foldername(name))[1] = (select auth.uid())::text);
  end if;
  if not exists (select from pg_policies where schemaname = 'storage'
      and tablename = 'objects' and policyname = 'eigen fotos wijzigen') then
    create policy "eigen fotos wijzigen" on storage.objects
      for update to authenticated
      using (bucket_id = 'photos' and (storage.foldername(name))[1] = (select auth.uid())::text);
  end if;
  if not exists (select from pg_policies where schemaname = 'storage'
      and tablename = 'objects' and policyname = 'eigen fotos verwijderen') then
    create policy "eigen fotos verwijderen" on storage.objects
      for delete to authenticated
      using (bucket_id = 'photos' and (storage.foldername(name))[1] = (select auth.uid())::text);
  end if;
  if not exists (select from pg_policies where schemaname = 'storage'
      and tablename = 'objects' and policyname = 'eigen bestanden lezen') then
    create policy "eigen bestanden lezen" on storage.objects
      for select to authenticated
      using (bucket_id = 'files' and (storage.foldername(name))[1] = (select auth.uid())::text);
  end if;
  if not exists (select from pg_policies where schemaname = 'storage'
      and tablename = 'objects' and policyname = 'eigen bestanden uploaden') then
    create policy "eigen bestanden uploaden" on storage.objects
      for insert to authenticated
      with check (bucket_id = 'files' and (storage.foldername(name))[1] = (select auth.uid())::text);
  end if;
  if not exists (select from pg_policies where schemaname = 'storage'
      and tablename = 'objects' and policyname = 'eigen bestanden wijzigen') then
    create policy "eigen bestanden wijzigen" on storage.objects
      for update to authenticated
      using (bucket_id = 'files' and (storage.foldername(name))[1] = (select auth.uid())::text);
  end if;
  if not exists (select from pg_policies where schemaname = 'storage'
      and tablename = 'objects' and policyname = 'eigen bestanden verwijderen') then
    create policy "eigen bestanden verwijderen" on storage.objects
      for delete to authenticated
      using (bucket_id = 'files' and (storage.foldername(name))[1] = (select auth.uid())::text);
  end if;
end $$;

-- De verbinding meteen laten weten dat de tabel er is.
notify pgrst, 'reload schema';
