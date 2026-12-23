do $$
declare def text; changed text;
begin
  select pg_get_functiondef('public.hard_delete_customer(uuid)'::regprocedure) into def;
  changed := replace(def, 'v_role not in (''admin'', ''manager'', ''secretary'')', 'v_role not in (''admin'', ''manager'')');
  if changed = def then raise exception 'Unexpected hard_delete_customer function; no change'; end if;
  execute changed;
end $$;
create policy motus_secretary_no_soft_delete on public.customers
as restrictive for update to authenticated
using ((select public.current_user_role()) not in ('secretary','sekreter') or deleted_at is null)
with check ((select public.current_user_role()) not in ('secretary','sekreter') or deleted_at is null);