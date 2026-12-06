-- =====================================================================
-- FCC Migration 024b — Debtors & Creditors DR/CR ledger
--                      (single entry + double entry)
-- Prerequisite: 024a has been run.
-- Run ONCE in Supabase SQL Editor. Single transaction: all-or-nothing.
--
-- LEDGER MODEL (from your books)
--   DR = they owe you more / you paid them      → money OUT of your account
--   CR = they paid you / you owe them more      → money IN to your account
--   Net position = opening (Dr +, Cr −) + Σ DR − Σ CR
--     net > 0 → Debtor   (balance = net)
--     net < 0 → Creditor (balance = −net)       ← automatic flip, both ways
--   loans.type and loans.balance are DERIVED. Net Worth code is unchanged.
--
-- SINGLE vs DOUBLE ENTRY (per entry)
--   account_id NULL     → single entry: only the loan balance moves
--   account_id set      → double entry: a linked loan_out / loan_in
--                         transaction moves the bank/cash/CC balance too.
--                         Created, edited and deleted together with the
--                         entry (same DB transaction). NW-neutral.
--
-- SAFETY: every loans Net Worth contribution and every accounts.balance
-- is snapshotted first; the migration aborts if any value moved.
-- =====================================================================
begin;

-- 0. Snapshots for the Net Worth guard (step 11)
create temp table _m024_loans on commit drop as
  select id, is_closed,
         case when type = 'debtor' then balance else -balance end as nw
    from public.loans;
create temp table _m024_accounts on commit drop as
  select id, balance from public.accounts;

-- 1. Opening position on each loans row (as on 2026-12-04)
alter table public.loans
  add column opening_balance numeric(12,2),
  add column opening_type    public.loan_type,
  add column opening_date    date;

update public.loans
   set opening_balance = abs(balance),
       opening_type    = case when balance >= 0 then type
                              when type = 'debtor' then 'creditor'::public.loan_type
                              else 'debtor'::public.loan_type end,
       opening_date    = date '2026-12-04';

alter table public.loans
  alter column opening_balance set not null,      -- trigger fills on insert if omitted
  alter column opening_type    set not null,
  alter column opening_date    set not null,
  alter column opening_date    set default current_date,
  add constraint loans_opening_balance_nonneg check (opening_balance >= 0),
  add constraint loans_id_user_id_key unique (id, user_id);

-- Composite keys so loan_entries can enforce same-owner references
alter table public.accounts
  add constraint accounts_id_user_id_key unique (id, user_id);

-- 2. Ledger table
create table public.loan_entries (
  id             uuid primary key default gen_random_uuid(),
  user_id        uuid not null references auth.users(id) on delete cascade,
  loan_id        uuid not null,
  entry_date     date not null default current_date,
  side           text not null check (side in ('DR','CR')),
  amount         numeric(12,2) not null check (amount > 0),
  description    text not null check (length(btrim(description)) > 0),
  account_id     uuid,                                 -- null = single entry
  transaction_id uuid unique references public.transactions(id),
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  constraint loan_entries_loan_owner_fk
    foreign key (loan_id, user_id) references public.loans(id, user_id)
    on delete cascade,
  constraint loan_entries_account_owner_fk
    foreign key (account_id, user_id) references public.accounts(id, user_id),
  constraint loan_entries_double_entry_linked
    check ((account_id is null) = (transaction_id is null))
);

create index loan_entries_loan_order_idx
  on public.loan_entries (loan_id, entry_date, created_at, id);
create index loan_entries_account_idx
  on public.loan_entries (account_id) where account_id is not null;

create trigger set_updated_at
  before update on public.loan_entries
  for each row execute function public.handle_updated_at();

-- 3. Derive loans.type + loans.balance on every insert/update
create or replace function public.loans_derive_balance()
returns trigger language plpgsql set search_path = public as $$
declare
  v_net     numeric;
  v_old_net numeric;
