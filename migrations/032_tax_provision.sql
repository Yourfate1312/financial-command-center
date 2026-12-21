-- =====================================================================
-- Migration 032 — Automatic tax provision on an account (e.g. Stake 5%)
-- =====================================================================
-- Owner rule (21 Dec 2026): "Stake tax provision must ALWAYS equal 5% of the
-- current Stake balance and must be recalculated whenever the balance changes."
--
-- Design (no change to the Net Worth formula):
-- * accounts.tax_provision_pct      — e.g. 5.00 on Stake (NULL/0 = none)
-- * accounts.tax_provision_loan_id  — the creditor line in Debtors & Creditors that
--   holds the provision (e.g. "Stake tax provision"). Created automatically if not
--   linked; or link the one entered at the opening.
-- * A trigger keeps that creditor = round(max(balance,0) × pct / 100, 2) after every
--   balance / % / NW-flag / close change, by posting a single-entry DR/CR loan entry.
--   So Net Worth (accounts + Dr − Cr) and the permanent ledger stay correct with no
--   new maths: the ledger shows the Stake change and the provision change side by side.
-- * During the opening reset the trigger is skipped; fcc_open_books trues up every
--   provision right after the opening (dated the opening date).
--
-- Run from the home PC (owner rule). Safe to re-run.
-- =====================================================================

-- 1. Columns ------------------------------------------------------------
alter table public.accounts add column if not exists tax_provision_pct numeric(5,2);
alter table public.accounts add column if not exists tax_provision_loan_id uuid;
do $$ begin
  alter table public.accounts add constraint accounts_tax_provision_pct_chk
    check (tax_provision_pct is null or (tax_provision_pct >= 0 and tax_provision_pct <= 100));
exception when duplicate_object then null; end $$;
do $$ begin
  alter table public.accounts add constraint accounts_tax_provision_loan_fk
    foreign key (tax_provision_loan_id) references public.loans(id) on delete set null;
exception when duplicate_object then null; end $$;

-- 2. Recalculate one account's provision -------------------------------
create or replace function public.fcc_tax_provision_apply(p_account uuid, p_date date default null)
returns void language plpgsql security definer set search_path = public as $$
declare
  a public.accounts; l public.loans;
  v_target numeric; v_cur numeric; v_diff numeric; v_d date; v_bs date; v_name text;
begin
  select * into a from public.accounts where id = p_account;
  if not found then return; end if;
  if auth.uid() is not null and a.user_id <> auth.uid() then return; end if;   -- only your own accounts
  if coalesce(a.tax_provision_pct, 0) = 0 and a.tax_provision_loan_id is null then return; end if;

  v_target := case when coalesce(a.tax_provision_pct, 0) > 0 and a.include_in_net_worth and a.closed_on is null
                   then round(greatest(a.balance, 0) * a.tax_provision_pct / 100, 2) else 0 end;
  v_bs := public.fcc_books_start(a.user_id);
  v_d  := greatest(coalesce(p_date, nullif(current_setting('fcc.date', true), '')::date, public.fcc_today()),
                   coalesce(v_bs, '-infinity'::date));

  if a.tax_provision_loan_id is null then
    if v_target = 0 then return; end if;
    v_name := a.name || ' tax provision';
    select * into l from public.loans where user_id = a.user_id and lower(counterparty) = lower(v_name);
    if not found then
      insert into public.loans (user_id, counterparty, type, balance, opening_balance, opening_type, opening_date, notes)
      values (a.user_id, v_name, 'creditor', v_target, v_target, 'creditor', v_d,
              'Auto: ' || a.tax_provision_pct || '% of ' || a.name || ' (migration 032)')
      returning * into l;
      update public.accounts set tax_provision_loan_id = l.id where id = a.id;
      return;
    end if;
    -- Linking fires this trigger again, which trues up the linked line; nothing more to do here.
    update public.accounts set tax_provision_loan_id = l.id where id = a.id;
    return;
  else
    select * into l from public.loans where id = a.tax_provision_loan_id;
    if not found then return; end if;
  end if;

  if l.is_closed then return; end if;
  v_cur  := case when l.type = 'debtor' then l.balance else -l.balance end;   -- creditor = negative
  v_diff := (-v_target) - v_cur;
  if v_diff = 0 then return; end if;
  insert into public.loan_entries (user_id, loan_id, entry_date, side, amount, description)
  values (a.user_id, l.id, greatest(v_d, l.opening_date), case when v_diff > 0 then 'DR' else 'CR' end, abs(v_diff),
          case when coalesce(a.tax_provision_pct, 0) = 0 then 'Auto provision released: no tax provision on ' || a.name
               else 'Auto provision: ' || a.tax_provision_pct || '% of ' || a.name || ' ₹' || to_char(greatest(a.balance, 0), 'FM99999999990.00') end);
