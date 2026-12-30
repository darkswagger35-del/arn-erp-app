alter table public.warehouse_stocks drop constraint warehouse_stocks_quantity_check;
create or replace function public.motus_vehicle_balance_guard() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if new.quantity<0 and not exists(select 1 from public.warehouses where company_id='aa60a640-10f2-45d9-9772-ec42cc2da300'::uuid and company_id=new.company_id and id=new.warehouse_id and type='vehicle') then raise exception 'Bu depoda eksi stok kullanılamaz';end if;
 return new;
end $$;
revoke all on function public.motus_vehicle_balance_guard() from public,anon,authenticated;
create trigger motus_vehicle_balance_guard before insert or update on public.warehouse_stocks for each row execute function public.motus_vehicle_balance_guard();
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

    if v_auto_stock and lower(replace(trim(product_name_value),'İ','i')) not in ('servis','arıza','ariza') then
      if vehicle_warehouse_id is null then
        raise exception 'Teknisyen araç deposu bulunamadı.';
      end if;

      select quantity into available_qty
      from public.warehouse_stocks
      where warehouse_id = vehicle_warehouse_id
        and product_id = v_product_id
      for update;

      if cid <> 'aa60a640-10f2-45d9-9772-ec42cc2da300'::uuid and not v_allow_negative and coalesce(available_qty, 0) < qty then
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

    if v_auto_stock and lower(replace(trim(product_name_value),'İ','i')) not in ('servis','arıza','ariza') then
      insert into public.stock_movements(
        company_id, product_id, warehouse_id, service_request_id,
        movement_type, quantity, notes, created_by
      ) values (
        cid, v_product_id, vehicle_warehouse_id, request_row.id,
        'service', qty, 'Servis tamamlamada araç stok çıkışı', uid
      );
    end if;

    if v_calc_maintenance and lower(replace(trim(product_name_value),'İ','i')) not in ('servis','arıza','ariza') and maintenance_months_value > 0 then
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
CREATE OR REPLACE FUNCTION public.complete_service_v5(p_service_request_id uuid, p_work_description text, p_service_amount numeric, p_extra_amount numeric, p_collected_amount numeric, p_payment_method text, p_items jsonb)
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

  if not found or profile_company_id is null or request_row.company_id is distinct from profile_company_id or not public.is_current_user_active() then raise exception 'Servis talebi bulunamadı.'; end if;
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

  if not (v_payment_method = any(v_enabled_payment_methods)) then
    raise exception 'Seçilen ödeme yöntemi firma ayarlarında kapalı.';
  end if;

  if user_role = 'technician'
     and request_row.assigned_technician_id is distinct from uid then
    raise exception 'Bu servis size atanmadı.';
  end if;
  if user_role not in ('technician', 'manager', 'admin') then
    raise exception 'Bu işlemi tamamlamak için yetkiniz bulunmuyor.';
  end if;
  if request_row.status::text = 'completed' then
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

    if v_auto_stock and lower(replace(trim(product_name_value),'İ','i')) not in ('servis','arıza','ariza') then
      if vehicle_warehouse_id is null then
        raise exception 'Teknisyen araç deposu bulunamadı.';
      end if;

      select quantity into available_qty
      from public.warehouse_stocks
      where warehouse_id = vehicle_warehouse_id
        and product_id = v_product_id
      for update;

      if cid <> 'aa60a640-10f2-45d9-9772-ec42cc2da300'::uuid and not v_allow_negative and coalesce(available_qty, 0) < qty then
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
    total_amount_value, collected, v_payment_method, now()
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

    if v_auto_stock and lower(replace(trim(product_name_value),'İ','i')) not in ('servis','arıza','ariza') then
      insert into public.stock_movements(
        company_id, product_id, warehouse_id, service_request_id,
        movement_type, quantity, notes, created_by
      ) values (
        cid, v_product_id, vehicle_warehouse_id, request_row.id,
        'service', qty, 'Servis tamamlamada araç stok çıkışı', uid
      );
    end if;

    if v_calc_maintenance and lower(replace(trim(product_name_value),'İ','i')) not in ('servis','arıza','ariza') and maintenance_months_value > 0 then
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
        product_name_value, current_date,
        (current_date + make_interval(months => maintenance_months_value))::date,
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
      completed_at = now(),
      updated_at = now()
  where id = request_row.id;

  return service_id;
