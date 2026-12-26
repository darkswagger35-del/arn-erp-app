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
calls as materialized(select distinct on(n.customer_id) n.customer_id,n.outcome,n.follow_up_date,n.created_at from public.motus_customer_notes n join ctx on n.company_id=ctx.co where n.removed_at is null and n.outcome is not null order by n.customer_id,n.created_at desc,n.id desc),
open_jobs as materialized(select distinct s.customer_id from public.service_requests s join ctx on s.company_id=ctx.co where s.status in ('pending','approved','assigned','in_progress','deferred')),
base as materialized(select c.id,c.full_name,c.phone,c.district,c.city,c.is_active,h.product,h.performed_at,coalesce(f.follow_up_date,h.next_day) due,n.author_name,coalesce(n.body,c.notes) note,b.reason,
b.customer_id is not null blocked,
case when b.customer_id is not null then 'Kara liste'
 when not c.is_active or f.outcome in ('wrong_number','do_not_call') then 'Kapandı'
 when j.customer_id is not null then 'Randevu var'
 when f.follow_up_date>ctx.today then 'İleri tarihli'
 when f.follow_up_date=ctx.today then 'Bugün aranacak'
 when f.follow_up_date<ctx.today then 'Geciken'
 when f.outcome='unanswered' and (h.next_day is null or (f.created_at at time zone 'Europe/Istanbul')::date>=coalesce(h.performed_at,date '1900-01-01')) then 'Cevapsız'
 when f.outcome in ('contacted','maintained') and (f.created_at at time zone 'Europe/Istanbul')::date>=coalesce(h.next_day,ctx.today) then 'Görüşüldü'
 when h.next_day=ctx.today then 'Bugün aranacak'
 when h.next_day<ctx.today then 'Geciken'
 when h.next_day<=ctx.today+10 then 'Bakımı yaklaşan'
 else 'Aktif' end state
from public.customers c join ctx on c.company_id=ctx.co left join lastjob h on h.customer_id=c.id left join notes n on n.customer_id=c.id left join calls f on f.customer_id=c.id and (h.performed_at is null or (f.created_at at time zone 'Europe/Istanbul')::date>=h.performed_at) left join open_jobs j on j.customer_id=c.id left join public.motus_customer_blacklist b on b.customer_id=c.id and b.company_id=c.company_id where c.deleted_at is null and (select public.current_user_role()) in ('manager','admin','secretary')),
filtered as materialized(select * from base where (coalesce(p->>'q','')='' or full_name ilike '%'||(p->>'q')||'%' or note ilike '%'||(p->>'q')||'%' or author_name ilike '%'||(p->>'q')||'%' or (regexp_replace(p->>'q','[^0-9]','','g')<>'' and regexp_replace(phone,'[^0-9]','','g') like '%'||regexp_replace(p->>'q','[^0-9]','','g')||'%'))
and (p->>'region'='' or district=p->>'region') and (p->>'product'='' or product ilike '%'||(p->>'product')||'%') and (p->>'state'='' or state=p->>'state') 
and (p->>'start' is null or performed_at>=(p->>'start')::date) and (p->>'end' is null or performed_at<=(p->>'end')::date))
select jsonb_build_object('rows',(select jsonb_agg(t) from (select * from filtered order by case when p->>'state' in ('İleri tarihli','Bugün aranacak','Geciken','Bakımı yaklaşan') then due end,full_name,id limit 50 offset greatest(0,(p->>'offset')::int)) t),'total',(select count(*) from filtered),'catalog',(select array_agg(distinct product order by product) from base where product is not null and product<>''),'regions',array_agg(distinct district order by district) filter(where district is not null and district<>''),'counts',jsonb_build_array(count(*),count(*) filter(where state='Bugün aranacak'),count(*) filter(where state='Geciken'),count(*) filter(where state='Bakımı yaklaşan'),count(*) filter(where state='Cevapsız'),count(*) filter(where state='İleri tarihli'),count(*) filter(where state='Kara liste'),count(*) filter(where state='Kapandı'))) from base
$function$;
revoke all on function public.motus_workspace_directory(jsonb) from public,anon;
grant execute on function public.motus_workspace_directory(jsonb) to authenticated;

create index if not exists motus_notes_company_latest_idx on public.motus_customer_notes(company_id,customer_id,created_at desc,id desc) where removed_at is null;
create index if not exists motus_requests_company_status_idx on public.service_requests(company_id,status,customer_id);
create index if not exists motus_maintenance_company_customer_idx on public.customer_maintenance_records(company_id,customer_id,performed_at desc);
create index if not exists motus_services_company_customer_idx on public.services(company_id,customer_id,completed_at desc);
create index if not exists motus_items_service_company_idx on public.service_items(service_id,company_id);

