-- 041: private brief pages (holdings news, positions, reviews). Owner-only; never stored in this repo.
-- Read: the signed-in owner. Write: the server key only (scripts/private_brief_push.py).
-- The table refuses text that looks like a PAN, an account / card number, or an OTP / CVV / password.
begin;
create or replace function public.fcc_private_text_ok(t text) returns boolean
language sql immutable set search_path = pg_catalog as $$
  select x !~* '\m[a-z]{5}[0-9]{4}[a-z]\M'                       -- PAN
     and x !~ '[0-9]{9,}'                                        -- account number (write big figures with commas)
     and x !~ '\m[0-9]{4}[ -][0-9]{4}[ -][0-9]{4}\M'             -- card number
     and x !~* '\m(otp|cvv|password)\M\s*(is|:|=)\s*\S'
  from (select regexp_replace(coalesce(t, ''), 'https?://[^\s)]+', '', 'g') x) s   -- links may hold long ids
$$;
create table public.private_briefs (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  brief_date date not null,
  session text not null check (session in ('am', 'pm', 'adhoc')),
  kind text not null check (kind in ('holdings_news', 'positions', 'holdings_review', 'impact')),
  title text not null,
  markdown text not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (user_id, brief_date, session, kind),
  constraint private_briefs_no_secrets check (public.fcc_private_text_ok(title) and public.fcc_private_text_ok(markdown))
);
alter table public.private_briefs enable row level security;
revoke all on public.private_briefs from public, anon, authenticated;
grant select on public.private_briefs to authenticated;
grant all on public.private_briefs to service_role;
create policy private_briefs_owner_read on public.private_briefs for select to authenticated using (auth.uid() = user_id);
commit;
