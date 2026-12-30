-- 043: market briefs can never be public (they hold the owner's portfolio from 30 Dec 2026).
begin;
update public.profiles set market_brief_public = false where market_brief_public;
alter table public.profiles add constraint market_briefs_always_private check (market_brief_public = false);
commit;
