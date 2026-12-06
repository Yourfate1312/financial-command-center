-- =====================================================================
-- FCC Migration 024a — new transaction types for loan movements
-- Run ALONE, before 024b. (Postgres cannot use a new enum value in the
-- same transaction that creates it.)
--   loan_out : money leaves bank/cash (or goes on a credit card)
--              → paired with a DR entry in loan_entries
--   loan_in  : money comes into bank/cash (or reduces a credit card)
--              → paired with a CR entry in loan_entries
-- Neither is income or expense. Safe to re-run.
-- =====================================================================
alter type public.transaction_type add value if not exists 'loan_out';
alter type public.transaction_type add value if not exists 'loan_in';
