alter table public.motus_customer_notes add column removed_at timestamptz;
grant update(removed_at,kind) on public.motus_customer_notes to authenticated;
alter policy motus_notes_edit on public.motus_customer_notes using (removed_at is null and company_id=(select public.current_company_id()) and (select public.current_user_role()) in ('manager','admin','secretary') and (select public.is_current_user_active())) with check(company_id=(select public.current_company_id()) and (select public.current_user_role()) in ('manager','admin','secretary') and (select public.is_current_user_active()));
create or replace view public.motus_card_callbacks with(security_invoker=true) as  SELECT n.company_id,
    n.customer_id,
    n.id,
    n.author_name,
    n.body,
    n.outcome,
    n.follow_up_date,
    c.full_name,
    c.phone
   FROM (( SELECT DISTINCT ON (motus_customer_notes.company_id, motus_customer_notes.customer_id) motus_customer_notes.company_id,
            motus_customer_notes.customer_id,
            motus_customer_notes.id,
            motus_customer_notes.author_name,
            motus_customer_notes.body,
            motus_customer_notes.outcome,
            motus_customer_notes.follow_up_date
           FROM motus_customer_notes
          WHERE motus_customer_notes.removed_at is null AND ((motus_customer_notes.company_id = ( SELECT current_company_id() AS current_company_id)) AND (motus_customer_notes.outcome IS NOT NULL))
          ORDER BY motus_customer_notes.company_id, motus_customer_notes.customer_id, motus_customer_notes.created_at DESC, motus_customer_notes.id DESC) n
     JOIN customers c ON (((c.id = n.customer_id) AND (c.company_id = n.company_id) AND (c.deleted_at IS NULL) AND c.is_active)))
  WHERE ((n.follow_up_date IS NOT NULL) AND (NOT (EXISTS ( SELECT 1
           FROM motus_customer_blacklist b
          WHERE ((b.company_id = n.company_id) AND (b.customer_id = n.customer_id))))));
alter table public.service_requests add column appointment_message text,add column appointment_slot text;
create function public.motus_intake(p jsonb) returns uuid language plpgsql security invoker set search_path='' as $$
declare co uuid:=public.current_company_id(); cid uuid:=nullif(p->>'id','')::uuid; tel text:=right(regexp_replace(p->>'phone','[^0-9]','','g'),10); parts jsonb; total numeric:=(p->>'price')::numeric;
begin
if co is null or public.current_user_role() not in ('admin','manager','secretary') or not public.is_current_user_active() then raise exception 'Yetki yok';end if;
if cid is null then
 if length(tel)<>10 or coalesce(trim(p->>'name'),'')='' or coalesce(trim(p->>'address'),'')='' then raise exception 'Bilgiler eksik'; end if;
 perform pg_advisory_xact_lock(hashtext(co::text||tel));
 if exists(select from public.customers where company_id=co and deleted_at is null and right(regexp_replace(phone,'[^0-9]','','g'),10)=tel) then raise exception 'DUPLICATE_PHONE';end if;
 insert into public.customers(company_id,created_by,full_name,phone,city,district,address,customer_type,is_active,registration_date)
 values(co,auth.uid(),trim(p->>'name'),'0'||tel,p->>'city',p->>'district',p->>'address','individual',true,(now() at time zone 'Europe/Istanbul')::date) returning id into cid;