create table if not exists public.motus_job_results (
 job_id uuid primary key references public.service_requests(id) on delete cascade,
 company_id uuid not null references public.companies(id) on delete cascade,
 original_plan jsonb not null,
 result_status text not null check(result_status in ('pending','completed','could_not_complete','deferred')),
 actual_type text, note text, performed_on date, recorded_by uuid not null references public.profiles(id),
 recorded_at timestamptz not null default now()
);
alter table public.motus_job_results enable row level security;
revoke all on public.motus_job_results from anon,authenticated;
CREATE OR REPLACE FUNCTION public.motus_record_completed_internal(p_service_request_id uuid, p_work_description text, p_service_amount numeric, p_extra_amount numeric, p_collected_amount numeric, p_payment_method text, p_items jsonb, p_performed_on date)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  uid uuid := auth.uid();
  user_role text;
  profile_company_id uuid;
  cid uuid;
  request_row public.service_requests%rowtype;
  vehicle_warehouse_id uuid;
  service_id uuid;
  item jsonb;
  v_product_id uuid;
  product_name_value text;
  maintenance_months_value integer;
  qty numeric(12,2);
  unit_price numeric(12,2);
  available_qty numeric(12,2);
  product_total numeric(12,2) := 0;
  service_amount numeric(12,2) := greatest(coalesce(p_service_amount, 0), 0);
  extra_amount numeric(12,2) := greatest(coalesce(p_extra_amount, 0), 0);
  total_amount_value numeric(12,2);
  collected numeric(12,2) := greatest(coalesce(p_collected_amount, 0), 0);
  payment_status_value text;
  secretary_value uuid;
  v_auto_stock boolean := true;
  v_allow_negative boolean := false;
  v_require_payment boolean := false;
  v_allow_partial boolean := true;
  v_calc_maintenance boolean := true;
  v_enabled_payment_methods text[] := array['cash','card','transfer','open_account']::text[];
  v_payment_method text := coalesce(nullif(p_payment_method, ''), 'cash');