begin
  if tg_op = 'INSERT' then
    new.opening_balance := coalesce(new.opening_balance, new.balance, 0);
    new.opening_type    := coalesce(new.opening_type, new.type);
  else
    if new.balance is distinct from old.balance
       and new.opening_balance is not distinct from old.opening_balance then
      raise exception 'Balance is calculated from the opening balance and DR/CR entries. Edit the opening balance or add an entry.';
    end if;
    if new.type is distinct from old.type
       and new.opening_type is not distinct from old.opening_type then
      raise exception 'Debtor/Creditor is decided by the balance. Edit the opening side or add an entry.';
    end if;
    if exists (select 1 from public.loan_entries e
                where e.loan_id = new.id and e.entry_date < new.opening_date) then
      raise exception 'Opening date % is after existing ledger entries.', new.opening_date;
    end if;
  end if;

  v_net := case when new.opening_type = 'debtor' then new.opening_balance
                else -new.opening_balance end
         + coalesce((select sum(case when e.side = 'DR' then e.amount else -e.amount end)
                       from public.loan_entries e where e.loan_id = new.id), 0);

  if v_net > 0 then
    new.type := 'debtor';   new.balance := v_net;
  elsif v_net < 0 then
    new.type := 'creditor'; new.balance := -v_net;
  else
    new.balance := 0;
    new.type := case when tg_op = 'UPDATE' then old.type else new.opening_type end;
  end if;

  if tg_op = 'UPDATE' and new.is_closed then
    v_old_net := case when old.type = 'debtor' then old.balance else -old.balance end;
    if not old.is_closed and v_net <> 0 then
      raise exception 'Settle only works at ₹0 balance (current: ₹%). Post the final DR/CR entry first.', abs(v_net);
    end if;
    if old.is_closed and v_net <> v_old_net then
      raise exception 'This record is settled. Reopen it before adding or changing entries.';
    end if;
  end if;

  return new;
end $$;

create trigger loans_derive_balance
  before insert or update on public.loans
  for each row execute function public.loans_derive_balance();

-- 4. Entry → linked transaction sync (BEFORE: create/update the transaction)
create or replace function public.loan_entries_sync_before()
returns trigger language plpgsql set search_path = public as $$
declare
  v_open    date;
  v_name    text;
  v_acctype public.account_type;
  v_ttype   public.transaction_type;
  v_note    text;
begin
  select opening_date, counterparty into v_open, v_name
    from public.loans where id = new.loan_id and user_id = new.user_id;
  if v_open is not null and new.entry_date < v_open then
    raise exception 'Entry date % is before the opening date % of this record.', new.entry_date, v_open;
  end if;

  if new.account_id is not null then
    select type into v_acctype from public.accounts
     where id = new.account_id and user_id = new.user_id;
    if v_acctype is null or v_acctype not in ('bank','cash','credit_card') then
      raise exception 'Paid/Received via must be one of your bank, cash or credit-card accounts.';
    end if;
  end if;

  v_ttype := case when new.side = 'DR' then 'loan_out'::public.transaction_type
                  else 'loan_in'::public.transaction_type end;
  v_note  := coalesce(v_name, 'Loan') || ' — ' || new.description;

  perform set_config('fcc.loan_sync', 'on', true);

  if tg_op = 'INSERT' then
    new.transaction_id := null;                      -- never trust a client value
    if new.account_id is not null then
      insert into public.transactions
        (user_id, account_id, type, category, amount, txn_date, note)
      values
        (new.user_id, new.account_id, v_ttype, 'Debtors & Creditors',
         new.amount, new.entry_date, v_note)
      returning id into new.transaction_id;
    end if;
  else
    new.transaction_id := old.transaction_id;        -- link is managed here only
    if new.account_id is null then
      new.transaction_id := null;                    -- old txn removed in AFTER trigger
    elsif old.transaction_id is null then
      insert into public.transactions
        (user_id, account_id, type, category, amount, txn_date, note)
      values
        (new.user_id, new.account_id, v_ttype, 'Debtors & Creditors',
         new.amount, new.entry_date, v_note)
      returning id into new.transaction_id;
    else
      update public.transactions
         set account_id = new.account_id, type = v_ttype, amount = new.amount,
             txn_date = new.entry_date, note = v_note
       where id = old.transaction_id;
    end if;
  end if;

  perform set_config('fcc.loan_sync', 'off', true);
  return new;
end $$;

create trigger loan_entries_sync_before
  before insert or update on public.loan_entries
  for each row execute function public.loan_entries_sync_before();

-- 5. AFTER: remove a linked transaction that is no longer needed
create or replace function public.loan_entries_cleanup_txn()
returns trigger language plpgsql set search_path = public as $$
begin
  if old.transaction_id is not null
     and (tg_op = 'DELETE' or new.transaction_id is null) then
    perform set_config('fcc.loan_sync', 'on', true);
    delete from public.transactions where id = old.transaction_id;
    perform set_config('fcc.loan_sync', 'off', true);
  end if;
  return null;
end $$;

create trigger loan_entries_cleanup_txn
  after update or delete on public.loan_entries
  for each row execute function public.loan_entries_cleanup_txn();