elsif not exists(select from public.customers where company_id=co and id=cid and deleted_at is null) then raise exception 'Müşteri bulunamadı';end if;
if (p->>'job')::boolean then
select jsonb_agg(jsonb_build_object('product_id',pr.id,'product_name',pr.name,'quantity',1,'unit_price',case when i=1 then total else 0 end,'line_total',case when i=1 then total else 0 end) order by i) into parts from jsonb_array_elements_text(p->'products') with ordinality as a(pid,i) join public.products pr on pr.id=pid::uuid and pr.company_id=co and pr.is_active;
if parts is null or jsonb_array_length(parts)<>jsonb_array_length(p->'products') or total is null or total<0 or p->>'date' is null then raise exception 'İş bilgileri eksik';end if;
insert into public.service_requests(company_id,customer_id,created_by,service_type,planned_date,price,status,description,appointment_message,appointment_slot,planned_items,planned_product_id,planned_product_name,planned_quantity,planned_unit_price) values(co,cid,auth.uid(),p->>'type',(p->>'date')::timestamptz,total,'pending',p->>'internal',p->>'message',p->>'slot',parts,(parts->0->>'product_id')::uuid,parts->0->>'product_name',1,total);
end if;return cid;end$$;
revoke all on function public.motus_intake(jsonb) from public,anon;
grant execute on function public.motus_intake(jsonb) to authenticated;
create function public.motus_directory(p jsonb) returns jsonb language sql stable security invoker set search_path='' as $$
with ctx as materialized(select public.current_company_id() co,(now() at time zone 'Europe/Istanbul')::date today),
hist as materialized(select m.customer_id,m.performed_at,max(m.next_maintenance_date) next_day,string_agg(distinct coalesce(m.product_name,pr.name),' + ') product from public.customer_maintenance_records m join ctx on m.company_id=ctx.co left join public.products pr on pr.id=m.product_id and pr.company_id=ctx.co group by 1,2),
lastjob as (select distinct on(customer_id) * from hist order by customer_id,performed_at desc nulls last),
notes as materialized(select distinct on(n.customer_id) n.customer_id,n.author_name,n.body,n.outcome from public.motus_customer_notes n join ctx on n.company_id=ctx.co where n.removed_at is null order by n.customer_id,n.created_at desc,n.id desc),
base as materialized(select c.id,c.full_name,c.phone,c.district,c.city,c.is_active,h.product,h.performed_at,coalesce(f.follow_up_date,h.next_day) due,n.author_name,coalesce(n.body,left(trim(regexp_replace(coalesce(c.notes,''),'(MEHMET kaynak müşteri|Bakım periyodu:|[|] Kaynak:)[^\n]*','','gi')),500)) note,
b.customer_id is not null blocked,exists(select from public.secretary_leads l where l.company_id=ctx.co and l.customer_id=c.id) ad,
case when b.customer_id is not null then 'Kara liste' when not c.is_active then 'Pasif' when f.follow_up_date>ctx.today then 'İleri tarihli' when f.follow_up_date<=ctx.today then 'Arama zamanı geldi' when n.outcome='unanswered' then 'Ulaşılamayan' when h.next_day<=ctx.today then 'Arama zamanı geldi' else 'Aktif' end state
from public.customers c join ctx on c.company_id=ctx.co left join lastjob h on h.customer_id=c.id left join notes n on n.customer_id=c.id left join public.motus_card_callbacks f on f.customer_id=c.id left join public.motus_customer_blacklist b on b.customer_id=c.id and b.company_id=c.company_id where c.deleted_at is null and (select public.current_user_role()) in ('manager','admin','secretary')),
filtered as materialized(select * from base where (p->>'q'='' or full_name ilike '%'||(p->>'q')||'%' or (regexp_replace(p->>'q','[^0-9]','','g')<>'' and regexp_replace(phone,'[^0-9]','','g') like '%'||regexp_replace(p->>'q','[^0-9]','','g')||'%'))
and (p->>'region'='' or district=p->>'region') and (p->>'product'='' or product ilike '%'||(p->>'product')||'%') and (p->>'state'='' or state=p->>'state') and (p->>'type'='' or ad=(p->>'type'='Reklam'))
and (p->>'start' is null or performed_at>=(p->>'start')::date) and (p->>'end' is null or performed_at<=(p->>'end')::date))
select jsonb_build_object('rows',(select jsonb_agg(t) from (select * from filtered order by full_name,id limit 50 offset greatest(0,(p->>'offset')::int)) t),'total',(select count(*) from filtered),'regions',array_agg(distinct district order by district) filter(where district is not null and district<>''),'counts',jsonb_build_array(count(*) filter(where not ad),count(*) filter(where ad),count(*) filter(where blocked),count(*) filter(where state='Arama zamanı geldi'),count(*) filter(where state='Ulaşılamayan'),count(*) filter(where state='İleri tarihli'))) from base
$$;
revoke all on function public.motus_directory(jsonb) from public,anon;
grant execute on function public.motus_directory(jsonb) to authenticated;
create function public.motus_technicians() returns table(id uuid,full_name text) language sql stable security definer set search_path='' as $$
select t.id,t.full_name::text from public.profiles t join public.profiles me on me.company_id=t.company_id where me.id=auth.uid() and me.role in ('manager','admin','secretary') and me.is_active and me.deleted_at is null and t.role='technician' and t.is_active and t.deleted_at is null order by t.full_name $$;
revoke all on function public.motus_technicians() from public,anon;
grant execute on function public.motus_technicians() to authenticated;
create view public.motus_job_pool with(security_invoker=true) as
select s.id,s.customer_id,c.full_name,c.phone,c.city,c.district,c.address,s.created_by,s.created_by_name_snapshot staff,s.assigned_technician_id tech,s.assigned_technician_name_snapshot technician,s.price,s.service_type,s.planned_product_name product,s.planned_items,s.status,s.planned_date,s.created_at,s.updated_at,s.appointment_slot,s.appointment_message,s.description from public.service_requests s join public.customers c on c.id=s.customer_id and c.company_id=s.company_id where s.company_id=(select public.current_company_id()) and (select public.current_user_role()) in ('manager','secretary','admin') and s.status<>'cancelled' and c.deleted_at is null;
revoke all on public.motus_job_pool from public,anon;
grant select on public.motus_job_pool to authenticated;