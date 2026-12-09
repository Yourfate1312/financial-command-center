-- Migration 031 — Simple FCC: balance ledger, account templates, FD accrual, sessions
-- Run AFTER 029 and 030. Re-runnable.
--
-- * balance_ledger: one row for EVERY change to an account / card / person balance,
--   written automatically by triggers (no screen can skip it). Read-only for the user.
-- * accounts: update template per account (balance / fd / card / cost / receivable),
--   entry style, default note, linked account, reminder, order, closed date, FD terms.
-- * FD: interest accrues straight-line per day from start to maturity; close (matured /
--   broken) with expected vs received (difference = penal interest), TDS (asset), payout
--   to bank and/or renewal into a new FD.
-- * game_sessions: poker / snooker sessions (put in, took out) posted to an account.
-- * Net Worth = accounts counted in Net Worth (cards −(balance + EMI)) + open D&C (Dr − Cr)
--   = fcc_reset_nw(). Investment lots and the EMI engine are no longer part of it.

alter type public.account_type add value if not exists 'receivable';

-- 1. Account settings ------------------------------------------------------
do $$
begin
  if not exists (select 1 from information_schema.columns
                  where table_schema = 'public' and table_name = 'accounts' and column_name = 'tmpl') then
    alter table public.accounts add column tmpl text;
    update public.accounts set tmpl = case type::text
        when 'credit_card' then 'card' when 'fd' then 'fd'
        when 'trading' then 'cost' when 'crypto' then 'cost' else 'balance' end;
    -- At-cost investment accounts now count in Net Worth (one-time, first run only)
    update public.accounts set include_in_net_worth = true where tmpl = 'cost';
  end if;
end $$;

alter table public.accounts add column if not exists entry_style text not null default 'balance';
alter table public.accounts add column if not exists default_note text;
alter table public.accounts add column if not exists link_account_id uuid references public.accounts(id) on delete set null;
alter table public.accounts add column if not exists remind_days integer;
alter table public.accounts add column if not exists sort_order integer not null default 0;
alter table public.accounts add column if not exists closed_on date;
alter table public.accounts add column if not exists maturity_date date;
alter table public.accounts add column if not exists maturity_amount numeric(14,2);
alter table public.accounts add column if not exists fd_principal numeric(14,2);
alter table public.accounts add column if not exists fd_start date;

do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'accounts_tmpl_chk') then
    alter table public.accounts add constraint accounts_tmpl_chk
      check (tmpl in ('balance','fd','card','cost','receivable'));
  end if;
  if not exists (select 1 from pg_constraint where conname = 'accounts_entry_style_chk') then
    alter table public.accounts add constraint accounts_entry_style_chk check (entry_style in ('balance','change'));
  end if;
  if not exists (select 1 from pg_constraint where conname = 'accounts_remind_days_chk') then
    alter table public.accounts add constraint accounts_remind_days_chk check (remind_days is null or remind_days between 1 and 366);
  end if;
  if not exists (select 1 from pg_constraint where conname = 'accounts_fd_terms_chk') then
    alter table public.accounts add constraint accounts_fd_terms_chk check (
      fd_principal is null or (fd_principal > 0 and fd_start is not null and maturity_date is not null
        and maturity_date > fd_start and maturity_amount is not null and maturity_amount >= fd_principal));
  end if;
end $$;

create or replace function public.accounts_default_tmpl()
returns trigger language plpgsql set search_path = public as $$
begin
  if new.tmpl is null then
    new.tmpl := case new.type::text when 'credit_card' then 'card' when 'fd' then 'fd'
                  when 'trading' then 'cost' when 'crypto' then 'cost' when 'receivable' then 'receivable'
                  else 'balance' end;
  end if;
  if new.tmpl = 'card' and new.type::text <> 'credit_card' then
    raise exception 'The card template is only for credit cards.';
  end if;
  if new.type::text = 'credit_card' and new.tmpl <> 'card' then
    raise exception 'Credit cards always use the card template.';
  end if;
  return new;
end $$;
drop trigger if exists accounts_default_tmpl on public.accounts;
create trigger accounts_default_tmpl before insert or update of tmpl, type on public.accounts
  for each row execute function public.accounts_default_tmpl();

-- 2. Helpers ---------------------------------------------------------------
create or replace function public.fcc_today()
returns date language sql stable as $$ select (now() at time zone 'Asia/Kolkata')::date $$;

create or replace function public.fcc_ctx(p_source text, p_note text default null, p_date date default null)
returns void language plpgsql as $$
begin
  perform set_config('fcc.source', coalesce(p_source, ''), true);
  perform set_config('fcc.note', coalesce(nullif(btrim(p_note), ''), ''), true);
  perform set_config('fcc.date', coalesce(p_date::text, ''), true);
end $$;

create or replace function public.fcc_need_books(p_date date)
returns date language plpgsql stable set search_path = public as $$
declare v_bs date := public.fcc_books_start(auth.uid());
begin
  if auth.uid() is null then raise exception 'Not signed in.'; end if;
  if v_bs is null then raise exception 'Save your opening balances first (Settings → Opening).'; end if;
  if p_date is null then raise exception 'Date is required.'; end if;
  if p_date < v_bs then raise exception 'Date % is before books start (%).', p_date, v_bs; end if;
  if p_date > public.fcc_today() then raise exception 'Date % is in the future.', p_date; end if;
  return v_bs;
