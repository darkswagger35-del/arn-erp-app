CREATE OR REPLACE FUNCTION public.motus_workspace_directory(p jsonb)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
with ctx as materialized(select public.current_company_id() co,(now() at time zone 'Europe/Istanbul')::date today),
hist_source as (select m.customer_id,m.performed_at,max(m.next_maintenance_date) next_day,string_agg(distinct coalesce(m.product_name,pr.name),' + ') product from public.customer_maintenance_records m join ctx on m.company_id=ctx.co left join public.products pr on pr.id=m.product_id and pr.company_id=ctx.co where m.service_id is null group by 1,2
union all
select s.customer_id,(s.completed_at at time zone 'Europe/Istanbul')::date, max(m.next_maintenance_date), string_agg(distinct i.product_name, ' + ') from public.services s join ctx on s.company_id=ctx.co left join public.service_items i on i.service_id=s.id and i.company_id=s.company_id left join public.customer_maintenance_records m on m.service_id=s.id and m.company_id=s.company_id group by 1,2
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
notes as materialized(select distinct on(n.customer_id) n.customer_id,n.author_name,n.body from public.motus_customer_notes n join ctx on n.company_id=ctx.co where n.removed_at is null and n.kind='note' order by n.customer_id,n.created_at desc,n.id desc),
linked_leads as materialized(select distinct on(l.customer_id) l.customer_id,l.note,l.outcome_code,l.status,l.follow_up_at,coalesce(l.last_contacted_at,l.updated_at,l.created_at) created_at,p.full_name author_name
from public.secretary_leads l join ctx on l.company_id=ctx.co left join public.profiles p on p.id=l.secretary_id and p.company_id=ctx.co where l.customer_id is not null order by l.customer_id,coalesce(l.last_contacted_at,l.updated_at,l.created_at) desc,l.id desc),
note_calls as materialized(select distinct on(n.customer_id) n.customer_id,n.outcome,n.follow_up_date,n.created_at from public.motus_customer_notes n join ctx on n.company_id=ctx.co where n.removed_at is null and n.outcome is not null order by n.customer_id,n.created_at desc,n.id desc),
calls as materialized(select * from note_calls union all select l.customer_id,case when l.outcome_code='call_later' then 'later' when l.status='unanswered' then 'unanswered' when l.status in ('won','closed') then 'contacted' else 'contacted' end,(l.follow_up_at at time zone 'Europe/Istanbul')::date,l.created_at from linked_leads l where not exists(select 1 from note_calls n where n.customer_id=l.customer_id) and (l.follow_up_at is not null or l.status in ('unanswered','won','closed'))),
last_completion as materialized(select customer_id,max(updated_at) recorded_at from public.service_requests s join ctx on s.company_id=ctx.co where s.status='completed' group by customer_id),
open_jobs as materialized(select s.customer_id,max(s.created_at) opened_at from public.service_requests s join ctx on s.company_id=ctx.co where s.status in ('pending','approved','assigned','in_progress','deferred') group by s.customer_id),
base as materialized(select c.id,c.full_name,c.phone,c.district,c.city,c.is_active,h.product,h.performed_at,coalesce(f.follow_up_date,h.next_day) due,coalesce(n.author_name,l.author_name) author_name,coalesce(n.body,nullif(trim(l.note),''),c.notes) note,b.reason,
b.customer_id is not null blocked,
case when b.customer_id is not null then 'Kara liste'
 when not c.is_active or f.outcome in ('wrong_number','do_not_call') then 'Kapandı'
 when j.customer_id is not null and (f.created_at is null or f.created_at<=j.opened_at) then 'Randevu var'
 when f.follow_up_date>ctx.today then 'İleri tarihli'
 when f.follow_up_date=ctx.today then 'Bugün aranacak'
 when f.follow_up_date<ctx.today then 'Geciken'
 when j.customer_id is not null then 'Randevu var'
 when f.outcome='unanswered' and (h.next_day is null or (f.created_at at time zone 'Europe/Istanbul')::date>=coalesce(h.performed_at,date '1900-01-01')) then 'Cevapsız'
 when f.outcome in ('contacted','maintained') and (f.created_at at time zone 'Europe/Istanbul')::date>=coalesce(h.next_day,ctx.today) then 'Görüşüldü'
 when h.next_day=ctx.today then 'Bugün aranacak'
 when h.next_day<ctx.today then 'Geciken'
 when h.next_day<=ctx.today+10 then 'Bakımı yaklaşan'
 else 'Aktif' end state
from public.customers c join ctx on c.company_id=ctx.co left join lastjob h on h.customer_id=c.id left join notes n on n.customer_id=c.id left join linked_leads l on l.customer_id=c.id left join last_completion lc on lc.customer_id=c.id left join calls f on f.customer_id=c.id and (lc.recorded_at is null or f.created_at>lc.recorded_at) and (h.performed_at is null or (f.created_at at time zone 'Europe/Istanbul')::date>=h.performed_at) left join open_jobs j on j.customer_id=c.id left join public.motus_customer_blacklist b on b.customer_id=c.id and b.company_id=c.company_id where c.deleted_at is null and (select public.current_user_role()) in ('manager','admin','secretary')),
filtered as materialized(select * from base where (coalesce(p->>'q','')='' or full_name ilike '%'||(p->>'q')||'%' or note ilike '%'||(p->>'q')||'%' or author_name ilike '%'||(p->>'q')||'%' or (regexp_replace(p->>'q','[^0-9]','','g')<>'' and regexp_replace(phone,'[^0-9]','','g') like '%'||regexp_replace(p->>'q','[^0-9]','','g')||'%'))
and (p->>'region'='' or district=p->>'region') and (p->>'product'='' or product ilike '%'||(p->>'product')||'%') and (p->>'state'='' or state=p->>'state') 
and (p->>'start' is null or performed_at>=(p->>'start')::date) and (p->>'end' is null or performed_at<=(p->>'end')::date))
select jsonb_build_object('rows',(select jsonb_agg(t) from (select * from filtered order by case when p->>'state' in ('İleri tarihli','Bugün aranacak','Geciken','Bakımı yaklaşan') then due end,full_name,id limit 50 offset greatest(0,(p->>'offset')::int)) t),'total',(select count(*) from filtered),'catalog',(select array_agg(distinct product order by product) from base where product is not null and product<>''),'regions',array_agg(distinct district order by district) filter(where district is not null and district<>''),'counts',jsonb_build_array(count(*),count(*) filter(where state='Bugün aranacak'),count(*) filter(where state='Geciken'),count(*) filter(where state='Bakımı yaklaşan'),count(*) filter(where state='Cevapsız'),count(*) filter(where state='İleri tarihli'),count(*) filter(where state='Kara liste'),count(*) filter(where state='Kapandı'))) from base
$function$;

-- Read-only historical linked lead notes, scoped to same company. Unlinked
-- applications are not converted into customer records.
create or replace function public.motus_linked_lead_notes(p_customer uuid) returns jsonb
language sql stable security definer set search_path='' as $$
select coalesce(jsonb_agg(jsonb_build_object('id',l.id,'kind','note','body',coalesce(nullif(trim(l.note),''),''),'author_name',coalesce(p.full_name,'Personel'),'created_at',coalesce(l.last_contacted_at,l.updated_at,l.created_at),'outcome',case when l.outcome_code='call_later' then 'later' when l.status='unanswered' then 'unanswered' when l.status in ('won','closed') then 'contacted' else null end,'follow_up_date',(l.follow_up_at at time zone 'Europe/Istanbul')::date,'legacy',true) order by coalesce(l.last_contacted_at,l.updated_at,l.created_at) desc),'[]'::jsonb)
from public.secretary_leads l left join public.profiles p on p.id=l.secretary_id and p.company_id=l.company_id where l.customer_id=p_customer and l.company_id=public.current_company_id() and public.is_current_user_active() and public.current_user_role() in ('manager','admin','secretary');
$$;
revoke all on function public.motus_linked_lead_notes(uuid) from public,anon;
grant execute on function public.motus_linked_lead_notes(uuid) to authenticated;
