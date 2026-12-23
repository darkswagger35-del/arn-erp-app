create table public.motus_customer_blacklist (
 company_id uuid not null references public.companies(id) on delete cascade,
 customer_id uuid not null references public.customers(id) on delete cascade,
 reason text not null check(length(btrim(reason)) between 1 and 500),
 created_at timestamptz not null default now(),
 primary key(company_id,customer_id)
);
alter table public.motus_customer_blacklist enable row level security;
revoke all on public.motus_customer_blacklist from public,anon,authenticated;
grant select,insert,delete on public.motus_customer_blacklist to authenticated;
create policy motus_blacklist_read on public.motus_customer_blacklist for select to authenticated using (company_id=(select public.current_company_id()) and (select public.current_user_role()) in ('manager','admin','secretary'));
create policy motus_blacklist_add on public.motus_customer_blacklist for insert to authenticated with check (company_id=(select public.current_company_id()) and (select public.current_user_role()) in ('manager','admin','secretary') and exists(select 1 from public.customers c where c.id=customer_id and c.company_id=motus_customer_blacklist.company_id and c.deleted_at is null));
create policy motus_blacklist_remove on public.motus_customer_blacklist for delete to authenticated using(company_id=(select public.current_company_id()) and (select public.current_user_role()) in ('manager','admin','secretary'));
alter table public.motus_customer_notes add column edited_at timestamptz, add column edited_by uuid;
grant update(body,outcome,follow_up_date) on public.motus_customer_notes to authenticated;
create policy motus_notes_edit on public.motus_customer_notes for update to authenticated using(company_id=(select public.current_company_id()) and kind='note' and (select public.current_user_role()) in ('manager','admin','secretary')) with check(company_id=(select public.current_company_id()) and kind='note' and (select public.current_user_role()) in ('manager','admin','secretary'));
create function public.motus_note_edit_audit() returns trigger language plpgsql security invoker set search_path='' as $$ begin new.edited_at=now(); new.edited_by=auth.uid(); new.body=btrim(new.body); return new; end $$;
revoke execute on function public.motus_note_edit_audit() from public,anon,authenticated;
create trigger motus_note_edit_audit before update on public.motus_customer_notes for each row execute function public.motus_note_edit_audit();
create index motus_notes_latest_outcome_idx on public.motus_customer_notes(company_id,customer_id,created_at desc,id desc) where outcome is not null;
create index motus_maintenance_due_idx on public.customer_maintenance_records(company_id,next_maintenance_date,id) where next_maintenance_date is not null and follow_up_lead_id is null;
create index motus_maintenance_latest_idx on public.customer_maintenance_records(company_id,customer_id,product_id,performed_at desc,id desc);
create index motus_service_open_customer_idx on public.service_requests(company_id,customer_id) where status in ('pending','assigned','in_progress');
create view public.motus_card_callbacks with (security_invoker=true) as
select n.company_id,n.customer_id,n.id,n.author_name,n.body,n.outcome,n.follow_up_date,c.full_name,c.phone
from (select distinct on (company_id,customer_id) company_id,customer_id,id,author_name,body,outcome,follow_up_date from public.motus_customer_notes where company_id=(select public.current_company_id()) and outcome is not null order by company_id,customer_id,created_at desc,id desc) n
join public.customers c on c.id=n.customer_id and c.company_id=n.company_id and c.deleted_at is null and c.is_active
where n.follow_up_date is not null and not exists(select 1 from public.motus_customer_blacklist b where b.company_id=n.company_id and b.customer_id=n.customer_id);
revoke all on public.motus_card_callbacks from public,anon,authenticated;
grant select on public.motus_card_callbacks to authenticated;
create view public.motus_visible_secretary_leads with (security_invoker=true) as select l.* from public.secretary_leads l where l.company_id=(select public.current_company_id()) and not exists(select 1 from public.motus_customer_blacklist b where b.company_id=l.company_id and b.customer_id=l.customer_id);
revoke all on public.motus_visible_secretary_leads from public,anon,authenticated;
grant select on public.motus_visible_secretary_leads to authenticated;
create function public.motus_upcoming_maintenance(p_days integer default 45,p_limit integer default 100,p_offset integer default 0,p_latest boolean default true,p_overdue boolean default true,p_hide_zero boolean default true,p_search text default '',p_customer_state text default 'active',p_date_state text default 'all')
returns setof jsonb language sql stable security invoker set search_path='' as $$
with ctx as (select public.current_company_id() as company_id,(now() at time zone 'Europe/Istanbul')::date as today)
select jsonb_build_object('id',m.id,'customer_id',m.customer_id,'product_name',m.product_name,'performed_at',m.performed_at,'next_maintenance_date',m.next_maintenance_date,'notes',m.notes,
'customers',jsonb_build_object('full_name',c.full_name,'phone',c.phone,'email',c.email,'city',c.city,'district',c.district,'neighborhood',c.neighborhood,'address',c.address,'notes',c.notes,'is_active',c.is_active),
'products',jsonb_build_object('name',coalesce(p.name,m.product_name),'maintenance_months',coalesce(p.maintenance_months,0)))
from ctx join public.customer_maintenance_records m on m.company_id=ctx.company_id
join public.customers c on c.id=m.customer_id and c.company_id=ctx.company_id and c.deleted_at is null
left join public.products p on p.id=m.product_id and p.company_id=ctx.company_id
where m.next_maintenance_date <= ctx.today+greatest(0,least(p_days,3650)) and m.follow_up_lead_id is null
and (p_overdue or m.next_maintenance_date>=ctx.today)
and (not p_hide_zero or coalesce(p.maintenance_months,0)>0)
and (p_customer_state='all' or (p_customer_state='active' and c.is_active) or (p_customer_state='passive' and not c.is_active))
and (p_date_state='all' or (p_date_state='overdue' and m.next_maintenance_date<ctx.today) or (p_date_state='today' and m.next_maintenance_date=ctx.today) or (p_date_state='upcoming' and m.next_maintenance_date>ctx.today))
and (p_search='' or concat_ws(' ',c.full_name,c.phone,c.address,p.name,m.product_name) ilike '%'||p_search||'%')
and not exists(select 1 from public.motus_customer_blacklist b where b.company_id=ctx.company_id and b.customer_id=c.id)
and not exists(select 1 from public.motus_card_callbacks f where f.company_id=ctx.company_id and f.customer_id=c.id)
and not exists(select 1 from public.service_requests s where s.company_id=ctx.company_id and s.customer_id=c.id and s.status in ('pending','assigned','in_progress'))
and (not p_latest or not exists(select 1 from public.customer_maintenance_records newer where newer.company_id=ctx.company_id and newer.customer_id=m.customer_id and newer.product_id is not distinct from m.product_id and (newer.performed_at,newer.id)>(m.performed_at,m.id)))
order by m.next_maintenance_date,m.id limit greatest(1,least(p_limit,250)) offset greatest(p_offset,0)
$$;
revoke execute on function public.motus_upcoming_maintenance(integer,integer,integer,boolean,boolean,boolean,text,text,text) from public,anon;
grant execute on function public.motus_upcoming_maintenance(integer,integer,integer,boolean,boolean,boolean,text,text,text) to authenticated;

