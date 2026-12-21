-- =====================================================================
-- Migration 033 — Gambling: Snooker / Cards sessions (P&L) + Stake reconciliation
-- =====================================================================
-- Owner (21 Dec 2026):
-- * Snooker and cards: record session-wise P&L (no buy-in / cash-out "capital" style).
--   A session settles either to an account (cash/bank/wallet) or to a person (Dr/Cr).
-- * Stake: record the new Stake balance and the changes in the Stake-related
--   debtors/creditors; FCC updates both and reconciles against the P&L the owner notes:
--      my P&L = (Stake after − Stake before) + Σ change in Stake people (Dr +, Cr −)
--   A difference is shown and must be confirmed explicitly ("unreconciled").
-- Run by Claude via the Management API (owner rule 21 Dec). Safe to re-run.
-- =====================================================================

-- 1. Sessions: cards game, P&L field, settle to an account OR a person -----
alter table public.game_sessions drop constraint if exists game_sessions_game_check;
alter table public.game_sessions add constraint game_sessions_game_check check (game in ('poker','snooker','cards'));
alter table public.game_sessions alter column account_id drop not null;
alter table public.game_sessions add column if not exists loan_id uuid;
alter table public.game_sessions add column if not exists venue text;
alter table public.game_sessions add column if not exists players text;
do $$ begin
  alter table public.game_sessions add constraint game_sessions_loan_owner_fk
    foreign key (loan_id, user_id) references public.loans(id, user_id);
exception when duplicate_object then null; end $$;
do $$ begin
  alter table public.game_sessions add constraint game_sessions_settle_one
    check ((account_id is not null) <> (loan_id is not null));
exception when duplicate_object then null; end $$;

create or replace function public.game_sessions_apply()
returns trigger language plpgsql security invoker set search_path = public as $$
declare r public.game_sessions := coalesce(new, old); a public.accounts; l public.loans; v_amt numeric;
  s_src text := current_setting('fcc.source', true); s_note text := current_setting('fcc.note', true);
  s_date text := current_setting('fcc.date', true); v_label text;
begin
  if tg_op = 'UPDATE' then raise exception 'Sessions cannot be edited. Delete and re-enter.'; end if;
  if tg_op = 'INSERT' then
    if r.session_date > public.fcc_today() then raise exception 'Session date is in the future.'; end if;
    if public.fcc_books_start(r.user_id) is null then raise exception 'Save your opening balances first.'; end if;
  end if;
  v_label := initcap(r.game) || ' session' || coalesce(' @ ' || nullif(btrim(r.venue), ''), '')
             || ': ' || case when r.result >= 0 then 'won ₹' else 'lost ₹' end || abs(r.result)
             || coalesce(' · ' || nullif(btrim(r.players), ''), '') || coalesce(' · ' || nullif(btrim(r.note), ''), '');
  if r.result = 0 then return null; end if;
  v_amt := case when tg_op = 'DELETE' then -r.result else r.result end;
  perform public.fcc_ctx('session', case when tg_op = 'DELETE' then 'Deleted: ' else '' end || v_label, r.session_date);
  if r.account_id is not null then
    select * into a from public.accounts where id = r.account_id and user_id = r.user_id for update;
    if tg_op = 'INSERT' and (a.closed_on is not null or a.tmpl not in ('balance','receivable')) then
      raise exception 'Choose an open bank/cash-type account for the session.';
    end if;
    update public.accounts set balance = balance + v_amt where id = r.account_id;
  else
    select * into l from public.loans where id = r.loan_id and user_id = r.user_id;
    if tg_op = 'INSERT' and l.is_closed then raise exception '% is settled. Reopen first.', l.counterparty; end if;
    -- you won → they owe you more (DR); you lost → you owe them (CR)
    insert into public.loan_entries (user_id, loan_id, entry_date, side, amount, description)
    values (r.user_id, r.loan_id, greatest(r.session_date, l.opening_date), case when v_amt > 0 then 'DR' else 'CR' end, abs(v_amt),
            case when tg_op = 'DELETE' then 'Deleted: ' else '' end || v_label);
  end if;
  perform set_config('fcc.source', coalesce(s_src, ''), true);
  perform set_config('fcc.note', coalesce(s_note, ''), true);
  perform set_config('fcc.date', coalesce(s_date, ''), true);
  return null;