begin
  if uid is null then raise exception 'Oturum bilgisi bulunamadı.'; end if;

  select role::text, company_id
  into user_role, profile_company_id
  from public.profiles
  where id = uid;

  select * into request_row
  from public.service_requests
  where id = p_service_request_id
  for update;

  if not found or request_row.company_id is distinct from profile_company_id or profile_company_id is null or not public.is_current_user_active() then raise exception 'Servis talebi bulunamadı.'; end if;
  cid := coalesce(request_row.company_id, profile_company_id);

  select
    coalesce(auto_decrease_stock_on_service, true),
    coalesce(allow_negative_stock, false),
    coalesce(require_payment_to_complete_service, false),
    coalesce(allow_partial_payment, true),
    coalesce(calculate_maintenance_from_product, true),
    coalesce(enabled_payment_methods, array['cash','card','transfer','open_account']::text[])
  into
    v_auto_stock,
    v_allow_negative,
    v_require_payment,
    v_allow_partial,
    v_calc_maintenance,
    v_enabled_payment_methods
  from public.company_app_settings
  where company_id = cid;

  v_auto_stock := coalesce(v_auto_stock,true); v_allow_negative := coalesce(v_allow_negative,false); v_require_payment := coalesce(v_require_payment,false); v_allow_partial := coalesce(v_allow_partial,true); v_calc_maintenance := coalesce(v_calc_maintenance,true); v_enabled_payment_methods := coalesce(v_enabled_payment_methods,array['cash','card','transfer','open_account']::text[]);
  if not (v_payment_method = any(v_enabled_payment_methods)) then
    raise exception 'Seçilen ödeme yöntemi firma ayarlarında kapalı.';
  end if;

  if user_role = 'technician'
     and request_row.assigned_technician_id is distinct from uid then
    raise exception 'Bu servis size atanmadı.';
  end if;
  if user_role not in ('technician', 'manager', 'admin', 'secretary') then
    raise exception 'Bu işlemi tamamlamak için yetkiniz bulunmuyor.';
  end if;
  if exists(select 1 from public.services where company_id=cid and service_request_id=request_row.id) then
    raise exception 'Bu servis daha önce tamamlanmış.';
  end if;
  if request_row.assigned_technician_id is null then
    raise exception 'Servise teknisyen atanmadı.';
  end if;

  if v_auto_stock then
    select id into vehicle_warehouse_id
    from public.warehouses
    where company_id = cid
      and type = 'vehicle'
      and assigned_technician_id = request_row.assigned_technician_id
      and is_active
    order by created_at
    limit 1;
  end if;

  for item in
    select * from jsonb_array_elements(coalesce(p_items, '[]'::jsonb))
  loop
    v_product_id := nullif(item->>'product_id', '')::uuid;
    qty := coalesce((item->>'quantity')::numeric, 0);
    unit_price := greatest(coalesce((item->>'unit_price')::numeric, 0), 0);

    if v_product_id is null or qty <= 0 then
      raise exception 'Ürün ve miktar geçersiz.';
    end if;

    select name into product_name_value
    from public.products
    where id = v_product_id and company_id = cid and is_active;

    if product_name_value is null then
      raise exception 'Aktif ürün bulunamadı.';
    end if;

    if v_auto_stock then
      if vehicle_warehouse_id is null then
        raise exception 'Teknisyen araç deposu bulunamadı.';
      end if;

      select quantity into available_qty
      from public.warehouse_stocks
      where warehouse_id = vehicle_warehouse_id
        and product_id = v_product_id
      for update;

      if not v_allow_negative and coalesce(available_qty, 0) < qty then
        raise exception '% için araç stoğu yetersiz.', product_name_value;
      end if;
    end if;

    product_total := product_total + qty * unit_price;
  end loop;

  total_amount_value := service_amount + extra_amount + product_total;

  if collected > total_amount_value then
    raise exception 'Tahsilat toplam tutardan fazla olamaz.';
  end if;
  if v_require_payment and total_amount_value > 0 and collected <= 0 then
    raise exception 'Firma ayarına göre servis kapatmak için tahsilat zorunludur.';
  end if;
  if not v_allow_partial
     and collected > 0
     and collected < total_amount_value then
    raise exception 'Firma ayarına göre kısmi ödeme kabul edilmiyor.';
  end if;

  insert into public.services(
    company_id, service_request_id, customer_id, technician_id,
    work_description, product_total, labor_amount, discount_amount,
    total_amount, collected_amount, payment_method, completed_at
  ) values (
    cid, request_row.id, request_row.customer_id,
    request_row.assigned_technician_id,
    coalesce(
      nullif(btrim(p_work_description), ''),
      coalesce(request_row.description, 'Servis tamamlandı')
    ),
    product_total, service_amount + extra_amount, 0,
    total_amount_value, collected, v_payment_method, (p_performed_on::timestamp + interval '12 hours') at time zone 'Europe/Istanbul'
  ) returning id into service_id;

  select case
    when p.role::text = 'secretary' then request_row.created_by
    else c.created_by
  end
  into secretary_value
  from public.customers c
  left join public.profiles p on p.id = request_row.created_by
  where c.id = request_row.customer_id;

  for item in
    select * from jsonb_array_elements(coalesce(p_items, '[]'::jsonb))
  loop
    v_product_id := (item->>'product_id')::uuid;
    qty := (item->>'quantity')::numeric;
    unit_price := greatest(coalesce((item->>'unit_price')::numeric, 0), 0);

    select name, coalesce(maintenance_months, 0)
    into product_name_value, maintenance_months_value
    from public.products
    where id = v_product_id;

    insert into public.service_items(
      company_id, service_id, service_request_id, product_id,
      product_name, quantity, unit_price, line_total
    ) values (
      cid, service_id, request_row.id, v_product_id,
      product_name_value, qty, unit_price, qty * unit_price
    );

    if v_auto_stock then
      insert into public.stock_movements(
        company_id, product_id, warehouse_id, service_request_id,
        movement_type, quantity, notes, created_by
      ) values (
        cid, v_product_id, vehicle_warehouse_id, request_row.id,
        'service', qty, 'Servis tamamlamada araç stok çıkışı', uid
      );
    end if;

    if v_calc_maintenance and maintenance_months_value > 0 then
      update public.customer_maintenance_records
      set next_maintenance_date = null
      where company_id = cid
        and customer_id = request_row.customer_id
        and product_id = v_product_id
        and next_maintenance_date is not null;

      insert into public.customer_maintenance_records(
        company_id, customer_id, service_id, product_id, product_name,
        performed_at, next_maintenance_date, assigned_user_id,
        assigned_role, secretary_id, technician_id, notes, created_by
      ) values (
        cid, request_row.customer_id, service_id, v_product_id,
        product_name_value, p_performed_on,
        (p_performed_on + make_interval(months => maintenance_months_value))::date,
        request_row.assigned_technician_id, 'technician', secretary_value,
        request_row.assigned_technician_id,
        coalesce(nullif(btrim(p_work_description), ''), request_row.description),
        uid
      );
    end if;
  end loop;

  if collected > 0 then
    insert into public.payments(
      company_id, customer_id, service_request_id, service_id,
      amount, payment_method, description, payment_date, created_by
    ) values (
      cid, request_row.customer_id, request_row.id, service_id,
      collected, v_payment_method, 'Servis tahsilatı', now(), uid
    );
  end if;

  payment_status_value := case
    when total_amount_value <= 0 or collected >= total_amount_value then 'paid'
    when collected > 0 then 'partial'
    else 'unpaid'
  end;

  update public.service_requests
  set company_id = cid,
      status = 'completed',
      price = total_amount_value,
      collected_amount = collected,
      payment_status = payment_status_value,
      completion_note = coalesce(
        nullif(btrim(p_work_description), ''),
        request_row.description
      ),
      completed_at = (p_performed_on::timestamp + interval '12 hours') at time zone 'Europe/Istanbul',
      updated_at = now()
  where id = request_row.id;

  return service_id;
