-- 040: the old EMI functions run with owner rights and were callable without a login.
-- Only the retired legacy-full.html used them; block them for everyone except the server role.
revoke execute on function public.create_emi_plan(uuid, text, text, uuid, numeric, date, integer, numeric, numeric, numeric, numeric, date, text, jsonb) from public, anon, authenticated;
revoke execute on function public.record_emi_payment(uuid, uuid, uuid, date) from public, anon, authenticated;
revoke execute on function public.foreclose_emi_plan(uuid, uuid, date) from public, anon, authenticated;