alter policy customer_maintenance_select_v17 on public.customer_maintenance_records using (company_id=(select public.current_company_id()) and ((select public.current_user_role()) in ('manager','admin','secretary') or ((select public.current_user_role())='technician' and technician_id=(select auth.uid()))));
alter policy manager_all_maintenance_records on public.customer_maintenance_records using(company_id=(select public.current_company_id()) and (select public.current_user_role()) in ('manager','admin','owner')) with check(company_id=(select public.current_company_id()) and (select public.current_user_role()) in ('manager','admin','owner'));
create or replace function public.motus_upcoming_maintenance(p_days integer default 45,p_limit integer default 100,p_offset integer default 0,p_latest boolean default true,p_overdue boolean default true,p_hide_zero boolean default true,p_search text default '',p_customer_state text default 'active',p_date_state text default 'all')
returns setof jsonb language sql stable security invoker set search_path='' as $$
with ctx as materialized (select public.current_company_id() as company_id,(now() at time zone 'Europe/Istanbul')::date as today),
records as materialized (select m.*, row_number() over(partition by m.customer_id,m.product_id,case when m.product_id is null then lower(m.product_name) else '' end order by m.performed_at desc,m.id desc) as rn from public.customer_maintenance_records m join ctx on m.company_id=ctx.company_id),
blocked as materialized (select b.customer_id from public.motus_customer_blacklist b join ctx on b.company_id=ctx.company_id),
callbacks as materialized (select f.customer_id from public.motus_card_callbacks f),
openjobs as materialized (select distinct s.customer_id from public.service_requests s join ctx on s.company_id=ctx.company_id where s.status in ('pending','assigned','in_progress'))
select jsonb_build_object('id',m.id,'customer_id',m.customer_id,'product_name',m.product_name,'performed_at',m.performed_at,'next_maintenance_date',m.next_maintenance_date,'notes',m.notes,
'customers',jsonb_build_object('full_name',c.full_name,'phone',c.phone,'email',c.email,'city',c.city,'district',c.district,'neighborhood',c.neighborhood,'address',c.address,'notes',c.notes,'is_active',c.is_active),
'products',jsonb_build_object('name',coalesce(p.name,m.product_name),'maintenance_months',coalesce(p.maintenance_months,0)))
from ctx join records m on m.company_id=ctx.company_id
join public.customers c on c.id=m.customer_id and c.company_id=ctx.company_id and c.deleted_at is null
left join public.products p on p.id=m.product_id and p.company_id=ctx.company_id
where m.next_maintenance_date <= ctx.today+greatest(0,least(p_days,3650)) and m.follow_up_lead_id is null
and (p_overdue or m.next_maintenance_date>=ctx.today)
and (not p_hide_zero or coalesce(p.maintenance_months,0)>0)
and (p_customer_state='all' or (p_customer_state='active' and c.is_active) or (p_customer_state='passive' and not c.is_active))
and (p_date_state='all' or (p_date_state='overdue' and m.next_maintenance_date<ctx.today) or (p_date_state='today' and m.next_maintenance_date=ctx.today) or (p_date_state='upcoming' and m.next_maintenance_date>ctx.today))
and (p_search='' or concat_ws(' ',c.full_name,c.phone,c.address,p.name,m.product_name) ilike '%'||p_search||'%')
and not exists(select 1 from blocked b where b.customer_id=c.id)
and not exists(select 1 from callbacks f where f.customer_id=c.id)
and not exists(select 1 from openjobs s where s.customer_id=c.id)
and (not p_latest or m.rn=1)
order by m.next_maintenance_date,m.id limit greatest(1,least(p_limit,250)) offset greatest(p_offset,0)
$$;
