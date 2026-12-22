-- 038 Groww at market = holdings market value + broker wallet cash (owner, 22 Dec 2026)
-- Before: Net Worth used cost balance + (holdings MV − holdings lot cost); the part of cost not in any share (cash, losses,
-- top-ups) stayed at cost, overstating market value. Now: mtm_adjust = (holdings MV + wallet cash) − cost balance, so
-- balance + mtm_adjust = what the account is worth at market. Cost ("money put in") is unchanged; nothing is written off.
-- "To recover" = cost − market = −mtm_adjust. accounts.mtm_cash = broker wallet cash in ₹ (owner-supplied, editable).
begin;
alter table public.accounts add column if not exists mtm_cash numeric(16,2) not null default 0;

create or replace function public.fcc_portfolio_mtm_apply(p_uid uuid, p_date date, p_session text)
returns numeric language plpgsql security definer set search_path = public as $$
declare m public.portfolio_marks; a record; v_mv numeric; v_adj numeric; v_d date; v_nw0 numeric;
begin
  if auth.uid() is not null and auth.uid() <> p_uid then raise exception 'Not your books.'; end if;
  select * into m from public.portfolio_marks where user_id = p_uid and mark_date = p_date and session = p_session;
  if not found then raise exception 'No portfolio mark for % %.', p_date, p_session; end if;
  v_nw0 := public.fcc_reset_nw(p_uid);
  v_d := greatest(p_date, coalesce(public.fcc_books_start(p_uid), p_date));
  for a in select id, balance, mtm_source, mtm_cash from public.accounts
           where user_id = p_uid and mtm_source is not null and closed_on is null for update loop
    -- holdings at market (unpriced holdings at their cost)
    select coalesce(sum(coalesce((h->>'value')::numeric, (h->>'cost')::numeric)), 0) into v_mv
      from jsonb_array_elements(m.holdings) h
     where lower(coalesce(h->>'cat', '')) <> 'crypto'
       and (lower(coalesce(h->>'cat', '')) like 'us%') = (a.mtm_source = 'us');
    v_adj := round(v_mv + a.mtm_cash - a.balance, 2);
    perform public.fcc_ctx('mtm', format('MTM %s %s: holdings ₹%s + cash ₹%s at market vs ₹%s money put in (to recover ₹%s)', p_date,
      case p_session when 'am' then 'morning' when 'pm' then 'evening' else p_session end,
      to_char(v_mv, 'FM99,99,99,990.00'), to_char(a.mtm_cash, 'FM99,99,99,990.00'), to_char(a.balance, 'FM99,99,99,990.00'),
      to_char(greatest(-v_adj, 0), 'FM99,99,99,990.00')), v_d);
    update public.accounts set mtm_adjust = v_adj, mtm_as_of = m.as_of where id = a.id;
  end loop;
  perform public.fcc_ctx(null);
  return public.fcc_reset_nw(p_uid) - v_nw0;
end $$;
revoke execute on function public.fcc_portfolio_mtm_apply(uuid, date, text) from public, anon;
grant execute on function public.fcc_portfolio_mtm_apply(uuid, date, text) to authenticated, service_role;
commit;
select 'accounts.mtm_cash' k, count(*) v from information_schema.columns where table_name = 'accounts' and column_name = 'mtm_cash';
