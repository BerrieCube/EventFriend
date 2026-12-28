-- Shows van ShowFriend in je account: 'show' is het leesbare deel, 'showprive'
-- heeft de sleutels van de links. Alleen de lijst met toegestane soorten wordt
-- langer; bestaande gegevens veranderen niet.
begin;
set local lock_timeout = '5s';
alter table public.records drop constraint if exists records_kind_check;
alter table public.records add constraint records_kind_check
  check (kind in ('calendar', 'job', 'note', 'photo', 'hours', 'doc', 'app',
                  'jobmeta', 'setting', 'show', 'showprive'));
commit;
