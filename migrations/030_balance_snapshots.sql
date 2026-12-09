-- =====================================================================
-- FCC Migration 030 — Update Balances + Net Worth History
-- Re-runnable. Needs Migration 029 (Books Start).
--
-- 1. net_worth_snapshots: one row per save (date, Net Worth, breakdown,
--    every account / card / person at that moment, and what changed).
-- 2. apply_balance_snapshot(): type the actual figures, everything is
--    applied in ONE transaction and a snapshot is stored:
--      bank / cash / FD / trading / crypto / gambling -> balance set
--      Stake (pool)  -> apply_balance_update (whole change = your share)
--      credit card   -> statement dated that day (non-EMI + EMI)
--      person (D&C)  -> single-entry ledger line for the difference
-- 3. take_net_worth_snapshot(): snapshot without changes (opening, manual).
-- 4. profiles.simple_mode: Net-Worth-only menu (default on).
-- =====================================================================

-- 1. Snapshots ----------------------------------------------------------
create table if not exists public.net_worth_snapshots (
  id              uuid primary key default gen_random_uuid(),
  user_id         uuid not null default auth.uid() references auth.users(id) on delete cascade,
  as_of           date not null,
  net_worth       numeric(14,2) not null,
  accounts_total  numeric(14,2) not null,   -- accounts in NW, cards as −(non-EMI + EMI)
  debtors         numeric(14,2) not null,
  creditors       numeric(14,2) not null,
  investments     numeric(14,2) not null default 0,
  emi_outstanding numeric(14,2) not null default 0,
  liquidity       numeric(14,2),
  lines           jsonb not null default '[]'::jsonb,
  changes         jsonb not null default '[]'::jsonb,
  source          text not null default 'update' check (source in ('update', 'opening', 'manual')),
  note            text,
  created_at      timestamptz not null default now()
);
create index if not exists net_worth_snapshots_user_date_idx on public.net_worth_snapshots (user_id, as_of, created_at);
alter table public.net_worth_snapshots enable row level security;
drop policy if exists "nws_select" on public.net_worth_snapshots;
create policy "nws_select" on public.net_worth_snapshots for select using (user_id = auth.uid());
drop policy if exists "nws_insert" on public.net_worth_snapshots;
create policy "nws_insert" on public.net_worth_snapshots for insert with check (user_id = auth.uid());
drop policy if exists "nws_delete" on public.net_worth_snapshots;
create policy "nws_delete" on public.net_worth_snapshots for delete using (user_id = auth.uid());
grant select, insert, delete on public.net_worth_snapshots to authenticated;

-- 4. Simple mode --------------------------------------------------------
alter table public.profiles add column if not exists simple_mode boolean not null default true;

-- 3. Snapshot of the current position -----------------------------------
create or replace function public.take_net_worth_snapshot(
  p_as_of date, p_source text default 'manual', p_investments numeric default 0,
  p_emi_outstanding numeric default 0, p_note text default null, p_changes jsonb default '[]'::jsonb
) returns uuid
language plpgsql security invoker set search_path = public as $$
declare
  v_uid uuid := auth.uid(); v_acc numeric; v_deb numeric; v_cred numeric; v_liq numeric; v_lines jsonb; v_id uuid;
begin
  if v_uid is null then raise exception 'Not signed in.'; end if;
  if p_as_of is null then raise exception 'Date is required.'; end if;
  if p_source not in ('update', 'opening', 'manual') then raise exception 'Unknown snapshot source.'; end if;

  select coalesce(sum(case when type = 'credit_card' then -(balance + emi_liability) else balance end), 0)
    into v_acc from public.accounts where user_id = v_uid and include_in_net_worth;
  select coalesce(sum(balance) filter (where type = 'debtor'), 0), coalesce(sum(balance) filter (where type = 'creditor'), 0)
    into v_deb, v_cred from public.loans where user_id = v_uid and not is_closed;
  select coalesce(sum(balance), 0) into v_liq from public.accounts where user_id = v_uid and type in ('bank', 'cash');

  v_lines := coalesce((select jsonb_agg(jsonb_build_object(
                 'kind', case when type = 'credit_card' then 'card' else 'account' end, 'id', id, 'label', name,
                 'type', type, 'balance', balance, 'emi', case when type = 'credit_card' then emi_liability end,
                 'in_nw', include_in_net_worth) order by name)
               from public.accounts where user_id = v_uid), '[]'::jsonb)
          || coalesce((select jsonb_agg(jsonb_build_object('kind', 'loan', 'id', id, 'label', counterparty,
                 'type', type, 'balance', balance) order by counterparty)
               from public.loans where user_id = v_uid and not is_closed and balance <> 0), '[]'::jsonb);

  insert into public.net_worth_snapshots
    (user_id, as_of, net_worth, accounts_total, debtors, creditors, investments, emi_outstanding, liquidity, lines, changes, source, note)
  values (v_uid, p_as_of, v_acc + v_deb - v_cred + coalesce(p_investments, 0) - coalesce(p_emi_outstanding, 0),
          v_acc, v_deb, v_cred, coalesce(p_investments, 0), coalesce(p_emi_outstanding, 0), v_liq, v_lines,
          coalesce(p_changes, '[]'::jsonb), p_source, nullif(btrim(p_note), ''))
  returning id into v_id;
  return v_id;
end $$;

