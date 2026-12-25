create or replace function public.motus_directory(p jsonb) returns jsonb language sql stable security invoker set search_path='' as $$
with ctx as materialized(select public.current_company_id() co,(now() at time zone 'Europe/Istanbul')::date today),
hist_source as (select m.customer_id,m.performed_at,max(m.next_maintenance_date) next_day,string_agg(distinct coalesce(m.product_name,pr.name),' + ') product from public.customer_maintenance_records m join ctx on m.company_id=ctx.co left join public.products pr on pr.id=m.product_id and pr.company_id=ctx.co group by 1,2
union all
select s.customer_id, (coalesce(s.completed_at,s.planned_date,s.created_at) at time zone 'Europe/Istanbul')::date,
max(case when pr.maintenance_months>0 then ((coalesce(s.completed_at,s.planned_date,s.created_at) at time zone 'Europe/Istanbul')::date+make_interval(months=>pr.maintenance_months))::date end),
string_agg(distinct coalesce(nullif(item->>'product_name',''),s.planned_product_name,pr.name),' + ')
from public.service_requests s join ctx on s.company_id=ctx.co
left join lateral jsonb_array_elements(case when jsonb_typeof(s.planned_items)='array' and jsonb_array_length(s.planned_items)>0 then s.planned_items else jsonb_build_array(jsonb_build_object('product_id',s.planned_product_id,'product_name',s.planned_product_name)) end) item on true
left join public.products pr on pr.company_id=s.company_id and pr.id::text=item->>'product_id'
where s.status='completed' and not exists(select 1 from public.services v where v.company_id=s.company_id and v.service_request_id=s.id) group by 1,2),
hist as materialized(select customer_id,performed_at,max(next_day) next_day,string_agg(distinct product,' + ') product from hist_source group by 1,2),
lastjob as (select distinct on(customer_id) * from hist order by customer_id,performed_at desc nulls last),
notes as materialized(select distinct on(n.customer_id) n.customer_id,n.author_name,n.body,n.outcome from public.motus_customer_notes n join ctx on n.company_id=ctx.co where n.removed_at is null order by n.customer_id,n.created_at desc,n.id desc),
base as materialized(select c.id,c.full_name,c.phone,c.district,c.city,c.is_active,h.product,h.performed_at,coalesce(f.follow_up_date,h.next_day) due,n.author_name,coalesce(n.body,c.notes) note,b.reason,
b.customer_id is not null blocked,exists(select from public.secretary_leads l where l.company_id=ctx.co and l.customer_id=c.id) ad,
case when b.customer_id is not null then 'Kara liste' when not c.is_active then 'Pasif' when f.follow_up_date>ctx.today then 'İleri tarihli' when n.outcome='unanswered' then 'Ulaşılamayan' when f.follow_up_date<=ctx.today then 'Arama zamanı geldi' when h.next_day<=ctx.today then 'Arama zamanı geldi' else 'Aktif' end state
from public.customers c join ctx on c.company_id=ctx.co left join lastjob h on h.customer_id=c.id left join notes n on n.customer_id=c.id left join public.motus_card_callbacks f on f.customer_id=c.id left join public.motus_customer_blacklist b on b.customer_id=c.id and b.company_id=c.company_id where c.deleted_at is null and (select public.current_user_role()) in ('manager','admin','secretary')),
filtered as materialized(select * from base where (p->>'q'='' or full_name ilike '%'||(p->>'q')||'%' or (regexp_replace(p->>'q','[^0-9]','','g')<>'' and regexp_replace(phone,'[^0-9]','','g') like '%'||regexp_replace(p->>'q','[^0-9]','','g')||'%'))
and (p->>'region'='' or district=p->>'region') and (p->>'product'='' or product ilike '%'||(p->>'product')||'%') and (p->>'state'='' or state=p->>'state') and (p->>'type'='' or (not blocked and is_active and ad=(p->>'type'='Reklam')))
and (p->>'start' is null or performed_at>=(p->>'start')::date) and (p->>'end' is null or performed_at<=(p->>'end')::date))
select jsonb_build_object('rows',(select jsonb_agg(t) from (select * from filtered order by case when p->>'state' in ('İleri tarihli','Arama zamanı geldi') then due end,full_name,id limit 50 offset greatest(0,(p->>'offset')::int)) t),'total',(select count(*) from filtered),'catalog',(select array_agg(distinct product order by product) from base where product is not null and product<>''),'regions',array_agg(distinct district order by district) filter(where district is not null and district<>''),'counts',jsonb_build_array(count(*) filter(where not ad and not blocked and is_active),count(*) filter(where ad and not blocked and is_active),count(*) filter(where blocked),count(*) filter(where state='Arama zamanı geldi'),count(*) filter(where state='Ulaşılamayan'),count(*) filter(where state='İleri tarihli'))) from base
$$;
create or replace view public.motus_missed_calls with(security_invoker=true) as
select n.customer_id,c.full_name,c.phone,n.body,n.author_name,n.outcome,n.follow_up_date from
(select distinct on (customer_id) * from public.motus_customer_notes where removed_at is null and outcome is not null and company_id=(select public.current_company_id()) order by customer_id,created_at desc,id desc) n join public.customers c on n.customer_id=c.id and n.company_id=c.company_id
where n.outcome='unanswered' and c.deleted_at is null and c.is_active and not exists(select from public.motus_customer_blacklist b where b.customer_id=c.id and b.company_id=c.company_id);
revoke all on public.motus_missed_calls from public,anon;
grant select on public.motus_missed_calls to authenticated;
create or replace function public.motus_change_job_status(p_id uuid,p_expected timestamptz,p_status text,p_date timestamptz default null) returns void
language plpgsql security definer set search_path='' as $$
declare j public.service_requests%rowtype; co uuid:=public.current_company_id(); begin
 if co is null or not public.is_current_user_active() or coalesce(public.current_user_role(),'') not in ('admin','manager','secretary') then raise exception 'Yetki yok'; end if;
 if p_status is null or p_status not in ('pending','completed','could_not_complete','deferred') then raise exception 'Geçersiz durum';end if;
 select * into j from public.service_requests where id=p_id and company_id=co for update;
 if not found or j.status='cancelled' or j.updated_at is distinct from p_expected then raise exception 'Güncel kaydı kontrol edin';end if;
 if exists(select 1 from public.services where service_request_id=p_id and company_id=co) then raise exception 'Bu servis muhasebe ve stok işlemleriyle kapatılmış. Servis kaydından düzenleyin.';end if;
 if p_status='deferred' and p_date is null then raise exception 'Yeni randevu tarihi gerekli';end if;
 update public.service_requests set status=case when p_status='pending' and j.assigned_technician_id is not null then 'assigned' else p_status end,
 updated_at=clock_timestamp(),completed_at=case when p_status='completed' then now() else null end,
 planned_date=case when p_status='deferred' then p_date else planned_date end,
 route_order=null,route_plan_date=null where id=p_id and company_id=co;
