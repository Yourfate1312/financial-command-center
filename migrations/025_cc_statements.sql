-- =====================================================================
-- FCC Migration 025 — Credit-card statement figures
-- Run ONCE in Supabase SQL Editor. Single transaction: all-or-nothing.
--
-- Each statement-based card carries two figures, typed from the statement:
--   accounts.balance       = Non-EMI card balance (amount owed, positive)
--   accounts.emi_liability = Total future EMI liability (incl. interest + GST)
-- Every update is kept as a dated row in cc_statements (audit trail).
-- Adding this migration changes NO balance and NO Net Worth figure.
-- =====================================================================
begin;

-- 0. Snapshot balances for the guard at the end
create temp table _m025_before on commit drop as
  select id, balance from public.accounts;

-- 1. New columns on accounts
alter table public.accounts
  add column emi_liability numeric(14,2) not null default 0,
  add column statement_day smallint,
  add constraint accounts_emi_liability_nonneg check (emi_liability >= 0),
  add constraint accounts_statement_day_range check (statement_day between 1 and 31);

-- 2. Statement history
create table public.cc_statements (
  id              uuid primary key default gen_random_uuid(),
  user_id         uuid not null references auth.users(id) on delete cascade,
  account_id      uuid not null,
  statement_date  date not null,
  non_emi_balance numeric(14,2) not null check (non_emi_balance >= 0),
  emi_liability   numeric(14,2) not null default 0 check (emi_liability >= 0),
  note            text,
  created_at      timestamptz not null default now(),
  constraint cc_statements_account_owner_fk          -- same owner, enforced by DB
    foreign key (account_id, user_id) references public.accounts(id, user_id)
    on delete cascade,
  constraint cc_statements_one_per_date unique (account_id, statement_date)
);

create index cc_statements_account_date_idx
  on public.cc_statements (account_id, statement_date desc);

-- 3. Only credit cards; the latest statement sets the card's two figures
create or replace function public.cc_statements_apply()
returns trigger language plpgsql set search_path = public as $$
declare v_type public.account_type;
begin
  select type into v_type from public.accounts where id = new.account_id;
  if v_type is distinct from 'credit_card' then
    raise exception 'Statements can only be recorded for credit cards.';
  end if;

  -- An older (back-dated) statement is history only; it never overwrites a newer one
  if not exists (select 1 from public.cc_statements s
                  where s.account_id = new.account_id
                    and s.statement_date > new.statement_date) then
    update public.accounts
       set balance       = new.non_emi_balance,
           emi_liability = new.emi_liability
     where id = new.account_id;
  end if;
  return new;
end $$;

create trigger cc_statements_apply
  after insert on public.cc_statements
  for each row execute function public.cc_statements_apply();

-- Statements are a record of what the bank said: no edits (delete + re-enter instead)
create or replace function public.cc_statements_no_update()
returns trigger language plpgsql as $$
begin
  raise exception 'Statements cannot be edited. Delete it and enter it again.';
end $$;

create trigger cc_statements_no_update
  before update on public.cc_statements
  for each row execute function public.cc_statements_no_update();

-- 4. RLS (Migration 023 pattern)
alter table public.cc_statements enable row level security;

create policy "cc_statements_select" on public.cc_statements
  for select using (user_id = auth.uid());
create policy "cc_statements_insert" on public.cc_statements
  for insert with check (user_id = auth.uid());
create policy "cc_statements_delete" on public.cc_statements
  for delete using (user_id = auth.uid());

-- 5. Statement days: Kotak = 5th, IDFC = 17th (matched by card name)
update public.accounts set statement_day = 5
 where type = 'credit_card' and name ilike '%kotak%';
update public.accounts set statement_day = 17
 where type = 'credit_card' and name ilike '%idfc%';

-- 6. Guard: abort if any balance moved
do $$
begin
  if exists (select 1 from _m025_before b join public.accounts a using (id)
              where b.balance is distinct from a.balance
                 or a.emi_liability <> 0) then
    raise exception 'M025 ABORTED: a balance changed — nothing applied.';
  end if;
end $$;

commit;

-- Check after running (should list your cards with statement_day 5 / 17):
-- select name, balance, emi_liability, statement_day from accounts where type = 'credit_card';
