-- =====================================================================
-- FCC Migration 029 — Books Start (go-live 10 Dec 2026)
-- Safe to re-run. Running it changes NO balance and NO visible data:
-- everything stays as today until the user saves the opening reset.
--
-- Design: FCC_BOOKS_START_ARCHITECTURE.md
--   * profiles.books_start (NULL = not live yet)
--   * apply_opening_reset(): one call sets every account / card / person /
--     Stake position to its opening figure (untouched = carried forward),
--     rebases every person's opening to books_start, asserts Net Worth,
--     and writes an audit log. undo_opening_reset() reverses it while the
--     new period is still empty.
--   * After go-live: records dated before books_start are locked (DB guard),
--     excluded from D&C balances and Stake positions, and hidden by the app.
-- =====================================================================

-- 1. Settings + audit tables ------------------------------------------------
alter table public.profiles add column if not exists books_start date;
alter table public.pool_openings add column if not exists as_of date;

create table if not exists public.opening_resets (
  id               uuid primary key default gen_random_uuid(),
  user_id          uuid not null references auth.users(id) on delete cascade,
  books_start      date not null,
  net_worth_before numeric(14,2) not null,   -- accounts + Debtors & Creditors component
  net_worth_after  numeric(14,2) not null,
  undo_state       jsonb not null default '{}'::jsonb,
  note             text,
  created_at       timestamptz not null default now(),
  undone_at        timestamptz
);

create table if not exists public.opening_reset_lines (
  id              uuid primary key default gen_random_uuid(),
  reset_id        uuid not null references public.opening_resets(id) on delete cascade,
  user_id         uuid not null references auth.users(id) on delete cascade,
  entity          text not null check (entity in ('account','card','loan','pool_position')),
  entity_id       uuid not null,               -- accounts.id or loans.id
  pool_account_id uuid,
  label           text not null,
  old_value       numeric(14,2) not null,      -- signed: + asset / − liability (cards: −non-EMI)
  new_value       numeric(14,2) not null,
  old_extra       numeric(14,2),               -- cards: EMI liability
  new_extra       numeric(14,2),
  old_state       jsonb,                       -- loans: previous opening fields
  changed         boolean not null
);
create index if not exists opening_reset_lines_reset_idx on public.opening_reset_lines (reset_id);

alter table public.opening_resets enable row level security;
alter table public.opening_reset_lines enable row level security;
drop policy if exists "opening_resets_select" on public.opening_resets;
drop policy if exists "opening_resets_insert" on public.opening_resets;
drop policy if exists "opening_resets_update" on public.opening_resets;
drop policy if exists "opening_reset_lines_select" on public.opening_reset_lines;
drop policy if exists "opening_reset_lines_insert" on public.opening_reset_lines;
create policy "opening_resets_select" on public.opening_resets for select using (user_id = auth.uid());
create policy "opening_resets_insert" on public.opening_resets for insert with check (user_id = auth.uid());
create policy "opening_resets_update" on public.opening_resets for update using (user_id = auth.uid()) with check (user_id = auth.uid());
create policy "opening_reset_lines_select" on public.opening_reset_lines for select using (user_id = auth.uid());
create policy "opening_reset_lines_insert" on public.opening_reset_lines for insert with check (user_id = auth.uid());

-- helper: is the reset function running in this transaction?
create or replace function public.fcc_books_reset_active()
returns boolean language sql stable as $$
  select coalesce(current_setting('fcc.books_reset', true), 'off') = 'on'
$$;

create or replace function public.fcc_books_start(p_uid uuid)
returns date language sql stable set search_path = public as $$
  select books_start from public.profiles where id = p_uid
$$;

-- 2. D&C: only entries on/after the opening date count -----------------------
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
    -- (M029) entries dated before the opening date are allowed: they are history
    -- already inside the opening figure and are excluded below.
  end if;

  v_net := case when new.opening_type = 'debtor' then new.opening_balance
                else -new.opening_balance end
         + coalesce((select sum(case when e.side = 'DR' then e.amount else -e.amount end)
                       from public.loan_entries e
                      where e.loan_id = new.id and e.entry_date >= new.opening_date), 0);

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