end;
$function$
;
revoke all on function public.motus_record_completed_internal(uuid,text,numeric,numeric,numeric,text,jsonb,date) from public,anon,authenticated;

create or replace function public.motus_save_job_result(p jsonb) returns void
language plpgsql security definer set search_path='' as $$
declare co uuid:=public.current_company_id(); actor uuid:=auth.uid(); role_name text:=public.current_user_role();
 j public.service_requests%rowtype; rid uuid:=(p->>'id')::uuid; status_value text:=p->>'status';
 tech uuid:=nullif(p->>'tech','')::uuid; performed date:=nullif(p->>'date','')::date;
 note_value text:=trim(coalesce(p->>'note','')); actual_type text:=p->>'type'; items jsonb:=p->'items';
 today date:=(now() at time zone 'Europe/Istanbul')::date; plan jsonb; collected numeric:=coalesce((p->>'collected')::numeric,0); 
begin
 if co is null or not public.is_current_user_active() or coalesce(role_name,'') not in ('admin','manager','secretary','technician') then raise exception 'Yetki yok'; end if;
 select * into j from public.service_requests where id=rid and company_id=co for update;
 if not found or j.status='cancelled' or j.updated_at is distinct from (p->>'expected')::timestamptz then raise exception 'Güncel kaydı kontrol edin';end if;
 if role_name='technician' and (j.assigned_technician_id is distinct from actor or (tech is not null and tech<>actor)) then raise exception 'Bu iş size atanmadı';end if;
 if exists(select 1 from public.services where company_id=co and service_request_id=rid) then raise exception 'Sonuç daha önce kaydedilmiş. Çift kayıt engellendi.';end if;
 if status_value is null or status_value not in ('pending','completed','could_not_complete','deferred') then raise exception 'Geçersiz durum';end if;
 if length(note_value)>2000 then raise exception 'Not en fazla 2000 karakter olabilir';end if;
 plan:=jsonb_build_object('items',j.planned_items,'product',j.planned_product_name,'price',j.price,'type',j.service_type,'date',j.planned_date,'created_by',j.created_by);
 if status_value='completed' then
  if performed is null or performed>today or performed<date '1990-01-01' then raise exception 'Geçerli işlem tarihi seçin';end if;
  if tech is null then raise exception 'İşi yapan teknisyen gerekli';end if;
  if not exists(select 1 from public.profiles where id=tech and company_id=co and role='technician' and is_active and deleted_at is null) then raise exception 'Teknisyen bulunamadı';end if;
  if actual_type is null or actual_type not in ('maintenance','filter_change','new_installation','fault','repair','service','other') then raise exception 'İşlem türü gerekli';end if;
  if jsonb_typeof(items) is distinct from 'array' or jsonb_array_length(items)=0 or jsonb_array_length(items)>30 then raise exception 'Yapılan ürünleri girin';end if;
  if exists(select 1 from jsonb_array_elements(items) i where nullif(i->>'product_id','') is null or coalesce((i->>'quantity')::numeric,0)<=0 or (i->>'quantity')::numeric>10000 or (i->>'quantity')::numeric<>round((i->>'quantity')::numeric,2) or (i->>'unit_price')::numeric is null or (i->>'unit_price')::numeric<0 or (i->>'unit_price')::numeric>10000000 or (i->>'unit_price')::numeric<>round((i->>'unit_price')::numeric,2)) then raise exception 'Ürün, adet veya fiyat geçersiz';end if;
  if (select count(*) from jsonb_array_elements(items))<>(select count(distinct i->>'product_id') from jsonb_array_elements(items) i) then raise exception 'Aynı ürünü tek satırda toplayın';end if;
  if collected<0 or collected>100000000 then raise exception 'Tahsilat geçersiz';end if;
  update public.service_requests set assigned_technician_id=tech, service_type=actual_type where id=rid;
  perform public.motus_record_completed_internal(rid,note_value,0,0,collected,coalesce(nullif(p->>'payment',''),'open_account'),items,performed);
 elsif status_value='deferred' then
  if performed is null or performed<today then raise exception 'Yeni randevu tarihi gerekli';end if;
  if note_value='' then raise exception 'Tehir nedeni gerekli';end if;
  update public.service_requests set status='deferred',planned_date=(performed+coalesce((j.planned_date at time zone 'Europe/Istanbul')::time,time '09:00')) at time zone 'Europe/Istanbul',completed_at=null,completion_note=note_value,route_order=null,route_plan_date=null,updated_at=clock_timestamp() where id=rid;
 elsif status_value='could_not_complete' then
  if note_value='' then raise exception 'Yapılmama nedeni gerekli';end if;
  update public.service_requests set status=status_value,completed_at=null,completion_note=note_value,route_order=null,route_plan_date=null,updated_at=clock_timestamp() where id=rid;
 else
  update public.service_requests set status=case when assigned_technician_id is null then 'pending' else 'assigned' end, completed_at=null,completion_note=null,updated_at=clock_timestamp() where id=rid;
 end if;
 insert into public.motus_job_results(job_id,company_id,original_plan,result_status,actual_type,note,performed_on,recorded_by)
 values(rid,co,plan,status_value,case when status_value='completed' then actual_type end,note_value,performed,actor)
 on conflict(job_id) do update set result_status=excluded.result_status,actual_type=excluded.actual_type,note=excluded.note,performed_on=excluded.performed_on,recorded_by=excluded.recorded_by,recorded_at=clock_timestamp();