-- 6. AFTER: keep the parent loan balance in sync (full recompute, no drift)
create or replace function public.loan_entries_resync_balance()
returns trigger language plpgsql set search_path = public as $$
begin
  if tg_op in ('UPDATE','DELETE') then
    update public.loans set balance = balance where id = old.loan_id;
  end if;
  if tg_op = 'INSERT' then
    update public.loans set balance = balance where id = new.loan_id;
  elsif tg_op = 'UPDATE' then
    if new.loan_id is distinct from old.loan_id then
      update public.loans set balance = balance where id = new.loan_id;
    end if;
  end if;
  return null;
end $$;

create trigger loan_entries_resync_balance
  after insert or update or delete on public.loan_entries
  for each row execute function public.loan_entries_resync_balance();

-- 7. Guard: loan_in / loan_out can only be written via loan_entries
create or replace function public.transactions_loan_guard()
returns trigger language plpgsql set search_path = public as $$
begin
  if ((tg_op <> 'DELETE' and new.type in ('loan_in','loan_out'))
      or (tg_op <> 'INSERT' and old.type in ('loan_in','loan_out')))
     and coalesce(current_setting('fcc.loan_sync', true), 'off') <> 'on' then
    raise exception 'Loan transactions are managed from Debtors & Creditors (edit or delete the ledger entry there).';
  end if;
  return coalesce(new, old);
end $$;

create trigger transactions_loan_guard
  before insert or update or delete on public.transactions
  for each row execute function public.transactions_loan_guard();

-- 8. Balance triggers: add loan_out / loan_in. All existing branches are
--    unchanged; only `set search_path = public` is added (hardening).
--    loan_out behaves like expense (bank −, CC owed +);
--    loan_in  behaves like income  (bank +, CC owed −).
create or replace function public.apply_transaction_to_balance()
returns trigger language plpgsql security definer set search_path = public as $function$
declare
  from_type account_type;
  to_type account_type;
begin
  select type into from_type from public.accounts where id = new.account_id;
  if new.to_account_id is not null then select type into to_type from public.accounts where id = new.to_account_id; end if;

  if new.type = 'income' then
    if from_type = 'credit_card' then update public.accounts set balance = balance - new.amount where id = new.account_id;
    else update public.accounts set balance = balance + new.amount where id = new.account_id; end if;
  elsif new.type = 'expense' then
    if from_type = 'credit_card' then update public.accounts set balance = balance + new.amount where id = new.account_id;
    else update public.accounts set balance = balance - new.amount where id = new.account_id; end if;
  elsif new.type = 'transfer' then
    if from_type = 'credit_card' then update public.accounts set balance = balance + new.amount where id = new.account_id;
    else update public.accounts set balance = balance - new.amount where id = new.account_id; end if;
    if to_type = 'credit_card' then update public.accounts set balance = balance - new.amount where id = new.to_account_id;
    else update public.accounts set balance = balance + new.amount where id = new.to_account_id; end if;
  elsif new.type = 'investment_buy' then
    if from_type = 'credit_card' then update public.accounts set balance = balance + new.amount where id = new.account_id;
    else update public.accounts set balance = balance - new.amount where id = new.account_id; end if;
  elsif new.type = 'investment_sell' then
    if from_type = 'credit_card' then update public.accounts set balance = balance - new.amount where id = new.account_id;
    else update public.accounts set balance = balance + new.amount where id = new.account_id; end if;
  elsif new.type = 'emi_conversion' then
    update public.accounts set balance = balance - new.amount where id = new.account_id;
  elsif new.type = 'emi_principal' then
    update public.accounts set balance = balance - new.amount where id = new.account_id;
  elsif new.type = 'loan_out' then
    if from_type = 'credit_card' then update public.accounts set balance = balance + new.amount where id = new.account_id;
    else update public.accounts set balance = balance - new.amount where id = new.account_id; end if;
  elsif new.type = 'loan_in' then
    if from_type = 'credit_card' then update public.accounts set balance = balance - new.amount where id = new.account_id;
    else update public.accounts set balance = balance + new.amount where id = new.account_id; end if;
  end if;
  return new;
end;
$function$;

create or replace function public.reverse_transaction_from_balance()
returns trigger language plpgsql security definer set search_path = public as $function$
declare
  from_type account_type;
  to_type account_type;
