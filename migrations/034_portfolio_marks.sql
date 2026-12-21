-- 034 Portfolio marks: daily cost + mark-to-market of holdings (information only; no Net Worth effect)
-- Written by scripts/portfolio_mtm.py (service key, via the scheduled market-brief runs). Read by Portfolio.
begin;
create table if not exists public.portfolio_marks (
  user_id       uuid not null references auth.users(id) on delete cascade,
  mark_date     date not null,
  session       text not null check (session in ('am','pm','adhoc')),
  as_of         timestamptz not null default now(),
  usd_inr       numeric(12,4),
  cost          numeric(16,2) not null,
  market_value  numeric(16,2) not null,
  unrealised    numeric(16,2) not null,
  day_change    numeric(16,2),
  priced        int not null default 0,
  unpriced      text[] not null default '{}',
  holdings      jsonb not null default '[]',   -- [{sym, cat, qty, cost, ccy, price, prev, price_inr, value, pnl, day}]
  created_at    timestamptz not null default now(),
  primary key (user_id, mark_date, session)
);
alter table public.portfolio_marks enable row level security;
drop policy if exists pm_select on public.portfolio_marks;
create policy pm_select on public.portfolio_marks for select using (auth.uid() = user_id);
drop policy if exists pm_delete on public.portfolio_marks;
create policy pm_delete on public.portfolio_marks for delete using (auth.uid() = user_id);
revoke all on public.portfolio_marks from anon;
grant select, delete on public.portfolio_marks to authenticated;
create index if not exists portfolio_marks_recent on public.portfolio_marks (user_id, mark_date desc, as_of desc);
commit;
select 'portfolio_marks' t, count(*) from public.portfolio_marks;
