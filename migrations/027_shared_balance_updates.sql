-- =====================================================================
-- FCC Migration 027 — Shared-account balance updates (e.g. Stake)
-- Safe to re-run. Changes NO existing balance.
--
-- The account shows its TOTAL balance (everyone's money). Each person's
-- win/loss on it is posted to their Debtors & Creditors ledger as a
-- single entry (no bank movement):
--   person LOST  → DR (they owe you)     → Net Worth +amount
--   person WON   → CR (you owe them)     → Net Worth −amount
-- Your own share = total change − others' share.
-- One function call does it all atomically (all-or-nothing).
-- =====================================================================

create table if not exists public.balance_updates (
  id           uuid primary key default gen_random_uuid(),
  user_id      uuid not null references auth.users(id) on delete cascade,
  account_id   uuid not null,
  update_date  date not null default current_date,
  old_balance  numeric(14,2) not null,
  new_balance  numeric(14,2) not null,
  change       numeric(14,2) not null,
  others_share numeric(14,2) not null,   -- signed: + = others won (balance up for them)
  own_share    numeric(14,2) not null,   -- signed: your P&L on this update
  splits       jsonb not null default '[]'::jsonb,
  note         text,
  created_at   timestamptz not null default now(),
  constraint balance_updates_account_owner_fk
    foreign key (account_id, user_id) references public.accounts(id, user_id) on delete cascade,
  constraint balance_updates_math check (change = new_balance - old_balance
                                         and own_share = change - others_share)
);
create index if not exists balance_updates_account_idx
  on public.balance_updates (account_id, update_date desc, created_at desc);

alter table public.balance_updates enable row level security;
drop policy if exists "balance_updates_select" on public.balance_updates;
drop policy if exists "balance_updates_insert" on public.balance_updates;
create policy "balance_updates_select" on public.balance_updates for select using (user_id = auth.uid());
create policy "balance_updates_insert" on public.balance_updates for insert with check (user_id = auth.uid());
-- No UPDATE / DELETE: history is a record. Corrections = a new update.

-- p_splits: [{"loan_id": "<uuid>" | null, "counterparty": "New name" | null,
--             "result": "won" | "lost", "amount": 1234.50}]
create or replace function public.apply_balance_update(
  p_account_id  uuid,
  p_new_balance numeric,
  p_date        date,
  p_splits      jsonb default '[]'::jsonb,
  p_note        text  default null
) returns uuid
language plpgsql security invoker set search_path = public as $$
declare
  v_uid    uuid := auth.uid();
  v_acc    public.accounts%rowtype;
  v_split  jsonb;
  v_loan   uuid;
  v_amt    numeric;
  v_res    text;
  v_name   text;
  v_others numeric := 0;
  v_out    jsonb := '[]'::jsonb;
  v_id     uuid;
  v_desc   text;
begin
  if v_uid is null then raise exception 'Not signed in.'; end if;
  if p_new_balance is null or p_new_balance < 0 then raise exception 'New balance must be ₹0 or more.'; end if;
  if p_date is null then raise exception 'Date is required.'; end if;

  select * into v_acc from public.accounts
   where id = p_account_id and user_id = v_uid for update;
  if not found then raise exception 'Account not found.'; end if;
  if v_acc.type = 'credit_card' then
    raise exception 'Use Credit Cards → Update From Statement for cards.';
  end if;

  for v_split in select * from jsonb_array_elements(coalesce(p_splits, '[]'::jsonb)) loop
    v_amt := (v_split->>'amount')::numeric;
    v_res := v_split->>'result';
    if v_amt is null or v_amt <= 0 then raise exception 'Each person''s amount must be more than ₹0.'; end if;
    if v_res not in ('won','lost') then raise exception 'Result must be won or lost.'; end if;

    v_loan := nullif(v_split->>'loan_id', '')::uuid;
    if v_loan is null then
      v_name := btrim(coalesce(v_split->>'counterparty', ''));
      if v_name = '' then raise exception 'Pick a person or type a new name.'; end if;
      insert into public.loans (user_id, type, counterparty, balance, opening_balance, opening_type, opening_date)
      values (v_uid, 'debtor', v_name, 0, 0, 'debtor', p_date)
      returning id into v_loan;
    else
      select counterparty into v_name from public.loans where id = v_loan and user_id = v_uid;
      if not found then raise exception 'Person not found in Debtors & Creditors.'; end if;
    end if;

    v_desc := 'Stake ' || case when v_res = 'won' then 'win' else 'loss' end
              || ' on ' || v_acc.name || coalesce(' — ' || nullif(btrim(p_note), ''), '');
    insert into public.loan_entries (user_id, loan_id, entry_date, side, amount, description)
    values (v_uid, v_loan, p_date, case when v_res = 'won' then 'CR' else 'DR' end, v_amt, v_desc);

    v_others := v_others + case when v_res = 'won' then v_amt else -v_amt end;
    v_out := v_out || jsonb_build_object('loan_id', v_loan, 'counterparty', v_name, 'result', v_res, 'amount', v_amt);
  end loop;

  update public.accounts set balance = p_new_balance where id = p_account_id;

  insert into public.balance_updates
    (user_id, account_id, update_date, old_balance, new_balance, change, others_share, own_share, splits, note)
  values
    (v_uid, p_account_id, p_date, v_acc.balance, p_new_balance, p_new_balance - v_acc.balance,
     v_others, (p_new_balance - v_acc.balance) - v_others, v_out, nullif(btrim(p_note), ''))
  returning id into v_id;

  return v_id;
end $$;

grant execute on function public.apply_balance_update(uuid, numeric, date, jsonb, text) to authenticated;

-- Stake: realtime label
update public.accounts set update_frequency = 'realtime'
 where name ilike '%stake%' and type <> 'credit_card';

select name, type, balance, update_frequency from public.accounts where name ilike '%stake%';