end $$;
revoke all on function public.motus_change_job_status(uuid,timestamptz,text,timestamptz) from public,anon;
grant execute on function public.motus_change_job_status(uuid,timestamptz,text,timestamptz) to authenticated;
create or replace function public.motus_set_blacklist(p_customer uuid,p_block boolean,p_reason text default null) returns void
language plpgsql security invoker set search_path='' as $$
declare co uuid:=public.current_company_id(); begin
 if co is null or not public.is_current_user_active() or coalesce(public.current_user_role(),'') not in ('admin','manager','secretary') then raise exception 'Yetki yok'; end if;
 if not exists(select 1 from public.customers where id=p_customer and company_id=co and deleted_at is null) then raise exception 'Müşteri bulunamadı';end if;
 if p_block then
 insert into public.motus_customer_blacklist(company_id,customer_id,reason) values(co,p_customer,coalesce(nullif(btrim(p_reason),''),'Aranmayacak')) on conflict do nothing;
 else
 delete from public.motus_customer_blacklist where customer_id=p_customer and company_id=co;
 if found then update public.customers set is_active=true,updated_at=now() where id=p_customer and company_id=co and not is_active; end if;
 end if;
end $$;
revoke all on function public.motus_set_blacklist(uuid,boolean,text) from public,anon;
grant execute on function public.motus_set_blacklist(uuid,boolean,text) to authenticated;