create or replace view public.loan_ledger with (security_invoker = true) as
with r as (
  select e.*, l.counterparty, a.name as account_name,
         case when l.opening_type = 'debtor' then l.opening_balance else -l.opening_balance end
         + sum(case when e.side = 'DR' then e.amount else -e.amount end) over (
             partition by e.loan_id order by e.entry_date, e.created_at, e.id
             rows between unbounded preceding and current row) as running_net
    from public.loan_entries e
    join public.loans l on l.id = e.loan_id
    left join public.accounts a on a.id = e.account_id
   where e.entry_date >= l.opening_date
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

-- 3. Stake positions: only entries on/after books_start count ----------------
create or replace view public.pool_positions with (security_invoker = true) as
with tagged as (
  select e.user_id, e.pool_account_id as account_id, e.loan_id,
         sum(case when e.side = 'CR' then e.amount else -e.amount end) as moved
    from public.loan_entries e
    left join public.profiles p on p.id = e.user_id
   where e.pool_account_id is not null
     and (p.books_start is null or e.entry_date >= p.books_start)
   group by 1, 2, 3
), keys as (
  select user_id, account_id, loan_id from tagged
  union select user_id, account_id, loan_id from public.pool_openings
)
select k.user_id, k.account_id, k.loan_id, l.counterparty,
       coalesce(o.amount, 0) as opening, coalesce(t.moved, 0) as moved,
       coalesce(o.amount, 0) + coalesce(t.moved, 0) as position
  from keys k
  join public.loans l on l.id = k.loan_id
  left join public.pool_openings o on o.account_id = k.account_id and o.loan_id = k.loan_id
  left join tagged t on t.account_id = k.account_id and t.loan_id = k.loan_id;

-- 4. Closed-period guard ----------------------------------------------------
-- tg_argv[0] = the row's date column. Direct writes only: nested writes made by
-- FCC's own triggers (linked loan transactions, FK cascades) are covered by the
-- guard on the parent row.
create or replace function public.guard_books_start()
returns trigger language plpgsql set search_path = public as $$
declare
  v_col text := tg_argv[0];
  v_uid uuid;
  v_bs  date;
  v_d   date;
begin
  if public.fcc_books_reset_active() or pg_trigger_depth() > 1 then
    return coalesce(new, old);
  end if;
  v_uid := coalesce((to_jsonb(new)->>'user_id')::uuid, (to_jsonb(old)->>'user_id')::uuid);
  v_bs  := public.fcc_books_start(v_uid);
  if v_bs is null then return coalesce(new, old); end if;

  if tg_op <> 'INSERT' then
    v_d := (to_jsonb(old)->>v_col)::date;
    if v_d < v_bs then
      raise exception 'This record is dated % — before books start (%). It is locked.', v_d, v_bs;
    end if;
  end if;
  if tg_op <> 'DELETE' then
    v_d := (to_jsonb(new)->>v_col)::date;
    if v_d < v_bs then
      raise exception 'Date % is before books start (%). Use % or later.', v_d, v_bs, v_bs;
    end if;
  end if;
  return coalesce(new, old);
end $$;

do $$
declare r record;
begin
  for r in select * from (values
      ('transactions','txn_date'), ('loan_entries','entry_date'), ('cc_statements','statement_date'),
      ('balance_updates','update_date'), ('bets','bet_date'), ('trades','sell_date'),
      ('crypto_trades','sell_date'), ('investment_lots','purchase_date'), ('investment_sales','sale_date'),
      ('account_reconciliations','reconciliation_date')) as t(tbl, col)
  loop
    if to_regclass('public.' || r.tbl) is not null then
      execute format('drop trigger if exists books_start_guard on public.%I', r.tbl);
      execute format('create trigger books_start_guard before insert or update or delete on public.%I
                      for each row execute function public.guard_books_start(%L)', r.tbl, r.col);
    end if;
  end loop;
end $$;

-- People: the books-start opening is locked; deleting a person whose history
-- includes pre-books entries would cascade into locked records.
create or replace function public.guard_books_start_loans()
returns trigger language plpgsql set search_path = public as $$
declare v_bs date; v_reset_at timestamptz;
begin
  if public.fcc_books_reset_active() then return coalesce(new, old); end if;
  v_bs := public.fcc_books_start(coalesce(new.user_id, old.user_id));
  if v_bs is null then return coalesce(new, old); end if;

  if tg_op = 'INSERT' then
    if new.opening_date < v_bs then
      raise exception 'Opening date % is before books start (%).', new.opening_date, v_bs;
    end if;
  elsif tg_op = 'UPDATE' then
    if (new.opening_balance, new.opening_type, new.opening_date)
       is distinct from (old.opening_balance, old.opening_type, old.opening_date) then
      select max(created_at) into v_reset_at from public.opening_resets
       where user_id = old.user_id and undone_at is null;
      if old.created_at <= v_reset_at then
        raise exception 'The opening as on % is locked. Post a DR/CR entry instead.', v_bs;
      end if;
      if new.opening_date < v_bs then
        raise exception 'Opening date % is before books start (%).', new.opening_date, v_bs;
      end if;
    end if;
  else
    if exists (select 1 from public.loan_entries e where e.loan_id = old.id and e.entry_date < v_bs) then
      raise exception '% has records before books start (%). Settle the balance instead of deleting.', old.counterparty, v_bs;
    end if;
  end if;
  return coalesce(new, old);
end $$;
drop trigger if exists books_start_guard on public.loans;
create trigger books_start_guard before insert or update or delete on public.loans
  for each row execute function public.guard_books_start_loans();

-- Accounts: deleting one would cascade-delete locked transactions
create or replace function public.guard_books_start_accounts()
returns trigger language plpgsql set search_path = public as $$
declare v_bs date;
begin
  if public.fcc_books_reset_active() then return old; end if;
  v_bs := public.fcc_books_start(old.user_id);
  if v_bs is not null and exists (
       select 1 from public.transactions t
        where (t.account_id = old.id or t.to_account_id = old.id) and t.txn_date < v_bs) then
    raise exception '% has transactions before books start (%) and cannot be deleted.', old.name, v_bs;
  end if;
  return old;
end $$;
drop trigger if exists books_start_guard on public.accounts;
create trigger books_start_guard before delete on public.accounts
  for each row execute function public.guard_books_start_accounts();

-- Books start itself and the Stake opening allocation change only through the reset
create or replace function public.guard_books_start_fixed()
returns trigger language plpgsql set search_path = public as $$
begin
  if public.fcc_books_reset_active() or pg_trigger_depth() > 1 then return coalesce(new, old); end if;
  if tg_table_name = 'profiles' then
    if new.books_start is distinct from old.books_start then
      raise exception 'Books start is set only by the opening reset (Settings → Books Start).';
    end if;
  elsif tg_table_name = 'opening_resets' then
    raise exception 'Opening resets are a permanent record.';
  elsif public.fcc_books_start(coalesce(new.user_id, old.user_id)) is not null then
    raise exception 'The Stake opening allocation is fixed at books start. Use Win / Loss, Pay-in or Pay-out.';
  end if;
  return coalesce(new, old);
end $$;
drop trigger if exists books_start_fixed on public.profiles;
create trigger books_start_fixed before update on public.profiles
  for each row execute function public.guard_books_start_fixed();
drop trigger if exists books_start_fixed on public.pool_openings;
create trigger books_start_fixed before insert or update or delete on public.pool_openings
  for each row execute function public.guard_books_start_fixed();
drop trigger if exists books_start_fixed on public.opening_resets;
create trigger books_start_fixed before update on public.opening_resets
  for each row execute function public.guard_books_start_fixed();

-- 5. Net Worth component touched by the reset (accounts + D&C) --------------
create or replace function public.fcc_reset_nw(p_uid uuid)
returns numeric language sql stable set search_path = public as $$
  select coalesce((select sum(case when type = 'credit_card' then -(balance + emi_liability) else balance end)
                     from public.accounts where user_id = p_uid and include_in_net_worth), 0)
       + coalesce((select sum(case when type = 'debtor' then balance else -balance end)
                     from public.loans where user_id = p_uid and not is_closed), 0)
$$;

create or replace function public.fcc_new_period_used(p_uid uuid, p_from date)
returns boolean language sql stable set search_path = public as $$
  select exists (select 1 from public.transactions    where user_id = p_uid and txn_date       >= p_from)
      or exists (select 1 from public.loan_entries    where user_id = p_uid and entry_date     >= p_from)
      or exists (select 1 from public.balance_updates where user_id = p_uid and update_date    >= p_from)
      or exists (select 1 from public.cc_statements   where user_id = p_uid and statement_date >= p_from)
$$;

-- 6. The opening reset -------------------------------------------------------
-- p_lines: [{ "entity": "account", "id": "<uuid>", "value": 1234.5 },
--           { "entity": "card",    "id": "<uuid>", "value": <non-EMI owed>, "extra": <EMI liability> },
--           { "entity": "loan",    "id": "<uuid>", "value": <+ owes you / − you owe> },
--           { "entity": "pool_position", "pool_account_id": "<uuid>", "id": "<loan uuid>", "value": <their money> }]
-- Anything not listed carries forward unchanged.
create or replace function public.apply_opening_reset(p_books_start date, p_lines jsonb, p_note text default null)
returns uuid language plpgsql security invoker set search_path = public as $$
declare
  v_uid      uuid := auth.uid();
  v_cur      date;
  v_nw_before numeric; v_nw_after numeric; v_expected numeric := 0;
  v_audit    jsonb := '[]'::jsonb;
  v_undo_pool jsonb;
  v_pos      jsonb;
  v_reset    uuid := gen_random_uuid();
  a record; l record; pa record; pp record;
  v_line jsonb; v_new numeric; v_extra numeric; v_old numeric; v_pos_total numeric;
begin
  if v_uid is null then raise exception 'Not signed in.'; end if;
  if p_books_start is null then raise exception 'Books start date is required.'; end if;
  select books_start into v_cur from public.profiles where id = v_uid for update;
  if not found then raise exception 'Profile not found.'; end if;
  if v_cur is not null then
    raise exception 'Books already started on %. Undo that opening reset first.', v_cur;
  end if;
  if public.fcc_new_period_used(v_uid, p_books_start) then
    raise exception 'Records dated % or later already exist. Do the opening reset before entering anything in the new period.', p_books_start;
  end if;

  perform set_config('fcc.books_reset', 'on', true);
  v_nw_before := public.fcc_reset_nw(v_uid);

  -- Stake positions before anything changes (books_start still NULL → all entries count)
  select coalesce(jsonb_agg(jsonb_build_object('account_id', account_id, 'loan_id', loan_id, 'position', position)), '[]'::jsonb)
    into v_pos from public.pool_positions where user_id = v_uid;
  select coalesce(jsonb_agg(to_jsonb(o)), '[]'::jsonb) into v_undo_pool
    from public.pool_openings o where o.user_id = v_uid;

  -- Accounts and cards
  for a in select * from public.accounts where user_id = v_uid order by name for update loop
    select e.value into v_line from jsonb_array_elements(coalesce(p_lines, '[]'::jsonb)) e
     where e.value->>'entity' in ('account','card') and (e.value->>'id')::uuid = a.id limit 1;
    if a.type = 'credit_card' then
      v_new   := coalesce((v_line->>'value')::numeric, a.balance);
      v_extra := coalesce((v_line->>'extra')::numeric, a.emi_liability);
      if v_new < 0 or v_extra < 0 then raise exception '%: card figures must be ₹0 or more.', a.name; end if;
      update public.accounts set balance = v_new, emi_liability = v_extra where id = a.id;
      v_audit := v_audit || jsonb_build_object('entity','card','entity_id',a.id,'label',a.name,
        'old_value',-a.balance,'new_value',-v_new,'old_extra',a.emi_liability,'new_extra',v_extra,
        'changed',(a.balance <> v_new or a.emi_liability <> v_extra));
      if a.include_in_net_worth then v_expected := v_expected - v_new - v_extra; end if;
    else
      v_new := coalesce((v_line->>'value')::numeric, a.balance);
      update public.accounts set balance = v_new where id = a.id;
      v_audit := v_audit || jsonb_build_object('entity','account','entity_id',a.id,'label',a.name,
        'old_value',a.balance,'new_value',v_new,'changed',(a.balance <> v_new));
      if a.include_in_net_worth then v_expected := v_expected + v_new; end if;
    end if;
  end loop;

  -- People: every one is rebased to books start (untouched = current figure)
  for l in select * from public.loans where user_id = v_uid order by counterparty for update loop
    v_old := case when l.type = 'debtor' then l.balance else -l.balance end;
    select e.value into v_line from jsonb_array_elements(coalesce(p_lines, '[]'::jsonb)) e
     where e.value->>'entity' = 'loan' and (e.value->>'id')::uuid = l.id limit 1;
    v_new := case when l.is_closed then 0 else coalesce((v_line->>'value')::numeric, v_old) end;
    update public.loans
       set opening_balance = abs(v_new),
           opening_type    = case when v_new > 0 then 'debtor'::public.loan_type
                                  when v_new < 0 then 'creditor'::public.loan_type
                                  else l.type end,
           opening_date    = p_books_start
     where id = l.id;
    v_audit := v_audit || jsonb_build_object('entity','loan','entity_id',l.id,'label',l.counterparty,
      'old_value',v_old,'new_value',v_new,'changed',(v_old <> v_new),
      'old_state',jsonb_build_object('opening_balance',l.opening_balance,'opening_type',l.opening_type,
                                     'opening_date',l.opening_date));
    if not l.is_closed then v_expected := v_expected + v_new; end if;
  end loop;

  -- Stake pools: positions at books start become the opening allocation
  for pa in select * from public.accounts where user_id = v_uid and is_pool loop
    delete from public.pool_openings where account_id = pa.id;
    v_pos_total := 0;
    for pp in
      with old_pos as (
        select r.loan_id, r.position from jsonb_to_recordset(v_pos) as r(account_id uuid, loan_id uuid, position numeric)
         where r.account_id = pa.id
      ), lines as (
        select (e.value->>'id')::uuid as loan_id, (e.value->>'value')::numeric as val
          from jsonb_array_elements(coalesce(p_lines, '[]'::jsonb)) e
         where e.value->>'entity' = 'pool_position' and (e.value->>'pool_account_id')::uuid = pa.id
      ), ids as (select loan_id from old_pos union select loan_id from lines)
      select i.loan_id, lo.counterparty,
             coalesce(op.position, 0) as old_pos,
             coalesce(ln.val, op.position, 0) as new_pos
        from ids i
        left join old_pos op on op.loan_id = i.loan_id
        left join lines ln on ln.loan_id = i.loan_id
        left join public.loans lo on lo.id = i.loan_id and lo.user_id = v_uid
    loop
      if pp.counterparty is null then raise exception 'Stake allocation: person not found.'; end if;
      if pp.new_pos <> 0 then
        insert into public.pool_openings (user_id, account_id, loan_id, amount, as_of)
        values (v_uid, pa.id, pp.loan_id, pp.new_pos, p_books_start);
      end if;
      v_pos_total := v_pos_total + pp.new_pos;
      v_audit := v_audit || jsonb_build_object('entity','pool_position','entity_id',pp.loan_id,
        'pool_account_id',pa.id,'label',pp.counterparty,'old_value',pp.old_pos,'new_value',pp.new_pos,
        'changed',(pp.old_pos <> pp.new_pos));
    end loop;
    if v_pos_total > (select balance from public.accounts where id = pa.id) then
      raise exception '%: other people''s money (₹%) is more than the balance (₹%).',
        pa.name, v_pos_total, (select balance from public.accounts where id = pa.id);
    end if;
  end loop;

  update public.profiles set books_start = p_books_start where id = v_uid;

  v_nw_after := public.fcc_reset_nw(v_uid);
  if v_nw_after <> v_expected then
    raise exception 'Opening reset ABORTED: Net Worth check failed (expected ₹%, got ₹%). Nothing changed.', v_expected, v_nw_after;
  end if;

  insert into public.opening_resets (id, user_id, books_start, net_worth_before, net_worth_after, undo_state, note)
  values (v_reset, v_uid, p_books_start, v_nw_before, v_nw_after,
          jsonb_build_object('pool_openings', v_undo_pool), nullif(btrim(p_note), ''));

  insert into public.opening_reset_lines
    (reset_id, user_id, entity, entity_id, pool_account_id, label, old_value, new_value, old_extra, new_extra, old_state, changed)
  select v_reset, v_uid, r.entity, r.entity_id, r.pool_account_id, r.label, r.old_value, r.new_value,
         r.old_extra, r.new_extra, r.old_state, r.changed
    from jsonb_to_recordset(v_audit) as r(entity text, entity_id uuid, pool_account_id uuid, label text,
         old_value numeric, new_value numeric, old_extra numeric, new_extra numeric, old_state jsonb, changed boolean);

  perform set_config('fcc.books_reset', 'off', true);
  return v_reset;
end $$;

-- 7. Undo (only while the new period is still empty) ------------------------
create or replace function public.undo_opening_reset(p_reset_id uuid)
returns void language plpgsql security invoker set search_path = public as $$
declare
  v_uid uuid := auth.uid(); h public.opening_resets%rowtype; ln record; o jsonb;
begin
  select * into h from public.opening_resets where id = p_reset_id and user_id = v_uid for update;
  if not found then raise exception 'Opening reset not found.'; end if;
  if h.undone_at is not null then raise exception 'This opening reset was already undone.'; end if;
  if public.fcc_new_period_used(v_uid, h.books_start) then
    raise exception 'Records dated % or later exist. Undo is only possible while the new period is empty.', h.books_start;
  end if;

  perform set_config('fcc.books_reset', 'on', true);

  for ln in select * from public.opening_reset_lines where reset_id = h.id loop
    if ln.entity = 'account' then
      update public.accounts set balance = ln.old_value where id = ln.entity_id and user_id = v_uid;
    elsif ln.entity = 'card' then
      update public.accounts set balance = -ln.old_value, emi_liability = ln.old_extra
       where id = ln.entity_id and user_id = v_uid;
    elsif ln.entity = 'loan' then
      update public.loans
         set opening_balance = (ln.old_state->>'opening_balance')::numeric,
             opening_type    = (ln.old_state->>'opening_type')::public.loan_type,
             opening_date    = (ln.old_state->>'opening_date')::date
       where id = ln.entity_id and user_id = v_uid;
    end if;
  end loop;

  delete from public.pool_openings where user_id = v_uid;
  for o in select * from jsonb_array_elements(coalesce(h.undo_state->'pool_openings', '[]'::jsonb)) loop
    insert into public.pool_openings (id, user_id, account_id, loan_id, amount, created_at, updated_at, as_of)
    values ((o->>'id')::uuid, v_uid, (o->>'account_id')::uuid, (o->>'loan_id')::uuid, (o->>'amount')::numeric,
            (o->>'created_at')::timestamptz, (o->>'updated_at')::timestamptz, (o->>'as_of')::date);
  end loop;

  update public.profiles set books_start = null where id = v_uid;
  update public.opening_resets set undone_at = now() where id = h.id;

  if public.fcc_reset_nw(v_uid) <> h.net_worth_before then
    raise exception 'Undo ABORTED: Net Worth did not return to ₹% (got ₹%). Nothing changed.',
      h.net_worth_before, public.fcc_reset_nw(v_uid);
  end if;
  perform set_config('fcc.books_reset', 'off', true);
end $$;

grant execute on function public.apply_opening_reset(date, jsonb, text) to authenticated;
grant execute on function public.undo_opening_reset(uuid) to authenticated;

-- Check (should return one row with books_start empty)
select id, books_start from public.profiles where id = auth.uid();
