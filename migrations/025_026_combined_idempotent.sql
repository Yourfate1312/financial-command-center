-- FCC Migrations 025 + 026 combined — SAFE TO RE-RUN (skips anything already created)
-- Nothing here changes any balance; only adds columns/table/rules and sets statement + due days.

alter table public.accounts add column if not exists emi_liability numeric(14,2) not null default 0;
alter table public.accounts add column if not exists statement_day smallint;
alter table public.accounts add column if not exists due_day smallint;

do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'accounts_emi_liability_nonneg') then
    alter table public.accounts add constraint accounts_emi_liability_nonneg check (emi_liability >= 0);
  end if;
  if not exists (select 1 from pg_constraint where conname = 'accounts_statement_day_range') then
    alter table public.accounts add constraint accounts_statement_day_range check (statement_day between 1 and 31);
  end if;
  if not exists (select 1 from pg_constraint where conname = 'accounts_due_day_range') then
    alter table public.accounts add constraint accounts_due_day_range check (due_day between 1 and 31);
  end if;
end $$;

create table if not exists public.cc_statements (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  account_id uuid not null,
  statement_date date not null,
  non_emi_balance numeric(14,2) not null check (non_emi_balance >= 0),
  emi_liability numeric(14,2) not null default 0 check (emi_liability >= 0),
  note text,
  created_at timestamptz not null default now(),
  constraint cc_statements_account_owner_fk foreign key (account_id, user_id)
    references public.accounts(id, user_id) on delete cascade,
  constraint cc_statements_one_per_date unique (account_id, statement_date)
);
create index if not exists cc_statements_account_date_idx on public.cc_statements (account_id, statement_date desc);

create or replace function public.cc_statements_apply()
returns trigger language plpgsql set search_path = public as $$
declare v_type public.account_type;
begin
  select type into v_type from public.accounts where id = new.account_id;
  if v_type is distinct from 'credit_card' then
    raise exception 'Statements can only be recorded for credit cards.';
  end if;
  if not exists (select 1 from public.cc_statements s
                  where s.account_id = new.account_id and s.statement_date > new.statement_date) then
    update public.accounts set balance = new.non_emi_balance, emi_liability = new.emi_liability
     where id = new.account_id;
  end if;
  return new;
end $$;
drop trigger if exists cc_statements_apply on public.cc_statements;
create trigger cc_statements_apply after insert on public.cc_statements
  for each row execute function public.cc_statements_apply();

create or replace function public.cc_statements_no_update()
returns trigger language plpgsql as $$
begin raise exception 'Statements cannot be edited. Delete it and enter it again.'; end $$;
drop trigger if exists cc_statements_no_update on public.cc_statements;
create trigger cc_statements_no_update before update on public.cc_statements
  for each row execute function public.cc_statements_no_update();

alter table public.cc_statements enable row level security;
drop policy if exists "cc_statements_select" on public.cc_statements;
drop policy if exists "cc_statements_insert" on public.cc_statements;
drop policy if exists "cc_statements_delete" on public.cc_statements;
create policy "cc_statements_select" on public.cc_statements for select using (user_id = auth.uid());
create policy "cc_statements_insert" on public.cc_statements for insert with check (user_id = auth.uid());
create policy "cc_statements_delete" on public.cc_statements for delete using (user_id = auth.uid());

update public.accounts set statement_day = 5,  due_day = 23
 where type = 'credit_card' and name ilike '%kotak%';
update public.accounts set statement_day = 17, due_day = 2
 where type = 'credit_card' and name ilike '%idfc%';

-- Result: your cards (balances must be exactly as before; emi_liability 0)
select name, balance, emi_liability, statement_day, due_day
  from public.accounts where type = 'credit_card' order by name;
