-- One menu for the whole app: which areas a person may open (switched-on modules) and the name of their job role,
-- so the sidebar can show every area at once instead of one workspace at a time. Read only. Additive only.
create or replace function public.os_my_menu()
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'features', coalesce((select jsonb_agg(f.key order by f.key) from public.os_feature_flags f where public.os_feature_enabled(f.key)), '[]'::jsonb),
    'role_code', (select rt.code from public.user_access ua join public.role_templates rt on rt.id = ua.role_template_id
                  where ua.user_id = auth.uid() and ua.is_active),
    'role_name', (select rt.name from public.user_access ua join public.role_templates rt on rt.id = ua.role_template_id
                  where ua.user_id = auth.uid() and ua.is_active),
    'user_type', (select ua.user_type from public.user_access ua where ua.user_id = auth.uid()),
    'super_admin', coalesce(public.is_super_admin(auth.uid()), false)
  );
$$;
revoke all on function public.os_my_menu() from public, anon;
grant execute on function public.os_my_menu() to authenticated;