end $$;

-- 3. The ledger ------------------------------------------------------------
create table if not exists public.balance_ledger (
  id          bigserial primary key,
  user_id     uuid not null references auth.users(id) on delete cascade,
  as_of       date not null,
  entity      text not null check (entity in ('account','card','loan')),
  entity_id   uuid not null,
  label       text not null,
  old_value   numeric(14,2),          -- account: balance · card: amount owed (non-EMI) · person: + Dr / − Cr
  new_value   numeric(14,2),
  old_extra   numeric(14,2),          -- card EMI outstanding
  new_extra   numeric(14,2),
  change      numeric(14,2) not null, -- effect on Net Worth
  nw_after    numeric(14,2) not null,
  source      text not null,
  note        text,
  batch       uuid,
  created_at  timestamptz not null default now()
);
create index if not exists balance_ledger_user_idx on public.balance_ledger (user_id, as_of desc, id desc);
create index if not exists balance_ledger_entity_idx on public.balance_ledger (entity_id, id desc);
alter table public.balance_ledger enable row level security;
drop policy if exists balance_ledger_select on public.balance_ledger;
create policy balance_ledger_select on public.balance_ledger for select using (user_id = auth.uid());
revoke insert, update, delete on public.balance_ledger from anon, authenticated;
grant select on public.balance_ledger to authenticated;

create or replace function public.balance_ledger_fixed()
returns trigger language plpgsql as $$
begin raise exception 'The ledger is a permanent record. Correct a figure with a new update.'; end $$;
drop trigger if exists balance_ledger_fixed on public.balance_ledger;
create trigger balance_ledger_fixed before update or delete on public.balance_ledger
  for each row execute function public.balance_ledger_fixed();

create or replace function public.fcc_ledger_put(p_uid uuid, p_entity text, p_id uuid, p_label text,
  p_old numeric, p_new numeric, p_old_x numeric, p_new_x numeric, p_change numeric)
returns void language plpgsql security definer set search_path = public as $$
begin
  insert into public.balance_ledger (user_id, as_of, entity, entity_id, label, old_value, new_value,
         old_extra, new_extra, change, nw_after, source, note, batch)
  values (p_uid,
          coalesce(nullif(current_setting('fcc.date', true), '')::date, public.fcc_today()),
          p_entity, p_id, p_label, p_old, p_new, p_old_x, p_new_x, p_change,
          public.fcc_reset_nw(p_uid),
          coalesce(nullif(current_setting('fcc.source', true), ''), 'direct'),
          nullif(current_setting('fcc.note', true), ''),
          nullif(current_setting('fcc.batch', true), '')::uuid);
end $$;
revoke execute on function public.fcc_ledger_put(uuid, text, uuid, text, numeric, numeric, numeric, numeric, numeric) from public, anon, authenticated;

create or replace function public.fcc_ledger_accounts()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  o_val numeric := 0; n_val numeric := 0; o_x numeric := 0; n_x numeric := 0;
  o_eff numeric := 0; n_eff numeric := 0; r public.accounts;
begin
  if coalesce(current_setting('fcc.ledger', true), '') = 'off' or public.fcc_books_reset_active() then
    return null;
  end if;
  r := coalesce(new, old);
  if tg_op <> 'INSERT' then
    o_val := old.balance; o_x := coalesce(old.emi_liability, 0);
    o_eff := case when not old.include_in_net_worth then 0
                  when old.type::text = 'credit_card' then -(old.balance + coalesce(old.emi_liability, 0))
                  else old.balance end;
  end if;
  if tg_op <> 'DELETE' then
    n_val := new.balance; n_x := coalesce(new.emi_liability, 0);
    n_eff := case when not new.include_in_net_worth then 0
                  when new.type::text = 'credit_card' then -(new.balance + coalesce(new.emi_liability, 0))
                  else new.balance end;
  end if;
  if tg_op = 'UPDATE' and o_val = n_val and o_x = n_x and o_eff = n_eff then return null; end if;
  if tg_op = 'DELETE' and o_val = 0 and o_x = 0 then return null; end if;
  perform public.fcc_ledger_put(r.user_id,
    case when r.type::text = 'credit_card' then 'card' else 'account' end, r.id, r.name,
    case when tg_op = 'INSERT' then null else o_val end, case when tg_op = 'DELETE' then null else n_val end,
    case when r.type::text = 'credit_card' and tg_op <> 'INSERT' then o_x end,
    case when r.type::text = 'credit_card' and tg_op <> 'DELETE' then n_x end,
    n_eff - o_eff);
  return null;
end $$;
drop trigger if exists fcc_ledger_accounts on public.accounts;
create trigger fcc_ledger_accounts after insert or update or delete on public.accounts
  for each row execute function public.fcc_ledger_accounts();

