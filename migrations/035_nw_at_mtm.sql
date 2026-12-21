-- 035 Net Worth at market value (MTM) for linked investment accounts
-- * accounts.mtm_source ('india' | 'us'): which Portfolio holdings mark this account
--   ('us' = holdings with category 'US Stocks…', 'india' = all other non-crypto holdings).
-- * accounts.mtm_adjust = holdings market value − holdings cost (latest portfolio mark).
--   The balance stays the COST (Update → "add to cost" unchanged); Net Worth counts balance + mtm_adjust.
-- * fcc_portfolio_mtm_apply(uid, date, session) moves mtm_adjust to the mark; the ledger records it
--   (source 'mtm'), so ledger nw_after still equals Net Worth.
-- * Opening: mtm_adjust is zeroed before the reset and the latest mark re-applied at books start.
begin;
alter table public.accounts add column if not exists mtm_source text;
alter table public.accounts add column if not exists mtm_adjust numeric(16,2) not null default 0;
alter table public.accounts add column if not exists mtm_as_of timestamptz;
do $$ begin
  alter table public.accounts add constraint accounts_mtm_source_chk check (mtm_source is null or mtm_source in ('india','us'));
exception when duplicate_object then null; end $$;

-- 1. Net Worth --------------------------------------------------------------
create or replace function public.fcc_reset_nw(p_uid uuid)
returns numeric language sql stable set search_path = public as $$
  select coalesce((select sum(case when type = 'credit_card' then -(balance + emi_liability) else balance + mtm_adjust end)
                     from public.accounts where user_id = p_uid and include_in_net_worth), 0)
       + coalesce((select sum(case when type = 'debtor' then balance else -balance end)
                     from public.loans where user_id = p_uid and not is_closed), 0)
$$;

-- 2. Ledger trigger: value in NW includes the MTM adjustment ----------------
create or replace function public.fcc_ledger_accounts()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  o_val numeric := 0; n_val numeric := 0; o_x numeric := 0; n_x numeric := 0;
  o_eff numeric := 0; n_eff numeric := 0; r public.accounts; card boolean;
begin
  if coalesce(current_setting('fcc.ledger', true), '') = 'off' or public.fcc_books_reset_active() then
    return null;
  end if;
  r := coalesce(new, old); card := r.type::text = 'credit_card';
  if tg_op <> 'INSERT' then
    o_val := old.balance + case when card then 0 else old.mtm_adjust end;
    o_x := case when card then coalesce(old.emi_liability, 0) else old.mtm_adjust end;
    o_eff := case when not old.include_in_net_worth then 0
                  when card then -(old.balance + coalesce(old.emi_liability, 0)) else old.balance + old.mtm_adjust end;
  end if;
  if tg_op <> 'DELETE' then
    n_val := new.balance + case when card then 0 else new.mtm_adjust end;
    n_x := case when card then coalesce(new.emi_liability, 0) else new.mtm_adjust end;
    n_eff := case when not new.include_in_net_worth then 0
                  when card then -(new.balance + coalesce(new.emi_liability, 0)) else new.balance + new.mtm_adjust end;
  end if;
  if tg_op = 'UPDATE' and o_val = n_val and o_x = n_x and o_eff = n_eff then return null; end if;
  if tg_op = 'DELETE' and o_val = 0 and o_x = 0 then return null; end if;
  perform public.fcc_ledger_put(r.user_id, case when card then 'card' else 'account' end, r.id, r.name,
    case when tg_op = 'INSERT' then null else o_val end, case when tg_op = 'DELETE' then null else n_val end,
    case when tg_op <> 'INSERT' and (card or r.mtm_source is not null) then o_x end,
    case when tg_op <> 'DELETE' and (card or r.mtm_source is not null) then n_x end,
    n_eff - o_eff);
  return null;
end $$;