end;
$function$
;
CREATE OR REPLACE FUNCTION public.motus_save_job_result(p jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare co uuid:=public.current_company_id(); actor uuid:=auth.uid(); role_name text:=public.current_user_role();
 j public.service_requests%rowtype; rid uuid:=(p->>'id')::uuid; status_value text:=p->>'status';
 tech uuid:=nullif(p->>'tech','')::uuid; performed date:=nullif(p->>'date','')::date;
 note_value text:=trim(coalesce(p->>'note','')); actual_type text:=p->>'type'; items jsonb:=p->'items';
 today date:=(now() at time zone 'Europe/Istanbul')::date; plan jsonb; holder uuid; svc_id uuid; method_value text:=coalesce(nullif(p->>'payment',''),'open_account'); collected numeric:=coalesce((p->>'collected')::numeric,0); 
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
  if jsonb_typeof(items) is distinct from 'array' or (jsonb_array_length(items)=0 and actual_type not in ('fault','repair','service')) or jsonb_array_length(items)>30 then raise exception 'Yapılan ürünleri girin';end if;
  if exists(select 1 from jsonb_array_elements(items) i where nullif(i->>'product_id','') is null or coalesce((i->>'quantity')::numeric,0)<=0 or (i->>'quantity')::numeric>10000 or (i->>'quantity')::numeric<>round((i->>'quantity')::numeric,2) or (i->>'unit_price')::numeric is null or (i->>'unit_price')::numeric<0 or (i->>'unit_price')::numeric>10000000 or (i->>'unit_price')::numeric<>round((i->>'unit_price')::numeric,2)) then raise exception 'Ürün, adet veya fiyat geçersiz';end if;
  if (select count(*) from jsonb_array_elements(items))<>(select count(distinct i->>'product_id') from jsonb_array_elements(items) i) then raise exception 'Aynı ürünü tek satırda toplayın';end if;
  if collected<0 or collected>100000000 or collected<>round(collected,2) or (collected>0 and method_value not in ('cash','card','transfer')) then raise exception 'Tahsilat geçersiz';end if;
  if coalesce((p->>'labor')::numeric,0) not between 0 and 10000000 or (p->>'labor')::numeric<>round((p->>'labor')::numeric,2) then raise exception 'Servis bedeli geçersiz';end if;
  update public.service_requests set assigned_technician_id=tech, service_type=actual_type where id=rid;
  if collected>0 and method_value='cash' and p ? 'cash_target' then holder:=public.motus_payment_destination(co,tech,p->>'cash_target'); end if;
  svc_id:=public.motus_record_completed_internal(rid,note_value,coalesce((p->>'labor')::numeric,0),0,collected,case when collected=0 then 'open_account' else method_value end,items,performed);
  if collected>0 then
   update public.payments set cash_destination=case when method_value='cash' and p ? 'cash_target' then case when holder is null then 'main' else 'personnel' end end,
    cash_holder_profile_id=holder,net_amount=collected,card_installments=case when method_value='card' then coalesce((p->>'installments')::int,1) else 1 end,
    payment_date=((coalesce(nullif(p->>'payment_date','')::date,today))::timestamp+interval '12 hours') at time zone 'Europe/Istanbul'
   where company_id=co and service_id=svc_id;
   if coalesce(nullif(p->>'payment_date','')::date,today)>today or coalesce(nullif(p->>'payment_date','')::date,today)<performed then raise exception 'Tahsilat tarihi geçersiz';end if;
  end if;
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
end $function$
;
CREATE OR REPLACE FUNCTION public.motus_add_job_payment(p jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare co uuid:=public.current_company_id(); actor uuid:=auth.uid(); r text:=public.current_user_role();
 j public.service_requests%rowtype; s public.services%rowtype; holder uuid; method text:=p->>'method';
 amount numeric:=(p->>'amount')::numeric; prior numeric; paydate date:=(p->>'date')::date;
 today date:=(now() at time zone 'Europe/Istanbul')::date; enabled text[]; partial_allowed boolean;
begin
 if co is null or not public.is_current_user_active() or coalesce(r,'') not in ('admin','manager','secretary','technician') then raise exception 'Yetki yok';end if;
 select * into j from public.service_requests where id=(p->>'id')::uuid and company_id=co for update;
 if not found or j.status<>'completed' or (r='technician' and j.assigned_technician_id is distinct from actor) then raise exception 'Tamamlanmış iş bulunamadı';end if;
 select * into s from public.services where company_id=co and service_request_id=j.id for update;
 if not found then raise exception 'Önce iş sonucunu kaydedin';end if;
 if amount is null or amount<=0 or amount>100000000 or amount<>round(amount,2) or method is null or method not in ('cash','card','transfer') or paydate is null or paydate>today or paydate<(s.completed_at at time zone 'Europe/Istanbul')::date then raise exception 'Tahsilat bilgilerini kontrol edin';end if;
 select enabled_payment_methods,allow_partial_payment into enabled,partial_allowed from public.company_app_settings where company_id=co;
 if not(method=any(coalesce(enabled,array['cash','card','transfer','open_account']::text[]))) then raise exception 'Ödeme şekli kapalı';end if;
 select coalesce(sum(pay.amount),0) into prior from public.payments pay where company_id=co and service_request_id=j.id;
 if prior is distinct from coalesce(s.collected_amount,0) or prior is distinct from coalesce(j.collected_amount,0) then raise exception 'Eski tahsilatlar tutarsız; yönetici kontrolü gerekli';end if;
 if (p->>'expected')::numeric is distinct from prior then raise exception 'Tahsilat değişti, yeniden açın';end if;
 if prior+amount>s.total_amount or (not coalesce(partial_allowed,true) and prior+amount<s.total_amount) then raise exception 'Kalan tutarı kontrol edin';end if;
 if method='cash' then holder:=public.motus_payment_destination(co,j.assigned_technician_id,p->>'cash_target');end if;
 insert into public.payments(company_id,customer_id,service_request_id,service_id,amount,payment_method,description,payment_date,created_by,cash_destination,cash_holder_profile_id,net_amount,card_installments)
 values(co,j.customer_id,j.id,s.id,amount,method,'Servis tahsilatı',(paydate::timestamp+interval '12 hours') at time zone 'Europe/Istanbul',actor,case when method='cash' then case when holder is null then 'main' else 'personnel' end end,holder,amount,case when method='card' then coalesce((p->>'installments')::int,1) else 1 end);
 update public.services set collected_amount=prior+amount,payment_method=method where id=s.id;
 update public.service_requests set collected_amount=prior+amount,payment_status=case when prior+amount>=s.total_amount then 'paid' else 'partial' end,updated_at=clock_timestamp() where id=j.id;
end $function$
;
CREATE OR REPLACE FUNCTION public.motus_job_result_details(p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare co uuid:=public.current_company_id(); role_name text:=public.current_user_role(); j public.service_requests%rowtype; res jsonb;
begin
 if co is null or not public.is_current_user_active() or coalesce(role_name,'') not in ('admin','manager','secretary','technician') then raise exception 'Yetki yok';end if;
 select * into j from public.service_requests where id=p_id and company_id=co;
 if not found or (role_name='technician' and j.assigned_technician_id is distinct from auth.uid()) then raise exception 'İş bulunamadı';end if;
 select jsonb_build_object('job',to_jsonb(j),'customer',(select full_name from public.customers where company_id=co and id=j.customer_id),
 'result',(select to_jsonb(r)||jsonb_build_object('recorder',(select full_name from public.profiles where id=r.recorded_by and company_id=co)) from public.motus_job_results r where job_id=p_id and company_id=co),
 'role',role_name,'transfer_info',(select service_rules->'transfer_info' from public.company_app_settings where company_id=co),'labor',(select labor_amount from public.services where company_id=co and service_request_id=p_id limit 1),'payment_rows',coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'amount',p.amount,'method',p.payment_method,'installments',p.card_installments,'date',p.payment_date,'recorder',(select full_name from public.profiles where id=p.created_by and company_id=co),'cash_destination',p.cash_destination,'holder',(select full_name from public.profiles where id=p.cash_holder_profile_id and company_id=co)) order by p.payment_date desc) from public.payments p where p.company_id=co and p.service_request_id=p_id),'[]'::jsonb),
 'locked',exists(select 1 from public.services where company_id=co and service_request_id=p_id),
 'items',coalesce((select jsonb_agg(to_jsonb(i)) from public.service_items i where i.company_id=co and i.service_request_id=p_id),'[]'::jsonb),
 'products',coalesce((select jsonb_agg(jsonb_build_object('id',id,'name',name) order by name) from public.products where company_id=co and is_active),'[]'::jsonb),
 'technicians',coalesce((select jsonb_agg(jsonb_build_object('id',id,'full_name',full_name) order by full_name) from public.profiles where company_id=co and role='technician' and is_active and deleted_at is null and (role_name<>'technician' or id=auth.uid())),'[]'::jsonb))
 into res;
 return res;
end $function$
;
create or replace function public.motus_card_terms() returns trigger language plpgsql set search_path='' security definer as $$
declare rate numeric;
begin
 if new.company_id='aa60a640-10f2-45d9-9772-ec42cc2da300'::uuid and new.service_request_id is not null and new.payment_method='card' then
 new.card_installments:=coalesce(new.card_installments,1);
 if new.card_installments not in (1,2,3,4,5,6,9,12) then raise exception 'Geçersiz taksit sayısı';end if;
 select replace(service_rules->'card_commission_rates'->>new.card_installments::text,',','.')::numeric into rate from public.company_app_settings where company_id=new.company_id;
 new.card_commission_rate:=least(100,greatest(0,coalesce(rate,0)));
 new.card_commission_amount:=round(new.amount*new.card_commission_rate/100,2);
 new.net_amount:=new.amount-new.card_commission_amount;
 end if;
 return new;
end $$;
revoke all on function public.motus_card_terms() from public,anon,authenticated;
create trigger motus_card_terms before insert or update of card_installments on public.payments for each row execute function public.motus_card_terms();