end $$;
revoke execute on function public.fcc_tax_provision_apply(uuid, date) from public, anon;
grant execute on function public.fcc_tax_provision_apply(uuid, date) to authenticated;   -- needed by fcc_open_books; acts only on the caller's accounts

-- 3. Trigger on accounts ------------------------------------------------
create or replace function public.fcc_tax_provision_trg()
returns trigger language plpgsql security definer set search_path = public as $$
declare l public.loans; v_cur numeric; v_d date;
begin
  if public.fcc_books_reset_active() then return null; end if;
  -- Provision moved to another line: release the old one to ₹0 so it is never counted twice.
  if old.tax_provision_loan_id is not null and old.tax_provision_loan_id is distinct from new.tax_provision_loan_id then
    select * into l from public.loans where id = old.tax_provision_loan_id;
    if found and not l.is_closed then
      v_cur := case when l.type = 'debtor' then l.balance else -l.balance end;
      if v_cur <> 0 then
        v_d := greatest(coalesce(nullif(current_setting('fcc.date', true), '')::date, public.fcc_today()), l.opening_date,
                        coalesce(public.fcc_books_start(new.user_id), '-infinity'::date));
        insert into public.loan_entries (user_id, loan_id, entry_date, side, amount, description)
        values (new.user_id, l.id, v_d, case when v_cur < 0 then 'DR' else 'CR' end, abs(v_cur),
                'Auto provision released: moved to another line for ' || new.name);
      end if;
    end if;
  end if;
  if coalesce(new.tax_provision_pct, 0) = 0 and new.tax_provision_loan_id is null
     and coalesce(old.tax_provision_pct, 0) = 0 then return null; end if;
  perform public.fcc_tax_provision_apply(new.id);
  return null;
end $$;
drop trigger if exists fcc_tax_provision on public.accounts;
create trigger fcc_tax_provision
  after update of balance, tax_provision_pct, tax_provision_loan_id, include_in_net_worth, closed_on
  on public.accounts for each row execute function public.fcc_tax_provision_trg();

-- 4. Opening: true up provisions right after the reset -------------------
create or replace function public.fcc_open_books(p_books_start date, p_lines jsonb, p_note text default null)
returns uuid language plpgsql security invoker set search_path = public as $$
declare v_lines jsonb := coalesce(p_lines, '[]'::jsonb); v_id uuid; r record;
begin
  if p_books_start is null or p_books_start > public.fcc_today() then
    raise exception 'Books start must be today or earlier.';
  end if;
  select v_lines || coalesce(jsonb_agg(jsonb_build_object('entity','pool_position',
           'pool_account_id', account_id, 'id', loan_id, 'value', 0)), '[]'::jsonb)
    into v_lines from public.pool_positions where user_id = auth.uid() and position <> 0;
  v_id := public.apply_opening_reset(p_books_start, v_lines, p_note);
  perform public.fcc_ctx('opening', 'Tax provision at opening', p_books_start);
  for r in select id from public.accounts where user_id = auth.uid() and coalesce(tax_provision_pct, 0) > 0 loop
    perform public.fcc_tax_provision_apply(r.id, p_books_start);
  end loop;
  perform public.fcc_ctx(null);
  return v_id;
end $$;