-- 3. Apply a portfolio mark to the linked accounts ---------------------------
create or replace function public.fcc_portfolio_mtm_apply(p_uid uuid, p_date date, p_session text)
returns numeric language plpgsql security definer set search_path = public as $$
declare m public.portfolio_marks; a record; v_adj numeric; v_mv numeric; v_cost numeric; v_d date; v_nw0 numeric;
begin
  if auth.uid() is not null and auth.uid() <> p_uid then raise exception 'Not your books.'; end if;
  select * into m from public.portfolio_marks where user_id = p_uid and mark_date = p_date and session = p_session;
  if not found then raise exception 'No portfolio mark for % %.', p_date, p_session; end if;
  v_nw0 := public.fcc_reset_nw(p_uid);
  v_d := greatest(p_date, coalesce(public.fcc_books_start(p_uid), p_date));
  for a in select id, mtm_source, mtm_adjust from public.accounts
           where user_id = p_uid and mtm_source is not null and closed_on is null for update loop
    select coalesce(sum((h->>'value')::numeric - (h->>'cost')::numeric) filter (where h->>'value' is not null), 0),
           coalesce(sum(coalesce((h->>'value')::numeric, (h->>'cost')::numeric)), 0),
           coalesce(sum((h->>'cost')::numeric), 0)
      into v_adj, v_mv, v_cost
      from jsonb_array_elements(m.holdings) h
     where lower(coalesce(h->>'cat', '')) <> 'crypto'
       and (lower(coalesce(h->>'cat', '')) like 'us%') = (a.mtm_source = 'us');
    v_adj := round(v_adj, 2);
    perform public.fcc_ctx('mtm', format('MTM %s %s: holdings ₹%s at market vs ₹%s cost', p_date,
      case p_session when 'am' then 'morning' when 'pm' then 'evening' else p_session end,
      to_char(v_mv, 'FM99,99,99,990.00'), to_char(v_cost, 'FM99,99,99,990.00')), v_d);
    update public.accounts set mtm_adjust = v_adj, mtm_as_of = m.as_of where id = a.id;
  end loop;
  perform public.fcc_ctx(null);
  return public.fcc_reset_nw(p_uid) - v_nw0;
end $$;
revoke execute on function public.fcc_portfolio_mtm_apply(uuid, date, text) from public, anon;
grant execute on function public.fcc_portfolio_mtm_apply(uuid, date, text) to authenticated, service_role;

-- 4. Opening: zero MTM, reset, re-apply the latest mark at books start --------
create or replace function public.fcc_open_books(p_books_start date, p_lines jsonb, p_note text default null)
returns uuid language plpgsql security invoker set search_path = public as $$
declare v_lines jsonb := coalesce(p_lines, '[]'::jsonb); v_id uuid; r record; m record;
begin
  if p_books_start is null or p_books_start > public.fcc_today() then
    raise exception 'Books start must be today or earlier.';
  end if;
  perform set_config('fcc.ledger', 'off', true);
  update public.accounts set mtm_adjust = 0 where user_id = auth.uid() and mtm_adjust <> 0;
  perform set_config('fcc.ledger', '', true);
  select v_lines || coalesce(jsonb_agg(jsonb_build_object('entity','pool_position',
           'pool_account_id', account_id, 'id', loan_id, 'value', 0)), '[]'::jsonb)
    into v_lines from public.pool_positions where user_id = auth.uid() and position <> 0;
  v_id := public.apply_opening_reset(p_books_start, v_lines, p_note);
  perform public.fcc_ctx('opening', 'Tax provision at opening', p_books_start);
  for r in select id from public.accounts where user_id = auth.uid() and coalesce(tax_provision_pct, 0) > 0 loop
    perform public.fcc_tax_provision_apply(r.id, p_books_start);
  end loop;
  select mark_date, session into m from public.portfolio_marks where user_id = auth.uid()
   order by mark_date desc, as_of desc limit 1;
  if found and exists (select 1 from public.accounts where user_id = auth.uid() and mtm_source is not null) then
    perform public.fcc_portfolio_mtm_apply(auth.uid(), m.mark_date, m.session);
  end if;
  perform public.fcc_ctx(null);
  return v_id;
end $$;
commit;
select 'accounts.mtm_*' k, string_agg(column_name, ', ' order by column_name) v from information_schema.columns
 where table_name = 'accounts' and column_name like 'mtm%';
