-- 036 Portfolio: Net Worth back at cost; per-stock MTM + per-stock updates
-- * Owner (21 Dec): the portfolio as a whole is carried at COST (the account balances: balance-sheet cost
--   plus top-ups); MTM is shown per stock only. Linked accounts are unlinked and their MTM adjustment
--   released to ₹0 through the ledger (source 'mtm'). The 035 mechanism stays available but unused.
-- * portfolio_marks.updates: per-stock notes for the holdings ({SYM: {"text", "source", "date"}}),
--   written by scripts/portfolio_mtm.py --updates after each scheduled mark.
begin;
alter table public.portfolio_marks add column if not exists updates jsonb not null default '{}';
do $$ declare a record; begin
  for a in select id, user_id from public.accounts where mtm_source is not null or mtm_adjust <> 0 loop
    perform public.fcc_ctx('mtm', 'Net Worth back to cost (portfolio carried at cost; MTM per stock only)', null);
    update public.accounts set mtm_adjust = 0, mtm_source = null where id = a.id;
  end loop;
  perform public.fcc_ctx(null);
end $$;
commit;
select 'linked accounts' k, count(*)::text v from public.accounts where mtm_source is not null or mtm_adjust <> 0
union all select 'portfolio_marks.updates', count(*)::text from information_schema.columns where table_name = 'portfolio_marks' and column_name = 'updates';
