-- 039 Statement reconciliation helper (owner, 22 Dec 2026). Comparison only; never changes a balance.
-- Adds a 'source' tag to account_reconciliations and fcc_reconcile(), which records the statement balance
-- against FCC's balance for that account on the statement date (the ledger's last new_value on/before the date,
-- else the account's current balance) and stores the difference. Used by the daily statement watcher.
begin;
alter table public.account_reconciliations add column if not exists source text not null default 'manual';
create or replace function public.fcc_reconcile(p_account uuid, p_date date, p_statement numeric, p_note text default null, p_source text default 'statement', p_uid uuid default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare a public.accounts; v_sys numeric; v_diff numeric; v_id uuid; v_uid uuid := coalesce(auth.uid(), p_uid);
begin
  if v_uid is null then raise exception 'No user context.'; end if;
  if auth.uid() is not null and p_uid is not null and auth.uid() <> p_uid then raise exception 'Not your books.'; end if;
  select * into a from public.accounts where id = p_account and user_id = v_uid;
  if not found then raise exception 'Account not found.'; end if;
  -- FCC balance for this account on the statement date: last ledger new_value on/before the date, else current balance
  select new_value into v_sys from public.balance_ledger
   where user_id = v_uid and entity_id = p_account and as_of <= p_date and new_value is not null
   order by as_of desc, id desc limit 1;
  v_sys := coalesce(v_sys, a.balance);
  v_diff := round(v_sys - p_statement, 2);
  insert into public.account_reconciliations (user_id, account_id, reconciliation_date, actual_statement_balance,
         system_balance_at_time, difference, note, source)
  values (v_uid, p_account, p_date, p_statement, v_sys, v_diff, nullif(btrim(p_note), ''), coalesce(p_source, 'statement'))
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'account', a.name, 'date', p_date, 'statement', p_statement,
         'fcc', v_sys, 'difference', v_diff, 'matches', abs(v_diff) < 0.01);
end $$;
revoke execute on function public.fcc_reconcile(uuid, date, numeric, text, text, uuid) from public, anon;
grant execute on function public.fcc_reconcile(uuid, date, numeric, text, text, uuid) to authenticated, service_role;
drop function if exists public.fcc_reconcile(uuid, date, numeric, text, text);
commit;
select 'account_reconciliations.source' k, count(*) v from information_schema.columns where table_name='account_reconciliations' and column_name='source';