-- 5. Settings: allow the two new fields ----------------------------------
create or replace function public.fcc_account_settings(p_id uuid, p_patch jsonb)
returns void language plpgsql security invoker set search_path = public as $$
declare a public.accounts;
begin
  select * into a from public.accounts where id = p_id and user_id = auth.uid() for update;
  if not found then raise exception 'Account not found.'; end if;
  if p_patch ? 'link_account_id' and nullif(p_patch->>'link_account_id', '') is not null
     and not exists (select 1 from public.accounts where id = (p_patch->>'link_account_id')::uuid
                     and user_id = auth.uid() and tmpl in ('balance','receivable') and id <> p_id) then
    raise exception 'Linked account must be one of your bank/cash-type accounts.';
  end if;
  if p_patch ? 'tmpl' and p_patch->>'tmpl' = 'fd' and a.type::text <> 'fd' then
    raise exception 'Only FD accounts use the FD template.';
  end if;
  if p_patch ? 'tmpl' and a.type::text = 'fd' and p_patch->>'tmpl' <> 'fd' then
    raise exception 'FD accounts always use the FD template.';
  end if;
  if p_patch ? 'tax_provision_pct' and a.type::text = 'credit_card' and coalesce(nullif(p_patch->>'tax_provision_pct', '')::numeric, 0) <> 0 then
    raise exception 'A tax provision can''t be set on a credit card.';
  end if;
  if p_patch ? 'tax_provision_loan_id' and nullif(p_patch->>'tax_provision_loan_id', '') is not null
     and not exists (select 1 from public.loans where id = (p_patch->>'tax_provision_loan_id')::uuid
                     and user_id = auth.uid() and not is_closed) then
    raise exception 'Provision line must be one of your open Debtors & Creditors.';
  end if;
  perform public.fcc_ctx('settings', case
      when p_patch ? 'include_in_net_worth' and (p_patch->>'include_in_net_worth')::boolean <> a.include_in_net_worth
        then case when (p_patch->>'include_in_net_worth')::boolean then 'Now counted in Net Worth' else 'No longer counted in Net Worth' end
      when p_patch ? 'tax_provision_pct' and coalesce(nullif(p_patch->>'tax_provision_pct', '')::numeric, 0) <> coalesce(a.tax_provision_pct, 0)
        then 'Tax provision set to ' || coalesce(nullif(p_patch->>'tax_provision_pct', ''), '0') || '% of ' || a.name end,
    greatest(public.fcc_today(), coalesce(public.fcc_books_start(auth.uid()), public.fcc_today())));
  update public.accounts set
    name                  = coalesce(nullif(btrim(p_patch->>'name'), ''), name),
    tmpl                  = case when p_patch ? 'tmpl' then p_patch->>'tmpl' else tmpl end,
    entry_style           = case when p_patch ? 'entry_style' then p_patch->>'entry_style' else entry_style end,
    default_note          = case when p_patch ? 'default_note' then nullif(btrim(p_patch->>'default_note'), '') else default_note end,
    link_account_id       = case when p_patch ? 'link_account_id' then nullif(p_patch->>'link_account_id', '')::uuid else link_account_id end,
    remind_days           = case when p_patch ? 'remind_days' then nullif(p_patch->>'remind_days', '')::int else remind_days end,
    sort_order            = case when p_patch ? 'sort_order' then (p_patch->>'sort_order')::int else sort_order end,
    statement_day         = case when p_patch ? 'statement_day' then nullif(p_patch->>'statement_day', '')::smallint else statement_day end,
    due_day               = case when p_patch ? 'due_day' then nullif(p_patch->>'due_day', '')::smallint else due_day end,
    include_in_net_worth  = case when p_patch ? 'include_in_net_worth' then (p_patch->>'include_in_net_worth')::boolean else include_in_net_worth end,
    tax_provision_pct     = case when p_patch ? 'tax_provision_pct' then nullif(nullif(p_patch->>'tax_provision_pct', ''), '0')::numeric else tax_provision_pct end,
    tax_provision_loan_id = case when p_patch ? 'tax_provision_loan_id' then nullif(p_patch->>'tax_provision_loan_id', '')::uuid else tax_provision_loan_id end
   where id = a.id;
  perform public.fcc_ctx(null);
end $$;

grant execute on function public.fcc_open_books(date, jsonb, text) to authenticated;
grant execute on function public.fcc_account_settings(uuid, jsonb) to authenticated;

-- Check: should show the two new columns
select column_name from information_schema.columns
 where table_schema = 'public' and table_name = 'accounts' and column_name like 'tax_provision%' order by 1;