-- 2. Update Balances: all changes + snapshot in one transaction ---------
create or replace function public.apply_balance_snapshot(
  p_date date, p_lines jsonb, p_investments numeric default 0, p_emi_outstanding numeric default 0, p_note text default null
) returns uuid
language plpgsql security invoker set search_path = public as $$
declare
  v_uid uuid := auth.uid(); v_bs date; v_today date := (now() at time zone 'Asia/Kolkata')::date;
  v_line jsonb; v_acc public.accounts%rowtype; v_loan public.loans%rowtype;
  v_val numeric; v_extra numeric; v_net numeric; v_diff numeric; v_desc text;
  v_changes jsonb := '[]'::jsonb;
begin
  if v_uid is null then raise exception 'Not signed in.'; end if;
  v_bs := public.fcc_books_start(v_uid);
  if v_bs is null then raise exception 'Save the opening balances first (Settings → Books Start / Opening Balances).'; end if;
  if p_date is null or p_date < v_bs then raise exception 'Date must be on or after books start (%).', v_bs; end if;
  if p_date > v_today then raise exception 'Date can''t be in the future.'; end if;
  v_desc := coalesce(nullif(btrim(p_note), ''), 'Balance update');

  for v_line in select e.value from jsonb_array_elements(coalesce(p_lines, '[]'::jsonb)) e loop
    v_val := (v_line->>'value')::numeric;
    if v_val is null then raise exception 'Every changed box needs a number.'; end if;

    if v_line->>'entity' = 'account' then
      select * into v_acc from public.accounts where id = (v_line->>'id')::uuid and user_id = v_uid for update;
      if not found then raise exception 'Account not found.'; end if;
      if v_acc.type = 'credit_card' then raise exception '% is a card: use the card boxes.', v_acc.name; end if;
      if v_val <> v_acc.balance then
        if v_acc.is_pool then
          perform public.apply_balance_update(v_acc.id, v_val, p_date, '[]'::jsonb, v_desc);
        else
          update public.accounts set balance = v_val where id = v_acc.id;
        end if;
        v_changes := v_changes || jsonb_build_object('kind', 'account', 'label', v_acc.name, 'old', v_acc.balance, 'new', v_val);
      end if;

    elsif v_line->>'entity' = 'card' then
      v_extra := coalesce((v_line->>'extra')::numeric, 0);
      select * into v_acc from public.accounts where id = (v_line->>'id')::uuid and user_id = v_uid for update;
      if not found or v_acc.type <> 'credit_card' then raise exception 'Card not found.'; end if;
      if v_val < 0 or v_extra < 0 then raise exception '%: card figures must be ₹0 or more.', v_acc.name; end if;
      if v_val <> v_acc.balance or v_extra <> v_acc.emi_liability then
        if exists (select 1 from public.cc_statements where account_id = v_acc.id and statement_date > p_date) then
          raise exception '%: a statement dated after % already exists. Use that date or later.', v_acc.name, p_date;
        end if;
        delete from public.cc_statements where account_id = v_acc.id and statement_date = p_date;
        insert into public.cc_statements (user_id, account_id, statement_date, non_emi_balance, emi_liability, note)
        values (v_uid, v_acc.id, p_date, v_val, v_extra, v_desc);
        v_changes := v_changes || jsonb_build_object('kind', 'card', 'label', v_acc.name,
                       'old', v_acc.balance, 'new', v_val, 'old_emi', v_acc.emi_liability, 'new_emi', v_extra);
      end if;

    elsif v_line->>'entity' = 'loan' then
      select * into v_loan from public.loans where id = (v_line->>'id')::uuid and user_id = v_uid for update;
      if not found then raise exception 'Person not found in Debtors & Creditors.'; end if;
      v_net := case when v_loan.type = 'debtor' then v_loan.balance else -v_loan.balance end;
      v_diff := v_val - v_net;
      if v_diff <> 0 then
        if v_loan.is_closed then raise exception '% is settled. Reopen them first.', v_loan.counterparty; end if;
        if p_date < v_loan.opening_date then
          raise exception '%: date can''t be before their opening date (%).', v_loan.counterparty, v_loan.opening_date;
        end if;
        insert into public.loan_entries (user_id, loan_id, entry_date, side, amount, description)
        values (v_uid, v_loan.id, p_date, case when v_diff > 0 then 'DR' else 'CR' end, abs(v_diff), v_desc);
        v_changes := v_changes || jsonb_build_object('kind', 'loan', 'label', v_loan.counterparty, 'old', v_net, 'new', v_val);
      end if;

    else
      raise exception 'Unknown line type %.', v_line->>'entity';
    end if;
  end loop;

  if jsonb_array_length(v_changes) = 0 then raise exception 'Nothing changed — type at least one new figure.'; end if;
  return public.take_net_worth_snapshot(p_date, 'update', p_investments, p_emi_outstanding, p_note, v_changes);
end $$;

grant execute on function public.take_net_worth_snapshot(date, text, numeric, numeric, text, jsonb) to authenticated;
grant execute on function public.apply_balance_snapshot(date, jsonb, numeric, numeric, text) to authenticated;

-- Check: should list the new table and functions
select 'net_worth_snapshots' as object, count(*)::text as rows from public.net_worth_snapshots
union all select 'simple_mode column', count(*)::text from information_schema.columns
  where table_schema = 'public' and table_name = 'profiles' and column_name = 'simple_mode';
