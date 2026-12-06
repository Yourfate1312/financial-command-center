-- =====================================================================
-- FCC Migration 028 — Stake Pool sub-ledger
-- Safe to re-run. Changes NO existing balance.
--
-- Stake holds several people's money. Each person's Stake POSITION
-- (their money inside Stake) = opening portion + Stake-tagged D&C entries
--   (CR raises it, DR lowers it).
-- YOUR position = Stake balance − Σ everyone else's position.
--   result  : wins/losses (Migration 027)            → your share is P&L
--   pay_in  : they pay you, you deposit to Stake     → Stake +, their CR (single entry)
--   pay_out : you pay them, money stays in Stake     → their DR via your bank; Stake unchanged
-- =====================================================================

-- 1. Mark shared-pool accounts
alter table public.accounts add column if not exists is_pool boolean not null default false;
update public.accounts set is_pool = true where name ilike '%stake%' and type = 'gambling';

-- 2. Tag D&C entries that belong to a pool
alter table public.loan_entries add column if not exists pool_account_id uuid
  references public.accounts(id) on delete set null;
create index if not exists loan_entries_pool_idx on public.loan_entries (pool_account_id, loan_id);

-- Back-fill: entries already posted by the Stake update screen (Migration 027)
update public.loan_entries e
   set pool_account_id = a.id
  from public.accounts a
 where e.pool_account_id is null
   and a.user_id = e.user_id and a.is_pool
   and (e.description like 'Stake win on '  || a.name || '%'
     or e.description like 'Stake loss on ' || a.name || '%');

-- 3. Kind of each history row
alter table public.balance_updates add column if not exists kind text not null default 'result';
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'balance_updates_kind_chk') then
    alter table public.balance_updates add constraint balance_updates_kind_chk
      check (kind in ('result','pay_in','pay_out'));
  end if;
end $$;
-- pay-ins / pay-outs are never P&L
alter table public.balance_updates drop constraint if exists balance_updates_math;
alter table public.balance_updates add constraint balance_updates_math check (
  change = new_balance - old_balance
  and (case when kind = 'result' then own_share = change - others_share else own_share = 0 end));

-- 4. One-time opening portions (already inside D&C balances — nothing is posted)
create table if not exists public.pool_openings (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid not null references auth.users(id) on delete cascade,
  account_id  uuid not null,
  loan_id     uuid not null,
  amount      numeric(14,2) not null,          -- + = their money in the pool
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  constraint pool_openings_account_fk foreign key (account_id, user_id)
    references public.accounts(id, user_id) on delete cascade,
  constraint pool_openings_loan_fk foreign key (loan_id, user_id)
    references public.loans(id, user_id) on delete cascade,
  constraint pool_openings_one unique (account_id, loan_id)
);
alter table public.pool_openings enable row level security;
drop policy if exists "pool_openings_all" on public.pool_openings;
create policy "pool_openings_all" on public.pool_openings
  for all using (user_id = auth.uid()) with check (user_id = auth.uid());

-- 5. Positions (security_invoker → RLS of the caller applies)
create or replace view public.pool_positions with (security_invoker = true) as
with tagged as (
  select e.user_id, e.pool_account_id as account_id, e.loan_id,
         sum(case when e.side = 'CR' then e.amount else -e.amount end) as moved
    from public.loan_entries e
   where e.pool_account_id is not null
   group by 1, 2, 3
), keys as (
  select user_id, account_id, loan_id from tagged
  union
  select user_id, account_id, loan_id from public.pool_openings
)
select k.user_id, k.account_id, k.loan_id, l.counterparty,
       coalesce(o.amount, 0) as opening,
       coalesce(t.moved, 0)  as moved,
       coalesce(o.amount, 0) + coalesce(t.moved, 0) as position
  from keys k
  join public.loans l on l.id = k.loan_id
  left join public.pool_openings o on o.account_id = k.account_id and o.loan_id = k.loan_id
  left join tagged t on t.account_id = k.account_id and t.loan_id = k.loan_id;

-- 6. Win/loss updates now tag their ledger entries
create or replace function public.apply_balance_update(
  p_account_id uuid, p_new_balance numeric, p_date date,
  p_splits jsonb default '[]'::jsonb, p_note text default null
) returns uuid
language plpgsql security invoker set search_path = public as $$
declare
  v_uid uuid := auth.uid(); v_acc public.accounts%rowtype; v_split jsonb;
  v_loan uuid; v_amt numeric; v_res text; v_name text;
  v_others numeric := 0; v_out jsonb := '[]'::jsonb; v_id uuid; v_desc text;