end $$;
drop trigger if exists game_sessions_apply on public.game_sessions;
create trigger game_sessions_apply after insert or update or delete on public.game_sessions
  for each row execute function public.game_sessions_apply();

-- 2. Stake sessions (reconciliation record) --------------------------------
create table if not exists public.stake_sessions (
  id             uuid primary key default gen_random_uuid(),
  user_id        uuid not null default auth.uid() references auth.users(id) on delete cascade,
  session_date   date not null,
  account_id     uuid not null,
  stake_before   numeric(14,2) not null,
  stake_after    numeric(14,2) not null,
  people_change  numeric(14,2) not null,          -- Σ change in Stake people (Dr +, Cr −)
  implied_pnl    numeric(14,2) not null,          -- (after − before) + people_change
  noted_pnl      numeric(14,2),                   -- what the owner noted (null = on hold)
  difference     numeric(14,2),                   -- noted − implied
  status         text not null check (status in ('reconciled','unreconciled','pnl_pending')),
  people         jsonb not null default '[]'::jsonb,  -- [{id, name, before, after}]
  note           text,
  batch          uuid,
  created_at     timestamptz not null default now(),
  constraint stake_sessions_account_owner_fk foreign key (account_id, user_id) references public.accounts(id, user_id)
);
create index if not exists stake_sessions_user_idx on public.stake_sessions (user_id, session_date desc, created_at desc);
alter table public.stake_sessions enable row level security;
drop policy if exists stake_sessions_select on public.stake_sessions;
drop policy if exists stake_sessions_update on public.stake_sessions;
create policy stake_sessions_select on public.stake_sessions for select using (user_id = auth.uid());
create policy stake_sessions_update on public.stake_sessions for update using (user_id = auth.uid());
drop policy if exists stake_sessions_insert on public.stake_sessions;
create policy stake_sessions_insert on public.stake_sessions for insert with check (user_id = auth.uid());
grant select, insert on public.stake_sessions to authenticated;
grant update (noted_pnl, difference, status, note) on public.stake_sessions to authenticated;
drop trigger if exists books_start_guard on public.stake_sessions;
create trigger books_start_guard before insert or update or delete on public.stake_sessions
  for each row execute function public.guard_books_start('session_date');

-- p_people: [{id: <loan uuid>, value: <new figure, + Dr / − Cr>}] or [{name: 'X – Stake', value}] for a new person
create or replace function public.fcc_stake_session(p_date date, p_account uuid, p_new_balance numeric, p_people jsonb,
                                                    p_noted_pnl numeric default null, p_note text default null,
                                                    p_accept_difference boolean default false)
returns uuid language plpgsql security invoker set search_path = public as $$
declare
  v_uid uuid := auth.uid(); a public.accounts; l public.loans; v_line jsonb; v_lines jsonb := '[]'::jsonb;
  v_people jsonb := '[]'::jsonb; v_change numeric := 0; v_old numeric; v_new numeric; v_implied numeric;
  v_diff numeric; v_status text; v_batch uuid; v_id uuid;