begin
  select type into from_type from public.accounts where id = old.account_id;
  if old.to_account_id is not null then select type into to_type from public.accounts where id = old.to_account_id; end if;

  if old.type = 'income' then
    if from_type = 'credit_card' then update public.accounts set balance = balance + old.amount where id = old.account_id;
    else update public.accounts set balance = balance - old.amount where id = old.account_id; end if;
  elsif old.type = 'expense' then
    if from_type = 'credit_card' then update public.accounts set balance = balance - old.amount where id = old.account_id;
    else update public.accounts set balance = balance + old.amount where id = old.account_id; end if;
  elsif old.type = 'transfer' then
    if from_type = 'credit_card' then update public.accounts set balance = balance - old.amount where id = old.account_id;
    else update public.accounts set balance = balance + old.amount where id = old.account_id; end if;
    if to_type = 'credit_card' then update public.accounts set balance = balance + old.amount where id = old.to_account_id;
    else update public.accounts set balance = balance - old.amount where id = old.to_account_id; end if;
  elsif old.type = 'investment_buy' then
    if from_type = 'credit_card' then update public.accounts set balance = balance - old.amount where id = old.account_id;
    else update public.accounts set balance = balance + old.amount where id = old.account_id; end if;
  elsif old.type = 'investment_sell' then
    if from_type = 'credit_card' then update public.accounts set balance = balance + old.amount where id = old.account_id;
    else update public.accounts set balance = balance - old.amount where id = old.account_id; end if;
  elsif old.type = 'emi_conversion' then
    update public.accounts set balance = balance + old.amount where id = old.account_id;
  elsif old.type = 'emi_principal' then
    update public.accounts set balance = balance + old.amount where id = old.account_id;
  elsif old.type = 'loan_out' then
    if from_type = 'credit_card' then update public.accounts set balance = balance - old.amount where id = old.account_id;
    else update public.accounts set balance = balance + old.amount where id = old.account_id; end if;
  elsif old.type = 'loan_in' then
    if from_type = 'credit_card' then update public.accounts set balance = balance + old.amount where id = old.account_id;
    else update public.accounts set balance = balance - old.amount where id = old.account_id; end if;
  end if;
  return old;
end;
$function$;

-- NOTE: emi_conversion / emi_principal are still NOT handled on update here,
-- exactly as before (pre-existing gap, reported separately — not changed).
create or replace function public.adjust_transaction_on_update()
returns trigger language plpgsql security definer set search_path = public as $function$
declare
  old_from_type account_type;
  old_to_type account_type;
  new_from_type account_type;
  new_to_type account_type;
begin
  select type into old_from_type from public.accounts where id = old.account_id;
  if old.to_account_id is not null then select type into old_to_type from public.accounts where id = old.to_account_id; end if;
  select type into new_from_type from public.accounts where id = new.account_id;
  if new.to_account_id is not null then select type into new_to_type from public.accounts where id = new.to_account_id; end if;

  -- reverse OLD
  if old.type = 'income' then
    if old_from_type = 'credit_card' then update public.accounts set balance = balance + old.amount where id = old.account_id;
    else update public.accounts set balance = balance - old.amount where id = old.account_id; end if;
  elsif old.type = 'expense' then
    if old_from_type = 'credit_card' then update public.accounts set balance = balance - old.amount where id = old.account_id;
    else update public.accounts set balance = balance + old.amount where id = old.account_id; end if;
  elsif old.type = 'transfer' then
    if old_from_type = 'credit_card' then update public.accounts set balance = balance - old.amount where id = old.account_id;
    else update public.accounts set balance = balance + old.amount where id = old.account_id; end if;
    if old_to_type = 'credit_card' then update public.accounts set balance = balance + old.amount where id = old.to_account_id;
    else update public.accounts set balance = balance - old.amount where id = old.to_account_id; end if;
  elsif old.type = 'investment_buy' then
    if old_from_type = 'credit_card' then update public.accounts set balance = balance - old.amount where id = old.account_id;
    else update public.accounts set balance = balance + old.amount where id = old.account_id; end if;
  elsif old.type = 'investment_sell' then
    if old_from_type = 'credit_card' then update public.accounts set balance = balance + old.amount where id = old.account_id;
    else update public.accounts set balance = balance - old.amount where id = old.account_id; end if;
  elsif old.type = 'loan_out' then
    if old_from_type = 'credit_card' then update public.accounts set balance = balance - old.amount where id = old.account_id;
    else update public.accounts set balance = balance + old.amount where id = old.account_id; end if;
  elsif old.type = 'loan_in' then
    if old_from_type = 'credit_card' then update public.accounts set balance = balance + old.amount where id = old.account_id;
    else update public.accounts set balance = balance - old.amount where id = old.account_id; end if;
  end if;

  -- apply NEW
  if new.type = 'income' then
    if new_from_type = 'credit_card' then update public.accounts set balance = balance - new.amount where id = new.account_id;
    else update public.accounts set balance = balance + new.amount where id = new.account_id; end if;
  elsif new.type = 'expense' then
    if new_from_type = 'credit_card' then update public.accounts set balance = balance + new.amount where id = new.account_id;
    else update public.accounts set balance = balance - new.amount where id = new.account_id; end if;
  elsif new.type = 'transfer' then
    if new_from_type = 'credit_card' then update public.accounts set balance = balance + new.amount where id = new.account_id;
    else update public.accounts set balance = balance - new.amount where id = new.account_id; end if;
    if new_to_type = 'credit_card' then update public.accounts set balance = balance - new.amount where id = new.to_account_id;
    else update public.accounts set balance = balance + new.amount where id = new.to_account_id; end if;
  elsif new.type = 'investment_buy' then
    if new_from_type = 'credit_card' then update public.accounts set balance = balance + new.amount where id = new.account_id;
    else update public.accounts set balance = balance - new.amount where id = new.account_id; end if;
  elsif new.type = 'investment_sell' then
    if new_from_type = 'credit_card' then update public.accounts set balance = balance - new.amount where id = new.account_id;
    else update public.accounts set balance = balance + new.amount where id = new.account_id; end if;
  elsif new.type = 'loan_out' then
    if new_from_type = 'credit_card' then update public.accounts set balance = balance + new.amount where id = new.account_id;
    else update public.accounts set balance = balance - new.amount where id = new.account_id; end if;
  elsif new.type = 'loan_in' then
    if new_from_type = 'credit_card' then update public.accounts set balance = balance - new.amount where id = new.account_id;
    else update public.accounts set balance = balance + new.amount where id = new.account_id; end if;
  end if;
  return new;
