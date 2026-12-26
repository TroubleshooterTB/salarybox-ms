-- Step 53a: start the recording. Turns on presentation mode for the GM and makes a one-time sign-in for the recorder (valid 3 hours). Run once, just before recording.
begin;
do $guard$ begin if exists (select 1 from public.os_login_handoffs where code_hash = '73f0d3ce8c027a91843a737d8ce9f7cbbf057aa1fbdf828d9d2778e1536dabb2') then raise exception 'Step 53a already run. Stop and tell Claude.'; end if; end $guard$;
select public.os_demo_start('4acdb0fc-a102-4a5b-8a5f-3a2b5d596ee1');
insert into public.os_login_handoffs (user_id, code_hash, expires_at) values ('4acdb0fc-a102-4a5b-8a5f-3a2b5d596ee1', '73f0d3ce8c027a91843a737d8ce9f7cbbf057aa1fbdf828d9d2778e1536dabb2', now() + interval '3 hours');
commit;
select (select value->>'active' from public.os_settings where key = 'demo.session') as presentation_mode_on, (select count(*) from public.os_login_handoffs where code_hash = '73f0d3ce8c027a91843a737d8ce9f7cbbf057aa1fbdf828d9d2778e1536dabb2' and used_at is null) as sign_in_ready;