begin
  perform public.fcc_need_books(p_date);
  select * into a from public.accounts where id = p_account and user_id = v_uid;
  if not found then raise exception 'Stake account not found.'; end if;
  if p_new_balance is null or p_new_balance < 0 then raise exception 'Enter the new Stake balance (₹0 or more).'; end if;
  if p_new_balance <> a.balance then
    v_lines := v_lines || jsonb_build_object('entity','account','id',a.id,'value',p_new_balance);
  end if;
  for v_line in select value from jsonb_array_elements(coalesce(p_people, '[]'::jsonb)) loop
    v_new := (v_line->>'value')::numeric;
    if v_new is null then continue; end if;
    if v_line ? 'id' and nullif(v_line->>'id', '') is not null then
      select * into l from public.loans where id = (v_line->>'id')::uuid and user_id = v_uid;
      if not found then raise exception 'Person not found.'; end if;
      v_old := case when l.is_closed then 0 when l.type = 'debtor' then l.balance else -l.balance end;
      if v_new <> v_old then
        v_lines := v_lines || jsonb_build_object('entity','loan','id',l.id,'value',v_new);
        v_people := v_people || jsonb_build_object('id',l.id,'name',l.counterparty,'before',v_old,'after',v_new);
        v_change := v_change + (v_new - v_old);
      end if;
    else
      if nullif(btrim(v_line->>'name'), '') is null then raise exception 'New person: name missing.'; end if;
      if v_new = 0 then continue; end if;
      v_lines := v_lines || jsonb_build_object('entity','new_loan','name',btrim(v_line->>'name'),'value',v_new);
      v_people := v_people || jsonb_build_object('name',btrim(v_line->>'name'),'before',0,'after',v_new);
      v_change := v_change + v_new;
    end if;
  end loop;
  if jsonb_array_length(v_lines) = 0 then raise exception 'Nothing changed.'; end if;
  v_implied := (p_new_balance - a.balance) + v_change;
  v_diff := case when p_noted_pnl is null then null else p_noted_pnl - v_implied end;
  v_status := case when p_noted_pnl is null then 'pnl_pending' when v_diff = 0 then 'reconciled' else 'unreconciled' end;
  if v_status = 'unreconciled' and not p_accept_difference then
    raise exception 'Doesn''t reconcile: balances imply P&L ₹% but you noted ₹% (difference ₹%). Check the figures, or save it as unreconciled.', v_implied, p_noted_pnl, v_diff;
  end if;
  v_batch := public.fcc_update(p_date, v_lines,
    coalesce(nullif(btrim(p_note), ''), 'Stake session') || ' · P&L ' ||
    case when p_noted_pnl is null then 'pending' else to_char(p_noted_pnl, 'FMS99999999990.00') end);
  insert into public.stake_sessions (user_id, session_date, account_id, stake_before, stake_after, people_change,
                                     implied_pnl, noted_pnl, difference, status, people, note, batch)
  values (v_uid, p_date, a.id, a.balance, p_new_balance, v_change, v_implied, p_noted_pnl, v_diff, v_status,
          v_people, nullif(btrim(p_note), ''), v_batch)
  returning id into v_id;
  return v_id;
end $$;

-- Fill in / correct the noted P&L later (session stays; balances untouched)
create or replace function public.fcc_stake_session_pnl(p_id uuid, p_noted_pnl numeric, p_accept_difference boolean default false)
returns void language plpgsql security invoker set search_path = public as $$
declare s public.stake_sessions; v_diff numeric;
begin
  select * into s from public.stake_sessions where id = p_id and user_id = auth.uid() for update;
  if not found then raise exception 'Stake session not found.'; end if;
  if p_noted_pnl is null then
    update public.stake_sessions set noted_pnl = null, difference = null, status = 'pnl_pending' where id = s.id; return;
  end if;
  v_diff := p_noted_pnl - s.implied_pnl;
  if v_diff <> 0 and not p_accept_difference then
    raise exception 'Doesn''t reconcile: balances imply P&L ₹% but you noted ₹% (difference ₹%).', s.implied_pnl, p_noted_pnl, v_diff;
  end if;
  update public.stake_sessions set noted_pnl = p_noted_pnl, difference = v_diff,
    status = case when v_diff = 0 then 'reconciled' else 'unreconciled' end where id = s.id;
end $$;

grant execute on function public.fcc_stake_session(date, uuid, numeric, jsonb, numeric, text, boolean) to authenticated;
grant execute on function public.fcc_stake_session_pnl(uuid, numeric, boolean) to authenticated;

-- Check
select 'game_sessions cols' k, string_agg(column_name, ', ' order by column_name) v from information_schema.columns
 where table_schema='public' and table_name='game_sessions' and column_name in ('loan_id','venue','players')
union all select 'stake_sessions', count(*)::text from public.stake_sessions;