begin
  if v_uid is null then raise exception 'Not signed in.'; end if;
  if p_new_balance is null or p_new_balance < 0 then raise exception 'New balance must be ₹0 or more.'; end if;
  if p_date is null then raise exception 'Date is required.'; end if;

  select * into v_acc from public.accounts where id = p_account_id and user_id = v_uid for update;
  if not found then raise exception 'Account not found.'; end if;
  if v_acc.type = 'credit_card' then raise exception 'Use Credit Cards → Update From Statement for cards.'; end if;

  for v_split in select * from jsonb_array_elements(coalesce(p_splits, '[]'::jsonb)) loop
    v_amt := (v_split->>'amount')::numeric; v_res := v_split->>'result';
    if v_amt is null or v_amt <= 0 then raise exception 'Each person''s amount must be more than ₹0.'; end if;
    if v_res not in ('won','lost') then raise exception 'Result must be won or lost.'; end if;
    v_loan := nullif(v_split->>'loan_id', '')::uuid;
    if v_loan is null then
      v_name := btrim(coalesce(v_split->>'counterparty', ''));
      if v_name = '' then raise exception 'Pick a person or type a new name.'; end if;
      insert into public.loans (user_id, type, counterparty, balance, opening_balance, opening_type, opening_date)
      values (v_uid, 'debtor', v_name, 0, 0, 'debtor', p_date) returning id into v_loan;
    else
      select counterparty into v_name from public.loans where id = v_loan and user_id = v_uid;
      if not found then raise exception 'Person not found in Debtors & Creditors.'; end if;
    end if;
    v_desc := 'Stake ' || case when v_res = 'won' then 'win' else 'loss' end
              || ' on ' || v_acc.name || coalesce(' — ' || nullif(btrim(p_note), ''), '');
    insert into public.loan_entries (user_id, loan_id, entry_date, side, amount, description, pool_account_id)
    values (v_uid, v_loan, p_date, case when v_res = 'won' then 'CR' else 'DR' end, v_amt, v_desc,
            case when v_acc.is_pool then v_acc.id end);
    v_others := v_others + case when v_res = 'won' then v_amt else -v_amt end;
    v_out := v_out || jsonb_build_object('loan_id', v_loan, 'counterparty', v_name, 'result', v_res, 'amount', v_amt);
  end loop;

  update public.accounts set balance = p_new_balance where id = p_account_id;

  insert into public.balance_updates
    (user_id, account_id, update_date, old_balance, new_balance, change, others_share, own_share, splits, note, kind)
  values (v_uid, p_account_id, p_date, v_acc.balance, p_new_balance, p_new_balance - v_acc.balance,
          v_others, (p_new_balance - v_acc.balance) - v_others, v_out, nullif(btrim(p_note), ''), 'result')
  returning id into v_id;
  return v_id;
end $$;

-- 7. Pay-in / pay-out
create or replace function public.pool_movement(
  p_account_id uuid, p_kind text, p_loan_id uuid, p_counterparty text,
  p_amount numeric, p_date date, p_bank_account_id uuid default null, p_note text default null
) returns uuid
language plpgsql security invoker set search_path = public as $$
declare
  v_uid uuid := auth.uid(); v_acc public.accounts%rowtype; v_bank public.accounts%rowtype;
  v_loan uuid := p_loan_id; v_name text; v_id uuid; v_new numeric; v_desc text;
begin
  if v_uid is null then raise exception 'Not signed in.'; end if;
  if p_kind not in ('pay_in','pay_out') then raise exception 'Kind must be pay_in or pay_out.'; end if;
  if p_amount is null or p_amount <= 0 then raise exception 'Amount must be more than ₹0.'; end if;
  if p_date is null then raise exception 'Date is required.'; end if;

  select * into v_acc from public.accounts where id = p_account_id and user_id = v_uid for update;
  if not found or not v_acc.is_pool then raise exception 'Stake pool account not found.'; end if;

  if v_loan is null then
    v_name := btrim(coalesce(p_counterparty, ''));
    if v_name = '' then raise exception 'Pick a person or type a new name.'; end if;
    insert into public.loans (user_id, type, counterparty, balance, opening_balance, opening_type, opening_date)
    values (v_uid, 'debtor', v_name, 0, 0, 'debtor', p_date) returning id into v_loan;
  else
    select counterparty into v_name from public.loans where id = v_loan and user_id = v_uid;
    if not found then raise exception 'Person not found in Debtors & Creditors.'; end if;
  end if;

  v_desc := case when p_kind = 'pay_in' then 'Stake pay-in to ' else 'Stake pay-out from ' end
            || v_acc.name || coalesce(' — ' || nullif(btrim(p_note), ''), '');

  if p_kind = 'pay_in' then
    -- they paid you and you deposited it: net bank effect nil, Stake up, you hold their money (CR)
    insert into public.loan_entries (user_id, loan_id, entry_date, side, amount, description, pool_account_id)
    values (v_uid, v_loan, p_date, 'CR', p_amount, v_desc, v_acc.id);
    v_new := v_acc.balance + p_amount;
    update public.accounts set balance = v_new where id = v_acc.id;
  else
    -- you paid them from your bank; their money stays in Stake (now yours)
    select * into v_bank from public.accounts where id = p_bank_account_id and user_id = v_uid;
    if not found or v_bank.type not in ('bank','cash','credit_card') then
      raise exception 'Pick the bank / cash account you paid from.';
    end if;
    insert into public.loan_entries (user_id, loan_id, entry_date, side, amount, description, account_id, pool_account_id)
    values (v_uid, v_loan, p_date, 'DR', p_amount, v_desc, v_bank.id, v_acc.id);
    v_new := v_acc.balance;
  end if;

  insert into public.balance_updates
    (user_id, account_id, update_date, old_balance, new_balance, change, others_share, own_share, splits, note, kind)
  values (v_uid, v_acc.id, p_date, v_acc.balance, v_new, v_new - v_acc.balance,
          case when p_kind = 'pay_in' then p_amount else -p_amount end, 0,
          jsonb_build_array(jsonb_build_object('loan_id', v_loan, 'counterparty', v_name,
                            'result', p_kind, 'amount', p_amount)),
          nullif(btrim(p_note), ''), p_kind)
  returning id into v_id;
  return v_id;
end $$;

grant execute on function public.pool_movement(uuid, text, uuid, text, numeric, date, uuid, text) to authenticated;
grant execute on function public.apply_balance_update(uuid, numeric, date, jsonb, text) to authenticated;

select name, type, balance, is_pool from public.accounts where type = 'gambling' order by name;