end;
$function$;

-- 9. Normalise any existing negative balances into the correct side
update public.loans set balance = balance where balance < 0;

-- 10. RLS (Migration 023 pattern)
alter table public.loan_entries enable row level security;

create policy "loan_entries_select" on public.loan_entries
  for select using (user_id = auth.uid());
create policy "loan_entries_insert" on public.loan_entries
  for insert with check (user_id = auth.uid()
    and exists (select 1 from public.loans l where l.id = loan_id and l.user_id = auth.uid())
    and (account_id is null or exists (select 1 from public.accounts a
                                        where a.id = account_id and a.user_id = auth.uid())));
create policy "loan_entries_update" on public.loan_entries
  for update using (user_id = auth.uid())
  with check (user_id = auth.uid()
    and exists (select 1 from public.loans l where l.id = loan_id and l.user_id = auth.uid())
    and (account_id is null or exists (select 1 from public.accounts a
                                        where a.id = account_id and a.user_id = auth.uid())));
create policy "loan_entries_delete" on public.loan_entries
  for delete using (user_id = auth.uid());

-- Ledger view: running balance as amount + Dr/Cr (caller's RLS applies)
create view public.loan_ledger with (security_invoker = true) as
with r as (
  select e.*, l.counterparty, a.name as account_name,
         case when l.opening_type = 'debtor' then l.opening_balance else -l.opening_balance end
         + sum(case when e.side = 'DR' then e.amount else -e.amount end) over (
             partition by e.loan_id order by e.entry_date, e.created_at, e.id
             rows between unbounded preceding and current row) as running_net
    from public.loan_entries e
    join public.loans l on l.id = e.loan_id
    left join public.accounts a on a.id = e.account_id
)
select id, user_id, loan_id, counterparty, entry_date, side, amount,
       case when side = 'DR' then amount end as debit,
       case when side = 'CR' then amount end as credit,
       description, account_id, account_name, transaction_id,
       case when account_id is null then 'single' else 'double' end as entry_mode,
       running_net,
       abs(running_net)                       as running_balance,
       case when running_net > 0 then 'Dr'
            when running_net < 0 then 'Cr' end as running_side,
       created_at
  from r;

-- 11. Net Worth guard: abort if ANY loan NW contribution / status or ANY
--     account balance moved during this migration
do $$
begin
  if (select count(*) from public.loans) <> (select count(*) from _m024_loans)
     or exists (select 1 from _m024_loans b join public.loans l using (id)
                 where b.nw is distinct from
                       (case when l.type = 'debtor' then l.balance else -l.balance end)
                    or b.is_closed is distinct from l.is_closed)
     or exists (select 1 from _m024_accounts b join public.accounts a using (id)
                 where a.balance is distinct from b.balance) then
    raise exception 'M024 ABORTED: a Net Worth input changed — nothing applied.';
  end if;
end $$;

commit;