create or replace function public.fcc_ledger_loans()
returns trigger language plpgsql security definer set search_path = public as $$
declare o_val numeric := 0; n_val numeric := 0; r public.loans;
begin
  if coalesce(current_setting('fcc.ledger', true), '') = 'off' or public.fcc_books_reset_active() then
    return null;
  end if;
  r := coalesce(new, old);
  if tg_op <> 'INSERT' then
    o_val := case when old.is_closed then 0 when old.type = 'debtor' then old.balance else -old.balance end;
  end if;
  if tg_op <> 'DELETE' then
    n_val := case when new.is_closed then 0 when new.type = 'debtor' then new.balance else -new.balance end;
  end if;
  if o_val = n_val and not (tg_op = 'INSERT') then return null; end if;
  if tg_op = 'INSERT' and n_val = 0 then return null; end if;
  perform public.fcc_ledger_put(r.user_id, 'loan', r.id, r.counterparty,
    case when tg_op = 'INSERT' then null else o_val end, case when tg_op = 'DELETE' then null else n_val end,
    null, null, n_val - o_val);
  return null;
end $$;
drop trigger if exists fcc_ledger_loans on public.loans;
create trigger fcc_ledger_loans after insert or update or delete on public.loans
  for each row execute function public.fcc_ledger_loans();

-- Opening: one ledger row per account / card / person from the opening audit
create or replace function public.fcc_ledger_opening()
returns trigger language plpgsql security definer set search_path = public as $$
declare a public.accounts; v_bs date; v_in boolean;
begin
  if new.entity not in ('account','card','loan') then return null; end if;
  select books_start into v_bs from public.opening_resets where id = new.reset_id;
  if new.entity = 'loan' then
    if new.new_value = 0 and new.old_value = 0 then return null; end if;
    v_in := true;
  else
    select * into a from public.accounts where id = new.entity_id;
    v_in := coalesce(a.include_in_net_worth, true);
  end if;
  insert into public.balance_ledger (user_id, as_of, entity, entity_id, label, old_value, new_value,
         old_extra, new_extra, change, nw_after, source, note)
  values (new.user_id, v_bs, new.entity, new.entity_id, new.label,
          case when new.entity = 'card' then -new.old_value else new.old_value end,
          case when new.entity = 'card' then -new.new_value else new.new_value end,
          new.old_extra, new.new_extra,
          case when not v_in then 0
               when new.entity = 'card' then (new.new_value - coalesce(new.new_extra, 0)) - (new.old_value - coalesce(new.old_extra, 0))
               else new.new_value - new.old_value end,
          public.fcc_reset_nw(new.user_id), 'opening',
          case when new.changed then 'Opening balance (changed)' else 'Opening balance' end);
  return null;
end $$;
drop trigger if exists fcc_ledger_opening on public.opening_reset_lines;
create trigger fcc_ledger_opening after insert on public.opening_reset_lines
  for each row execute function public.fcc_ledger_opening();

