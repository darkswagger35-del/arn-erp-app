create or replace function public.add_customer_history_v84(
  p_customer_id uuid,
  p_product_id uuid,
  p_performed_at date,
  p_quantity numeric,
  p_amount numeric
) returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_company_id uuid;
  v_product_name text;
  v_record_id uuid;
  v_batch_id uuid := gen_random_uuid();
begin
  select c.company_id into v_company_id
  from public.customers c
  where c.id = p_customer_id and c.deleted_at is null;

  if v_company_id is null or v_company_id <> public.current_company_id() then
    raise exception 'Müşteri bulunamadı veya bu firmaya ait değil.';
  end if;

  select p.name into v_product_name
  from public.products p
  where p.id = p_product_id and p.company_id = v_company_id;

  if v_product_name is null then
    raise exception 'Ürün bulunamadı.';
  end if;

  insert into public.customer_maintenance_records(
    company_id, customer_id, product_id, product_name, performed_at,
    import_batch_id, import_source_row, created_by
  ) values (
    v_company_id, p_customer_id, p_product_id, v_product_name, p_performed_at,
    v_batch_id, 1, auth.uid()
  ) returning id into v_record_id;

  insert into public.historical_customer_sales(
    company_id, customer_id, product_id, product_name, quantity, amount,
    payment_status, transaction_date, import_batch_id, import_source_row, created_by
  ) values (
    v_company_id, p_customer_id, p_product_id, v_product_name, p_quantity, p_amount,
    'paid', p_performed_at, v_batch_id, 1, auth.uid()
  );

  return v_record_id;
end;
$$;

grant execute on function public.add_customer_history_v84(uuid, uuid, date, numeric, numeric) to authenticated;