end $$;
revoke all on function public.motus_save_job_result(jsonb) from public,anon;
grant execute on function public.motus_save_job_result(jsonb) to authenticated;

create or replace function public.motus_job_result_details(p_id uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare co uuid:=public.current_company_id(); role_name text:=public.current_user_role(); j public.service_requests%rowtype; res jsonb;
begin
 if co is null or not public.is_current_user_active() or coalesce(role_name,'') not in ('admin','manager','secretary','technician') then raise exception 'Yetki yok';end if;
 select * into j from public.service_requests where id=p_id and company_id=co;
 if not found or (role_name='technician' and j.assigned_technician_id is distinct from auth.uid()) then raise exception 'İş bulunamadı';end if;
 select jsonb_build_object('job',to_jsonb(j),'customer',(select full_name from public.customers where company_id=co and id=j.customer_id),
 'result',(select to_jsonb(r)||jsonb_build_object('recorder',(select full_name from public.profiles where id=r.recorded_by and company_id=co)) from public.motus_job_results r where job_id=p_id and company_id=co),
 'locked',exists(select 1 from public.services where company_id=co and service_request_id=p_id),
 'items',coalesce((select jsonb_agg(to_jsonb(i)) from public.service_items i where i.company_id=co and i.service_request_id=p_id),'[]'::jsonb),
 'products',coalesce((select jsonb_agg(jsonb_build_object('id',id,'name',name) order by name) from public.products where company_id=co and is_active),'[]'::jsonb),
 'technicians',coalesce((select jsonb_agg(jsonb_build_object('id',id,'full_name',full_name) order by full_name) from public.profiles where company_id=co and role='technician' and is_active and deleted_at is null and (role_name<>'technician' or id=auth.uid())),'[]'::jsonb))
 into res;
 return res;
end $$;
revoke all on function public.motus_job_result_details(uuid) from public,anon;
grant execute on function public.motus_job_result_details(uuid) to authenticated;

create or replace function public.motus_call_performance(p_start date,p_end date) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare co uuid:=public.current_company_id(); result jsonb;
begin
 if co is null or not public.is_current_user_active() or coalesce(public.current_user_role(),'') not in ('manager','admin') then raise exception 'Yetki yok' using errcode='42501';end if;
 if p_start is null or p_end is null or p_end<p_start or p_end-p_start>3660 then raise exception 'Tarih aralığı geçersiz';end if;
 with calls as (select author_id,
 count(*) as calls,count(*) filter(where outcome in ('contacted','maintained','later')) conversations,
 count(*) filter(where outcome='unanswered') missed,count(*) filter(where outcome='later') future,
 count(distinct customer_id) customers
 from public.motus_customer_notes where company_id=co and removed_at is null and outcome is not null
 and created_at>=p_start::timestamp at time zone 'Europe/Istanbul' and created_at<(p_end+1)::timestamp at time zone 'Europe/Istanbul'
 group by author_id),
 jobs as (select created_by,count(*) jobs from public.service_requests where company_id=co and created_at>=p_start::timestamp at time zone 'Europe/Istanbul' and created_at<(p_end+1)::timestamp at time zone 'Europe/Istanbul' group by created_by)
 select coalesce(jsonb_agg(jsonb_build_object('name',p.full_name,'calls',coalesce(c.calls,0),'conversations',coalesce(c.conversations,0),'missed',coalesce(c.missed,0),'future',coalesce(c.future,0),'customers',coalesce(c.customers,0),'jobs',coalesce(j.jobs,0)) order by p.full_name),'[]'::jsonb) into result
 from public.profiles p left join calls c on c.author_id=p.id left join jobs j on j.created_by=p.id where p.company_id=co and p.role='secretary' and (p.deleted_at is null or c.calls>0 or j.jobs>0);
 return result;
end $$;
revoke all on function public.motus_call_performance(date,date) from public,anon;
grant execute on function public.motus_call_performance(date,date) to authenticated;

CREATE OR REPLACE FUNCTION public.erp_staff_performance_v36(p_start timestamp with time zone, p_end timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_company uuid := public.current_company_id();
  v_result jsonb;
begin
  if coalesce(public.current_user_role(),'') not in ('admin','manager') or not public.is_current_user_active() then raise exception 'Yetki yok' using errcode='42501';end if;

  if v_company is null then
    raise exception 'Firma bilgisi bulunamadı.';
  end if;

  with technician_base as (
    select
      p.id,
      p.full_name,
      coalesce(p.is_active, false) as is_active,
      count(sr.id) filter (
        where sr.status::text = 'completed'
          and sr.updated_at >= p_start
          and sr.updated_at < p_end
      )::int as completed_services,
      count(sr.id) filter (
        where sr.status::text in ('could_not_complete', 'cancelled')
          and sr.updated_at >= p_start
          and sr.updated_at < p_end
      )::int as unsuccessful_services,
      coalesce(sum(sr.price) filter (
        where sr.status::text = 'completed'
          and sr.updated_at >= p_start
          and sr.updated_at < p_end
      ), 0)::numeric as turnover
    from public.profiles p
    left join public.service_requests sr
      on sr.company_id = v_company
     and sr.assigned_technician_id = p.id
    where p.company_id = v_company
      and p.role::text = 'technician'
    group by p.id, p.full_name, p.is_active
  ),
  technician_products as (
    select
      cmr.technician_id as user_id,
      count(*)::int as product_count,
      mode() within group (
        order by coalesce(nullif(btrim(cmr.product_name), ''), pr.name, 'Ürün')
      ) as top_product
    from public.customer_maintenance_records cmr
    left join public.products pr on pr.id = cmr.product_id
    where cmr.company_id = v_company
      and cmr.technician_id is not null
      and cmr.performed_at >= p_start::date
      and cmr.performed_at < p_end::date
    group by cmr.technician_id
  ),
  technician_rows as (
    select
      b.id,
      b.full_name,
      b.is_active,
      b.completed_services,
      b.unsuccessful_services,
      b.turnover,
      coalesce(tp.product_count, 0) as product_count,
      coalesce(tp.top_product, '-') as top_product,
      case when b.completed_services > 0
        then round(b.turnover / b.completed_services, 2)
        else 0 end as average_service_amount,
      dense_rank() over (
        order by b.turnover desc, b.completed_services desc, b.full_name
      )::int as ranking
    from technician_base b
    left join technician_products tp on tp.user_id = b.id
  ),
  secretary_base as (
    select
      p.id,
      p.full_name,
      coalesce(p.is_active, false) as is_active,
      count(sr.id) filter (
        where sr.created_at >= p_start
          and sr.created_at < p_end
      )::int as opened_services,
      count(sr.id) filter (
        where sr.status::text = 'completed'
          and sr.updated_at >= p_start
          and sr.updated_at < p_end
      )::int as completed_services,
      count(sr.id) filter (
        where sr.status::text = 'cancelled'
          and sr.updated_at >= p_start
          and sr.updated_at < p_end
      )::int as cancelled_services,
      coalesce(sum(sr.price) filter (
        where sr.status::text = 'completed'
          and sr.updated_at >= p_start
          and sr.updated_at < p_end
      ), 0)::numeric as turnover
    from public.profiles p
    left join public.service_requests sr
      on sr.company_id = v_company
     and sr.created_by = p.id
    where p.company_id = v_company
      and p.role::text = 'secretary'
    group by p.id, p.full_name, p.is_active
  ),
  secretary_products as (
    select
      cmr.secretary_id as user_id,
      count(*)::int as product_count,
      mode() within group (
        order by coalesce(nullif(btrim(cmr.product_name), ''), pr.name, 'Ürün')
      ) as top_product
    from public.customer_maintenance_records cmr
    left join public.products pr on pr.id = cmr.product_id
    where cmr.company_id = v_company
      and cmr.secretary_id is not null
      and cmr.performed_at >= p_start::date
      and cmr.performed_at < p_end::date
    group by cmr.secretary_id
  ),
  secretary_service_types as (
    select created_by as user_id, service_type::text as service_type, count(*) as total,
      row_number() over (partition by created_by order by count(*) desc, service_type::text) as rn
    from public.service_requests
    where company_id = v_company
      and created_by is not null
      and created_at >= p_start
      and created_at < p_end
    group by created_by, service_type::text
  ),
  secretary_rows as (
    select
      b.id,
      b.full_name,
      b.is_active,
      b.opened_services,
      b.completed_services,
      b.cancelled_services,
      b.turnover,
      coalesce(sp.product_count, 0) as product_count,
      coalesce(sp.top_product, '-') as top_product,
      coalesce(st.service_type, '-') as top_service_type,
      case when b.completed_services > 0
        then round(b.turnover / b.completed_services, 2)
        else 0 end as average_completed_amount,
      dense_rank() over (
        order by b.turnover desc, b.opened_services desc, b.full_name
      )::int as ranking
    from secretary_base b
    left join secretary_products sp on sp.user_id = b.id
    left join secretary_service_types st on st.user_id = b.id and st.rn = 1
  )
  select jsonb_build_object(
    'technicians', coalesce((
      select jsonb_agg(to_jsonb(t) order by t.ranking, t.full_name)
      from technician_rows t
    ), '[]'::jsonb),
    'secretaries', coalesce((
      select jsonb_agg(to_jsonb(s) order by s.ranking, s.full_name)
      from secretary_rows s
    ), '[]'::jsonb),
    'leaders', jsonb_build_object(
      'technician', coalesce((
        select to_jsonb(t) from technician_rows t
        order by t.ranking, t.full_name limit 1
      ), '{}'::jsonb),
      'secretary', coalesce((
        select to_jsonb(s) from secretary_rows s
        order by s.ranking, s.full_name limit 1
      ), '{}'::jsonb),
      'product_user', coalesce((
        select jsonb_build_object(
          'full_name', x.full_name,
          'role', x.role,
          'product_count', x.product_count
        )
        from (
          select full_name, 'Teknisyen'::text role, product_count from technician_rows
          union all
          select full_name, 'Sekreter'::text role, product_count from secretary_rows
        ) x
        order by x.product_count desc, x.full_name
        limit 1
      ), '{}'::jsonb)
    )
  ) into v_result;

  return v_result;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.erp_staff_performance_v40(p_start timestamp with time zone, p_end timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_company uuid := public.current_company_id();
  v_result jsonb;
begin
  if coalesce(public.current_user_role(),'') not in ('admin','manager') or not public.is_current_user_active() then raise exception 'Yetki yok' using errcode='42501';end if;

  if v_company is null then
    raise exception 'Firma bilgisi bulunamadı.';
  end if;

  with current_tech as (
    select
      s.technician_id user_id,
      count(*)::int completed_services,
      coalesce(sum(s.total_amount),0)::numeric turnover
    from public.services s
    where s.company_id=v_company
      and s.completed_at>=p_start and s.completed_at<p_end
    group by s.technician_id
  ),
  historical_tech as (
    select
      cmr.technician_id user_id,
      count(distinct (h.customer_id,h.transaction_date))::int completed_services,
      coalesce(sum(h.amount),0)::numeric turnover
    from public.historical_customer_sales h
    join public.customer_maintenance_records cmr
      on cmr.company_id=h.company_id
     and cmr.import_batch_id=h.import_batch_id
     and cmr.import_source_row=h.import_source_row
    where h.company_id=v_company
      and h.transaction_date >= (p_start at time zone 'Europe/Istanbul')::date
      and h.transaction_date < (p_end at time zone 'Europe/Istanbul')::date
      and cmr.technician_id is not null
    group by cmr.technician_id
  ),
  technician_products as (
    select user_id, sum(product_count)::int product_count,
           mode() within group(order by product_name) top_product
    from (
      select s.technician_id user_id, count(*)::int product_count,
             coalesce(nullif(btrim(si.product_name),''),'Ürün') product_name
      from public.service_items si
      join public.services s on s.id=si.service_id
      where si.company_id=v_company
        and s.completed_at>=p_start and s.completed_at<p_end
      group by s.technician_id, coalesce(nullif(btrim(si.product_name),''),'Ürün')
      union all
      select cmr.technician_id, count(*)::int,
             coalesce(nullif(btrim(cmr.product_name),''),'Ürün')
      from public.customer_maintenance_records cmr
      where cmr.company_id=v_company
        and cmr.technician_id is not null
        and cmr.performed_at >= (p_start at time zone 'Europe/Istanbul')::date and cmr.performed_at < (p_end at time zone 'Europe/Istanbul')::date
      group by cmr.technician_id, coalesce(nullif(btrim(cmr.product_name),''),'Ürün')
    ) x
    group by user_id
  ),
  failed_tech as (
    select assigned_technician_id user_id, count(*)::int unsuccessful_services
    from public.service_requests
    where company_id=v_company
      and status::text in ('could_not_complete','cancelled')
      and coalesce(completed_at,updated_at)>=p_start
      and coalesce(completed_at,updated_at)<p_end
    group by assigned_technician_id
  ),
  technician_rows as (
    select p.id,p.full_name,coalesce(p.is_active,false) is_active,
      coalesce(ct.completed_services,0)+coalesce(ht.completed_services,0) completed_services,
      coalesce(ft.unsuccessful_services,0) unsuccessful_services,
      coalesce(ct.turnover,0)+coalesce(ht.turnover,0) turnover,
      coalesce(tp.product_count,0) product_count,
      coalesce(tp.top_product,'-') top_product,
      case when coalesce(ct.completed_services,0)+coalesce(ht.completed_services,0)>0
        then round((coalesce(ct.turnover,0)+coalesce(ht.turnover,0)) /
          (coalesce(ct.completed_services,0)+coalesce(ht.completed_services,0)),2)
        else 0 end average_service_amount,
      dense_rank() over(order by coalesce(ct.turnover,0)+coalesce(ht.turnover,0) desc,
        coalesce(ct.completed_services,0)+coalesce(ht.completed_services,0) desc,p.full_name)::int ranking
    from public.profiles p
    left join current_tech ct on ct.user_id=p.id
    left join historical_tech ht on ht.user_id=p.id
    left join technician_products tp on tp.user_id=p.id
    left join failed_tech ft on ft.user_id=p.id
    where p.company_id=v_company and p.role::text='technician' and coalesce(p.is_active,false)=true
  ),
  current_secretary as (
    select sr.created_by user_id,
      count(*)::int opened_services,
      count(*) filter(where sr.status::text='completed')::int completed_services,
      count(*) filter(where sr.status::text='cancelled')::int cancelled_services,
      coalesce(sum(s.total_amount) filter(where sr.status::text='completed'),0)::numeric turnover
    from public.service_requests sr
    left join public.services s on s.service_request_id=sr.id
    where sr.company_id=v_company
      and sr.created_at>=p_start and sr.created_at<p_end
    group by sr.created_by
  ),
  historical_secretary as (
    select h.created_by user_id,
      count(distinct (h.customer_id,h.transaction_date))::int opened_services,
      count(distinct (h.customer_id,h.transaction_date))::int completed_services,
      0::int cancelled_services,
      coalesce(sum(h.amount),0)::numeric turnover
    from public.historical_customer_sales h
    where h.company_id=v_company
      and h.transaction_date >= (p_start at time zone 'Europe/Istanbul')::date and h.transaction_date < (p_end at time zone 'Europe/Istanbul')::date
    group by h.created_by
  ),
  secretary_products as (
    select h.created_by user_id,count(*)::int product_count,
      mode() within group(order by coalesce(nullif(btrim(h.product_name),''),'Ürün')) top_product
    from public.historical_customer_sales h
    where h.company_id=v_company
      and h.transaction_date >= (p_start at time zone 'Europe/Istanbul')::date and h.transaction_date < (p_end at time zone 'Europe/Istanbul')::date
    group by h.created_by
  ),
  secretary_types as (
    select created_by user_id,service_type::text service_type,count(*) total,
      row_number() over(partition by created_by order by count(*) desc,service_type::text) rn
    from public.service_requests
    where company_id=v_company and created_by is not null
      and created_at>=p_start and created_at<p_end
    group by created_by,service_type::text
  ),
  secretary_rows as (
    select p.id,p.full_name,coalesce(p.is_active,false) is_active,
      coalesce(cs.opened_services,0)+coalesce(hs.opened_services,0) opened_services,
      coalesce(cs.completed_services,0)+coalesce(hs.completed_services,0) completed_services,
      coalesce(cs.cancelled_services,0)+coalesce(hs.cancelled_services,0) cancelled_services,
      coalesce(cs.turnover,0)+coalesce(hs.turnover,0) turnover,
      coalesce(sp.product_count,0) product_count,
      coalesce(sp.top_product,'-') top_product,
      coalesce(st.service_type,'-') top_service_type,
      case when coalesce(cs.completed_services,0)+coalesce(hs.completed_services,0)>0
        then round((coalesce(cs.turnover,0)+coalesce(hs.turnover,0)) /
          (coalesce(cs.completed_services,0)+coalesce(hs.completed_services,0)),2)
        else 0 end average_completed_amount,
      dense_rank() over(order by coalesce(cs.turnover,0)+coalesce(hs.turnover,0) desc,
        coalesce(cs.opened_services,0)+coalesce(hs.opened_services,0) desc,p.full_name)::int ranking
    from public.profiles p
    left join current_secretary cs on cs.user_id=p.id
    left join historical_secretary hs on hs.user_id=p.id
    left join secretary_products sp on sp.user_id=p.id
    left join secretary_types st on st.user_id=p.id and st.rn=1
    where p.company_id=v_company and p.role::text='secretary' and coalesce(p.is_active,false)=true
  )
  select jsonb_build_object(
    'technicians',coalesce((select jsonb_agg(to_jsonb(t) order by t.ranking,t.full_name) from technician_rows t),'[]'::jsonb),
    'secretaries',coalesce((select jsonb_agg(to_jsonb(s) order by s.ranking,s.full_name) from secretary_rows s),'[]'::jsonb),
    'leaders',jsonb_build_object(
      'technician',coalesce((select to_jsonb(t) from technician_rows t order by t.ranking,t.full_name limit 1),'{}'::jsonb),
      'secretary',coalesce((select to_jsonb(s) from secretary_rows s order by s.ranking,s.full_name limit 1),'{}'::jsonb),
      'product_user',coalesce((
        select jsonb_build_object('full_name',x.full_name,'role',x.role,'product_count',x.product_count)
        from (
          select full_name,'Teknisyen'::text role,product_count from technician_rows
          union all
          select full_name,'Sekreter'::text role,product_count from secretary_rows
        ) x order by x.product_count desc,x.full_name limit 1
      ),'{}'::jsonb)
    )
  ) into v_result;

  return v_result;
end;
$function$
;