-- 4. Opening (Stake = balance only: other people's Stake shares are not tracked) ----
create or replace function public.fcc_open_books(p_books_start date, p_lines jsonb, p_note text default null)
returns uuid language plpgsql security invoker set search_path = public as $$
declare v_lines jsonb := coalesce(p_lines, '[]'::jsonb);
begin
  if p_books_start is null or p_books_start > public.fcc_today() then
    raise exception 'Books start must be today or earlier.';
  end if;
  select v_lines || coalesce(jsonb_agg(jsonb_build_object('entity','pool_position',
           'pool_account_id', account_id, 'id', loan_id, 'value', 0)), '[]'::jsonb)
    into v_lines from public.pool_positions where user_id = auth.uid() and position <> 0;
  return public.apply_opening_reset(p_books_start, v_lines, p_note);
end $$;

-- 5. Update Balances --------------------------------------------------------
-- p_lines: [{entity:'account', id, value, note?}                       new balance
--           {entity:'cost', id, added?, withdrawn?, link?, note?}        at-cost account
--           {entity:'card', id, date?, value, extra, note?}             statement
--           {entity:'loan', id, value, note?}                           + Dr / − Cr
--           {entity:'new_loan', name, value, note?}]
create or replace function public.fcc_update(p_date date, p_lines jsonb, p_note text default null)
returns uuid language plpgsql security invoker set search_path = public as $$
declare
  v_uid uuid := auth.uid(); v_batch uuid := gen_random_uuid();
  v_line jsonb; v_note text; v_d date; a public.accounts; k public.accounts; l public.loans;
  v_val numeric; v_x numeric; v_add numeric; v_wd numeric; v_link uuid; v_old numeric; v_diff numeric; v_n int;
begin
  perform public.fcc_need_books(p_date);
  if jsonb_typeof(coalesce(p_lines, 'null'::jsonb)) <> 'array' then raise exception 'No lines.'; end if;
  perform set_config('fcc.batch', v_batch::text, true);

  for v_line in select value from jsonb_array_elements(p_lines) loop
    v_note := coalesce(nullif(btrim(v_line->>'note'), ''), p_note);
    v_d := coalesce((v_line->>'date')::date, p_date);
    perform public.fcc_ctx('update', v_note, v_d);

    if v_line->>'entity' in ('account','cost','card') then
      select * into a from public.accounts where id = (v_line->>'id')::uuid and user_id = v_uid for update;
      if not found then raise exception 'Account not found.'; end if;
      if a.closed_on is not null then raise exception '% is closed.', a.name; end if;
    end if;

    if v_line->>'entity' = 'account' then
      if a.tmpl not in ('balance','receivable') then
        raise exception '% uses the % template — not a plain balance.', a.name, a.tmpl;
      end if;
      v_val := (v_line->>'value')::numeric;
      if v_val is null then raise exception '%: figure missing.', a.name; end if;
      if v_val <> a.balance then update public.accounts set balance = v_val where id = a.id; end if;

    elsif v_line->>'entity' = 'cost' then
      if a.tmpl <> 'cost' then raise exception '% is not an at-cost account.', a.name; end if;
      v_add := coalesce((v_line->>'added')::numeric, 0); v_wd := coalesce((v_line->>'withdrawn')::numeric, 0);
      if v_add < 0 or v_wd < 0 then raise exception '%: amounts must be ₹0 or more.', a.name; end if;
      v_diff := v_add - v_wd;
      v_link := nullif(v_line->>'link', '')::uuid;
      if v_diff <> 0 then
        if v_link is not null then
          select * into k from public.accounts where id = v_link and user_id = v_uid for update;
          if not found or k.closed_on is not null or k.tmpl not in ('balance','receivable') then
            raise exception '%: the from/to account must be an open bank/cash-type account.', a.name;
          end if;
          perform public.fcc_ctx('update', coalesce(v_note,
            case when v_diff > 0 then 'Added to ' || a.name else 'Withdrawn from ' || a.name end), v_d);
          update public.accounts set balance = balance + case when id = a.id then v_diff else -v_diff end
           where id in (a.id, k.id);
        else
          update public.accounts set balance = balance + v_diff where id = a.id;
        end if;
      end if;

    elsif v_line->>'entity' = 'card' then
      if a.tmpl <> 'card' then raise exception '% is not a credit card.', a.name; end if;
      v_val := (v_line->>'value')::numeric; v_x := coalesce((v_line->>'extra')::numeric, 0);
      if v_val is null or v_val < 0 or v_x < 0 then raise exception '%: card figures must be ₹0 or more.', a.name; end if;
      if v_d < public.fcc_books_start(v_uid) or v_d > public.fcc_today() then
        raise exception '%: statement date % is outside books start … today.', a.name, v_d;
      end if;
      if exists (select 1 from public.cc_statements where account_id = a.id and statement_date > v_d) then
        raise exception '%: a later statement already exists. Use a date on/after it.', a.name;
      end if;
      delete from public.cc_statements where account_id = a.id and statement_date = v_d;
      insert into public.cc_statements (user_id, account_id, statement_date, non_emi_balance, emi_liability, note)
      values (v_uid, a.id, v_d, v_val, v_x, coalesce(v_note, 'Balance update'));

    elsif v_line->>'entity' = 'loan' then
      select * into l from public.loans where id = (v_line->>'id')::uuid and user_id = v_uid for update;
      if not found then raise exception 'Person not found.'; end if;
      if l.is_closed then raise exception '% is settled. Reopen first.', l.counterparty; end if;
      if v_d < l.opening_date then raise exception '%: date is before their opening (%).', l.counterparty, l.opening_date; end if;
      v_val := (v_line->>'value')::numeric;
      if v_val is null then raise exception '%: figure missing.', l.counterparty; end if;
      v_old := case when l.type = 'debtor' then l.balance else -l.balance end;
      v_diff := v_val - v_old;
      if v_diff <> 0 then
        insert into public.loan_entries (user_id, loan_id, entry_date, side, amount, description)
        values (v_uid, l.id, v_d, case when v_diff > 0 then 'DR' else 'CR' end, abs(v_diff),
                coalesce(v_note, 'Balance update'));
      end if;

    elsif v_line->>'entity' = 'new_loan' then
      v_val := (v_line->>'value')::numeric;
      if nullif(btrim(v_line->>'name'), '') is null then raise exception 'New person: name missing.'; end if;
      if v_val is null or v_val = 0 then raise exception '%: enter an amount (Dr or Cr).', v_line->>'name'; end if;
      if exists (select 1 from public.loans where user_id = v_uid and lower(counterparty) = lower(btrim(v_line->>'name'))) then
        raise exception '% already exists.', btrim(v_line->>'name');
      end if;
      perform public.fcc_ctx('update', coalesce(v_note, 'New person'), v_d);
      insert into public.loans (user_id, counterparty, type, balance, opening_balance, opening_type, opening_date)
      values (v_uid, btrim(v_line->>'name'),
              case when v_val > 0 then 'debtor' else 'creditor' end::public.loan_type, abs(v_val), abs(v_val),
              case when v_val > 0 then 'debtor' else 'creditor' end::public.loan_type, v_d);
    else
      raise exception 'Unknown line type: %', v_line->>'entity';
    end if;
  end loop;

  select count(*) into v_n from public.balance_ledger where batch = v_batch;
  if v_n = 0 then raise exception 'Nothing changed.'; end if;
  perform public.fcc_ctx(null);
  perform set_config('fcc.batch', '', true);
  return v_batch;
end $$;

-- 6. Fixed deposits -----------------------------------------------------------
create or replace function public.fcc_fd_value(p_principal numeric, p_start date, p_mdate date, p_mamount numeric, p_on date)
returns numeric language sql immutable as $$
  select round(p_principal + (p_mamount - p_principal)
         * greatest(0, least(p_on, p_mdate) - p_start)::numeric / (p_mdate - p_start), 2)
$$;

-- Brings every open FD with terms up to p_on (default today IST). One ledger row per FD per run.
create or replace function public.fcc_fd_accrue(p_on date default null)
returns integer language plpgsql security invoker set search_path = public as $$
declare v_on date := coalesce(p_on, public.fcc_today()); a public.accounts; v_val numeric; v_n int := 0;
begin
  if auth.uid() is null or public.fcc_books_start(auth.uid()) is null then return 0; end if;
  for a in select * from public.accounts
            where user_id = auth.uid() and tmpl = 'fd' and closed_on is null and fd_principal is not null
            for update loop
    v_val := public.fcc_fd_value(a.fd_principal, a.fd_start, a.maturity_date, a.maturity_amount, v_on);
    if v_val <> a.balance then
      perform public.fcc_ctx('accrual', format('Interest accrued to %s (₹%s/day)', to_char(least(v_on, a.maturity_date), 'DD Mon YYYY'),
        round((a.maturity_amount - a.fd_principal) / (a.maturity_date - a.fd_start), 2)), v_on);
      update public.accounts set balance = v_val where id = a.id;
      v_n := v_n + 1;
    end if;
  end loop;
  perform public.fcc_ctx(null);
  return v_n;
end $$;

create or replace function public.fcc_fd_terms(p_id uuid, p_principal numeric, p_start date,
  p_maturity_date date, p_maturity_amount numeric)
returns numeric language plpgsql security invoker set search_path = public as $$
declare a public.accounts; v_val numeric; v_today date := public.fcc_today();
begin
  perform public.fcc_need_books(v_today);
  select * into a from public.accounts where id = p_id and user_id = auth.uid() for update;
  if not found or a.tmpl <> 'fd' then raise exception 'FD not found.'; end if;
  if a.closed_on is not null then raise exception '% is closed.', a.name; end if;
  if p_principal is null or p_principal <= 0 then raise exception 'Principal must be more than ₹0.'; end if;
  if p_start is null or p_start > v_today then raise exception 'Start date must be today or earlier.'; end if;
  if p_maturity_date is null or p_maturity_date <= p_start then raise exception 'Maturity date must be after the start date.'; end if;
  if p_maturity_amount is null or p_maturity_amount < p_principal then raise exception 'Maturity amount must be at least the principal.'; end if;
  update public.accounts set fd_principal = p_principal, fd_start = p_start,
         maturity_date = p_maturity_date, maturity_amount = p_maturity_amount where id = a.id;
  v_val := public.fcc_fd_value(p_principal, p_start, p_maturity_date, p_maturity_amount, v_today);
  if v_val <> a.balance then
    perform public.fcc_ctx('fd_terms', format('FD terms: ₹%s from %s to %s, maturity ₹%s — value to date',
      p_principal, to_char(p_start, 'DD Mon YYYY'), to_char(p_maturity_date, 'DD Mon YYYY'), p_maturity_amount), v_today);
    update public.accounts set balance = v_val where id = a.id;
  end if;
  perform public.fcc_ctx(null);
  return v_val;
end $$;

create or replace function public.fcc_fd_new(p_name text, p_principal numeric, p_start date,
  p_maturity_date date, p_maturity_amount numeric, p_from uuid default null, p_note text default null)
returns uuid language plpgsql security invoker set search_path = public as $$
declare v_id uuid; k public.accounts; v_today date := public.fcc_today();
begin
  perform public.fcc_need_books(v_today);
  if nullif(btrim(p_name), '') is null then raise exception 'FD name is required.'; end if;
  if p_principal is null or p_principal <= 0 then raise exception 'Principal must be more than ₹0.'; end if;
  if p_start is null or p_start > v_today then raise exception 'Start date must be today or earlier.'; end if;
  if p_maturity_date is null or p_maturity_date <= p_start then raise exception 'Maturity date must be after the start date.'; end if;
  if p_maturity_amount is null or p_maturity_amount < p_principal then raise exception 'Maturity amount must be at least the principal.'; end if;
  if p_from is not null then
    select * into k from public.accounts where id = p_from and user_id = auth.uid() for update;
    if not found or k.closed_on is not null or k.tmpl not in ('balance','receivable') then
      raise exception 'Pay-from account must be an open bank/cash-type account.';
    end if;
  end if;
  perform set_config('fcc.ledger', 'off', true);
  insert into public.accounts (user_id, name, type, tmpl, balance, include_in_net_worth,
         fd_principal, fd_start, maturity_date, maturity_amount)
  values (auth.uid(), btrim(p_name), 'fd', 'fd', 0, true, p_principal, p_start, p_maturity_date, p_maturity_amount)
  returning id into v_id;
  perform set_config('fcc.ledger', '', true);
  perform public.fcc_ctx('fd_new', coalesce(nullif(btrim(p_note), ''), 'New FD' ||
    case when p_from is not null then ' from ' || k.name else '' end), v_today);
  update public.accounts set balance = case when id = v_id then p_principal else balance - p_principal end
   where id = v_id or id = p_from;
  perform public.fcc_fd_accrue(v_today);
  return v_id;
end $$;

-- Close an FD. p_kind 'matured' | 'broken'.
--   p_expected : what should have been received (default: maturity amount / value to date)
--   p_received : what the bank actually paid, before TDS (default = expected). expected − received = penal interest
--   p_tds      : TDS deducted (goes to the TDS Receivable asset)
--   p_to_account / p_to_amount : paid out to a bank account
--   remainder (received − TDS − paid out) is renewed into a new FD: p_renew_name, p_renew_maturity_date, p_renew_maturity_amount
create or replace function public.fcc_fd_close(p_id uuid, p_date date, p_kind text,
  p_expected numeric default null, p_received numeric default null, p_tds numeric default 0,
  p_to_account uuid default null, p_to_amount numeric default null,
  p_renew_name text default null, p_renew_maturity_date date default null, p_renew_maturity_amount numeric default null,
  p_note text default null)
returns uuid language plpgsql security invoker set search_path = public as $$
declare
  a public.accounts; k public.accounts; v_tds_id uuid; v_new uuid;
  v_val numeric; v_exp numeric; v_rec numeric; v_tds numeric := coalesce(p_tds, 0); v_net numeric;
  v_to numeric; v_renew numeric; v_desc text;
begin
  perform public.fcc_need_books(p_date);
  if p_kind not in ('matured','broken') then raise exception 'Choose matured or broken.'; end if;
  select * into a from public.accounts where id = p_id and user_id = auth.uid() for update;
  if not found or a.tmpl <> 'fd' then raise exception 'FD not found.'; end if;
  if a.closed_on is not null then raise exception '% is already closed.', a.name; end if;
  if a.fd_start is not null and p_date < a.fd_start then raise exception 'Close date is before the FD start.'; end if;

  -- a. value to the close date
  v_val := case when a.fd_principal is null then a.balance
                else public.fcc_fd_value(a.fd_principal, a.fd_start, a.maturity_date, a.maturity_amount, p_date) end;
  if v_val <> a.balance then
    perform public.fcc_ctx('fd_close', 'Interest accrued to ' || to_char(p_date, 'DD Mon YYYY'), p_date);
    update public.accounts set balance = v_val where id = a.id;
  end if;
  -- b. what should have been received
  v_exp := coalesce(p_expected, case when p_kind = 'matured' then coalesce(a.maturity_amount, v_val) else v_val end);
  if v_exp < 0 then raise exception 'Expected amount must be ₹0 or more.'; end if;
  if v_exp <> v_val then
    perform public.fcc_ctx('fd_close', 'Amount that should have been received (bank figure)', p_date);
    update public.accounts set balance = v_exp where id = a.id;
  end if;
  -- c. actually received → penal interest
  v_rec := coalesce(p_received, v_exp);
  if v_rec < 0 then raise exception 'Received amount must be ₹0 or more.'; end if;
  if v_rec <> v_exp then
    perform public.fcc_ctx('fd_close', case when v_rec < v_exp
      then (case when p_kind = 'broken' then 'Penal interest — premature closure' else 'Shortfall vs maturity amount' end)
      else 'Extra interest received' end, p_date);
    update public.accounts set balance = v_rec where id = a.id;
  end if;
  -- d. split: TDS / bank / renewal
  if v_tds < 0 or v_tds > v_rec then raise exception 'TDS must be between ₹0 and the amount received.'; end if;
  v_net := v_rec - v_tds;
  v_to := case when p_to_account is null then 0 else coalesce(p_to_amount, v_net) end;
  if v_to < 0 or v_to > v_net then raise exception 'Amount to bank must be between ₹0 and ₹% (received − TDS).', v_net; end if;
  v_renew := v_net - v_to;
  if v_renew > 0 and nullif(btrim(p_renew_name), '') is null then
    raise exception '₹% is not allocated. Pay it to a bank account or renew it into a new FD.', v_renew;
  end if;
  if v_renew = 0 and nullif(btrim(p_renew_name), '') is not null then
    raise exception 'Nothing left to renew after TDS and the bank payout.';
  end if;
  if p_to_account is not null then
    select * into k from public.accounts where id = p_to_account and user_id = auth.uid() for update;
    if not found or k.closed_on is not null or k.tmpl not in ('balance','receivable') then
      raise exception 'Pay-to account must be an open bank/cash-type account.';
    end if;
  end if;
  if v_tds > 0 then
    select id into v_tds_id from public.accounts
     where user_id = auth.uid() and tmpl = 'receivable' and closed_on is null order by created_at limit 1;
    if v_tds_id is null then
      perform set_config('fcc.ledger', 'off', true);
      insert into public.accounts (user_id, name, type, tmpl, balance, include_in_net_worth)
      values (auth.uid(), 'TDS Receivable', 'receivable', 'receivable', 0, true) returning id into v_tds_id;
      perform set_config('fcc.ledger', '', true);
    end if;
  end if;
  if v_renew > 0 then
    if p_renew_maturity_date is null or p_renew_maturity_date <= p_date then raise exception 'New FD: maturity date must be after %.', p_date; end if;
    if p_renew_maturity_amount is null or p_renew_maturity_amount < v_renew then raise exception 'New FD: maturity amount must be at least ₹%.', v_renew; end if;
    perform set_config('fcc.ledger', 'off', true);
    insert into public.accounts (user_id, name, type, tmpl, balance, include_in_net_worth,
           fd_principal, fd_start, maturity_date, maturity_amount)
    values (auth.uid(), btrim(p_renew_name), 'fd', 'fd', 0, true, v_renew, p_date, p_renew_maturity_date, p_renew_maturity_amount)
    returning id into v_new;
    perform set_config('fcc.ledger', '', true);
  end if;
  v_desc := a.name || (case when p_kind = 'matured' then ' matured' else ' broken early' end) || ': received ₹' || v_rec
    || case when v_tds > 0 then ' · TDS ₹' || v_tds else '' end
    || case when v_to > 0 then ' · ₹' || v_to || ' to ' || k.name else '' end
    || case when v_renew > 0 then ' · ₹' || v_renew || ' renewed as ' || btrim(p_renew_name) else '' end
    || coalesce(' · ' || nullif(btrim(p_note), ''), '');
  perform public.fcc_ctx('fd_close', v_desc, p_date);
  update public.accounts set
    balance = case when id = a.id then 0
                   when id = v_tds_id then balance + v_tds
                   when id = p_to_account then balance + v_to
                   when id = v_new then v_renew else balance end,
    closed_on = case when id = a.id then p_date else closed_on end
   where id in (a.id, v_tds_id, p_to_account, v_new);
  perform public.fcc_ctx(null);
  return v_new;
end $$;

-- 7. Accounts: add / settings / close -------------------------------------------
create or replace function public.fcc_account_add(p_name text, p_type text, p_tmpl text default null,
  p_value numeric default 0, p_extra numeric default 0, p_in_nw boolean default true, p_note text default null)
returns uuid language plpgsql security invoker set search_path = public as $$
declare v_id uuid;
begin
  if auth.uid() is null then raise exception 'Not signed in.'; end if;
  if nullif(btrim(p_name), '') is null then raise exception 'Name is required.'; end if;
  if p_type = 'fd' then raise exception 'Use New FD for fixed deposits.'; end if;
  if p_type = 'credit_card' and (coalesce(p_value, 0) < 0 or coalesce(p_extra, 0) < 0) then
    raise exception 'Card figures must be ₹0 or more.';
  end if;
  perform public.fcc_ctx('added', coalesce(nullif(btrim(p_note), ''), 'Account added'),
    greatest(public.fcc_today(), coalesce(public.fcc_books_start(auth.uid()), public.fcc_today())));
  insert into public.accounts (user_id, name, type, tmpl, balance, emi_liability, include_in_net_worth)
  values (auth.uid(), btrim(p_name), p_type::public.account_type, p_tmpl, coalesce(p_value, 0),
          case when p_type = 'credit_card' then coalesce(p_extra, 0) else 0 end, coalesce(p_in_nw, true))
  returning id into v_id;
  perform public.fcc_ctx(null);
  return v_id;
end $$;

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
  perform public.fcc_ctx('settings', case when p_patch ? 'include_in_net_worth'
      and (p_patch->>'include_in_net_worth')::boolean <> a.include_in_net_worth
    then case when (p_patch->>'include_in_net_worth')::boolean then 'Now counted in Net Worth' else 'No longer counted in Net Worth' end end,
    greatest(public.fcc_today(), coalesce(public.fcc_books_start(auth.uid()), public.fcc_today())));
  update public.accounts set
    name                 = coalesce(nullif(btrim(p_patch->>'name'), ''), name),
    tmpl                 = case when p_patch ? 'tmpl' then p_patch->>'tmpl' else tmpl end,
    entry_style          = case when p_patch ? 'entry_style' then p_patch->>'entry_style' else entry_style end,
    default_note         = case when p_patch ? 'default_note' then nullif(btrim(p_patch->>'default_note'), '') else default_note end,
    link_account_id      = case when p_patch ? 'link_account_id' then nullif(p_patch->>'link_account_id', '')::uuid else link_account_id end,
    remind_days          = case when p_patch ? 'remind_days' then nullif(p_patch->>'remind_days', '')::int else remind_days end,
    sort_order           = case when p_patch ? 'sort_order' then (p_patch->>'sort_order')::int else sort_order end,
    statement_day        = case when p_patch ? 'statement_day' then nullif(p_patch->>'statement_day', '')::smallint else statement_day end,
    due_day              = case when p_patch ? 'due_day' then nullif(p_patch->>'due_day', '')::smallint else due_day end,
    include_in_net_worth = case when p_patch ? 'include_in_net_worth' then (p_patch->>'include_in_net_worth')::boolean else include_in_net_worth end
   where id = a.id;
  perform public.fcc_ctx(null);
end $$;

create or replace function public.fcc_account_close(p_id uuid)
returns void language plpgsql security invoker set search_path = public as $$
declare a public.accounts;
begin
  select * into a from public.accounts where id = p_id and user_id = auth.uid() for update;
  if not found then raise exception 'Account not found.'; end if;
  if a.closed_on is not null then raise exception '% is already closed.', a.name; end if;
  if a.balance <> 0 or coalesce(a.emi_liability, 0) <> 0 then
    raise exception '% still has a balance. Bring it to ₹0 with an update first.', a.name;
  end if;
  update public.accounts set closed_on = public.fcc_today() where id = a.id;
end $$;

-- 8. Poker / snooker sessions ---------------------------------------------------
create table if not exists public.game_sessions (
  id           uuid primary key default gen_random_uuid(),
  user_id      uuid not null default auth.uid() references auth.users(id) on delete cascade,
  session_date date not null,
  game         text not null check (game in ('poker','snooker')),
  put_in       numeric(14,2) not null check (put_in >= 0),
  took_out     numeric(14,2) not null check (took_out >= 0),
  result       numeric(14,2) generated always as (took_out - put_in) stored,
  account_id   uuid not null,
  note         text,
  created_at   timestamptz not null default now(),
  constraint game_sessions_account_owner_fk foreign key (account_id, user_id)
    references public.accounts(id, user_id),
  constraint game_sessions_not_empty check (put_in > 0 or took_out > 0)
);
create index if not exists game_sessions_user_idx on public.game_sessions (user_id, session_date desc);
alter table public.game_sessions enable row level security;
drop policy if exists game_sessions_select on public.game_sessions;
drop policy if exists game_sessions_insert on public.game_sessions;
drop policy if exists game_sessions_delete on public.game_sessions;
create policy game_sessions_select on public.game_sessions for select using (user_id = auth.uid());
create policy game_sessions_insert on public.game_sessions for insert with check (user_id = auth.uid());
create policy game_sessions_delete on public.game_sessions for delete using (user_id = auth.uid());
grant select, insert, delete on public.game_sessions to authenticated;

create or replace function public.game_sessions_apply()
returns trigger language plpgsql security invoker set search_path = public as $$
declare r public.game_sessions := coalesce(new, old); a public.accounts;
  s_src text := current_setting('fcc.source', true); s_note text := current_setting('fcc.note', true);
  s_date text := current_setting('fcc.date', true);
begin
  if tg_op = 'UPDATE' then raise exception 'Sessions cannot be edited. Delete and re-enter.'; end if;
  select * into a from public.accounts where id = r.account_id and user_id = r.user_id for update;
  if tg_op = 'INSERT' then
    if r.session_date > public.fcc_today() then raise exception 'Session date is in the future.'; end if;
    if public.fcc_books_start(r.user_id) is null then raise exception 'Save your opening balances first.'; end if;
    if a.closed_on is not null or a.tmpl not in ('balance','receivable') then
      raise exception 'Choose an open bank/cash-type account for the session.';
    end if;
  end if;
  if r.result <> 0 then
    perform public.fcc_ctx('session',
      case when tg_op = 'DELETE' then 'Deleted: ' else '' end
      || initcap(r.game) || ' session: in ₹' || r.put_in || ', out ₹' || r.took_out
      || coalesce(' · ' || nullif(btrim(r.note), ''), ''), r.session_date);
    update public.accounts set balance = balance + case when tg_op = 'DELETE' then -r.result else r.result end
     where id = r.account_id;
    perform set_config('fcc.source', coalesce(s_src, ''), true);
    perform set_config('fcc.note', coalesce(s_note, ''), true);
    perform set_config('fcc.date', coalesce(s_date, ''), true);
  end if;
  return null;
end $$;
drop trigger if exists game_sessions_apply on public.game_sessions;
create trigger game_sessions_apply after insert or update or delete on public.game_sessions
  for each row execute function public.game_sessions_apply();
drop trigger if exists books_start_guard on public.game_sessions;
create trigger books_start_guard before insert or update or delete on public.game_sessions
  for each row execute function public.guard_books_start('session_date');

-- 9. Grants -----------------------------------------------------------------------
grant execute on function public.fcc_today() to authenticated;
grant execute on function public.fcc_open_books(date, jsonb, text) to authenticated;
grant execute on function public.fcc_update(date, jsonb, text) to authenticated;
grant execute on function public.fcc_fd_value(numeric, date, date, numeric, date) to authenticated;
grant execute on function public.fcc_fd_accrue(date) to authenticated;
grant execute on function public.fcc_fd_terms(uuid, numeric, date, date, numeric) to authenticated;
grant execute on function public.fcc_fd_new(text, numeric, date, date, numeric, uuid, text) to authenticated;
grant execute on function public.fcc_fd_close(uuid, date, text, numeric, numeric, numeric, uuid, numeric, text, date, numeric, text) to authenticated;
grant execute on function public.fcc_account_add(text, text, text, numeric, numeric, boolean, text) to authenticated;
grant execute on function public.fcc_account_settings(uuid, jsonb) to authenticated;
grant execute on function public.fcc_account_close(uuid) to authenticated;

-- Check: should list 2 tables and the new columns
select 'balance_ledger' as object, count(*) as rows from public.balance_ledger
union all select 'game_sessions', count(*) from public.game_sessions
union all select 'accounts with template', count(*) from public.accounts where tmpl is not null;
