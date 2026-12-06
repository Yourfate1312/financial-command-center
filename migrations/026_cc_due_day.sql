-- =====================================================================
-- FCC Migration 026 — Credit-card due day (auto-rolling due date)
-- Run ONCE in Supabase SQL Editor, AFTER Migration 025.
-- Due date = first date with this day-of-month AFTER the statement date
--   Kotak: statement 5th  → due 23rd (same month)
--   IDFC : statement 17th → due 2nd  (next month)
-- Changes NO balance and NO Net Worth figure.
-- =====================================================================
begin;

create temp table _m026_before on commit drop as
  select id, balance, emi_liability from public.accounts;

alter table public.accounts
  add column due_day smallint,
  add constraint accounts_due_day_range check (due_day between 1 and 31);

update public.accounts set statement_day = 5,  due_day = 23
 where type = 'credit_card' and name ilike '%kotak%';
update public.accounts set statement_day = 17, due_day = 2
 where type = 'credit_card' and name ilike '%idfc%';

do $$
begin
  if exists (select 1 from _m026_before b join public.accounts a using (id)
              where b.balance is distinct from a.balance
                 or b.emi_liability is distinct from a.emi_liability) then
    raise exception 'M026 ABORTED: a balance changed — nothing applied.';
  end if;
end $$;

commit;

-- Check: select name, statement_day, due_day from accounts where type = 'credit_card';
