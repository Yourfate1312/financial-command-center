-- 037 Gambling guardrail: a monthly loss limit set by the owner (Gambling tab). Information only; nothing is blocked.
-- Combined month P&L = snooker + cards sessions + Stake (noted P&L, else balance-implied) + settled bets.
-- FCC warns at 75% and 100% of the limit (Gambling tab, Home, 20:40 integrity check).
begin;
alter table public.profiles add column if not exists gambling_monthly_limit numeric(12,2);
do $$ begin
  alter table public.profiles add constraint profiles_gambling_limit_chk check (gambling_monthly_limit is null or gambling_monthly_limit > 0);
exception when duplicate_object then null; end $$;
commit;
select 'profiles.gambling_monthly_limit' k, count(*) v from information_schema.columns where table_name = 'profiles' and column_name = 'gambling_monthly_limit';
