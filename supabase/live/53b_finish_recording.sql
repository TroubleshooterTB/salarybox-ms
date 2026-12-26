-- Step 53b: finish the recording. Removes every demo record, puts back anything the demo changed, turns presentation mode off, and signs out the recording browser. Run once, after Claude says recording is done.
begin;
create temp table _r as select public.os_demo_finish() as r;
delete from public.os_devices d using public.os_login_handoffs h
 where h.code_hash = '19624f97f68e7f962bfcb1e083061b271528e4241658a92990383ebd88dd8a22' and h.used_at is not null and d.user_id = h.user_id and d.label = 'Opened from SalaryBox'
   and d.first_seen between h.used_at - interval '2 minutes' and h.used_at + interval '2 minutes';
delete from auth.sessions s using public.os_login_handoffs h
 where h.code_hash = '19624f97f68e7f962bfcb1e083061b271528e4241658a92990383ebd88dd8a22' and h.used_at is not null and s.user_id = h.user_id
   and s.created_at between h.used_at - interval '2 minutes' and h.used_at + interval '2 minutes';
update public.os_login_handoffs set expires_at = least(expires_at, now()) where code_hash = '19624f97f68e7f962bfcb1e083061b271528e4241658a92990383ebd88dd8a22';
commit;
select r->>'removed' as removed, r->>'put_back' as put_back, r->>'not_done' as not_done, r->>'presentation_mode' as presentation_mode from _r;
