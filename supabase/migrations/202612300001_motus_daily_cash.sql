-- Cash ownership is independent from the profile recording a payment.
alter table public.payments add column if not exists cash_destination text;
alter table public.payments add column if not exists cash_holder_profile_id uuid references public.profiles(id);
alter table public.payments add constraint motus_cash_destination_check check (
  (cash_destination is null and cash_holder_profile_id is null)
  or (cash_destination is not null and payment_method='cash' and ((cash_destination='main' and cash_holder_profile_id is null) or (cash_destination='personnel' and cash_holder_profile_id is not null)))
);
create or replace function public.motus_cash_holder_guard() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if new.cash_holder_profile_id is not null and not exists(select 1 from public.profiles where id=new.cash_holder_profile_id and company_id=new.company_id and role in ('secretary','technician')) then raise exception 'Personel kasası bu firmaya ait değil';end if;
 return new;
end $$;
revoke all on function public.motus_cash_holder_guard() from public,anon,authenticated;
create trigger motus_cash_holder_guard before insert or update of cash_holder_profile_id,company_id on public.payments for each row execute function public.motus_cash_holder_guard();
create or replace view public.motus_cash_ledger with (security_invoker=true) as
 select p.id,p.company_id,p.customer_id,p.service_request_id,p.amount,p.payment_method,p.description,p.payment_date,p.created_by as recorder_id,
 case when p.cash_destination='main' then null when p.cash_destination='personnel' then p.cash_holder_profile_id
      when pr.role in ('admin','manager') then null else p.created_by end as created_by
 from public.payments p left join public.profiles pr on pr.id=p.created_by and pr.company_id=p.company_id
 where p.payment_method='cash';
revoke all on public.motus_cash_ledger from public,anon,authenticated;
-- Internal helper; called only from permission-checked job RPCs.
create or replace function public.motus_payment_destination(p_company uuid,p_tech uuid,p_target text)
returns uuid language plpgsql security invoker set search_path='' as $$
declare r text:=public.current_user_role();
begin
 if p_target='technician' and p_tech is not null and exists(select 1 from public.profiles where id=p_tech and company_id=p_company and role='technician') then return p_tech; end if;
 if r in ('admin','manager','secretary') then
   if p_target='main' then return null; end if;
   if p_target='self' and r='secretary' then return auth.uid(); end if;
 end if;
 raise exception 'Geçerli nakit kasası seçin';
end $$;
revoke all on function public.motus_payment_destination(uuid,uuid,text) from public,anon,authenticated;
CREATE OR REPLACE FUNCTION public.cash_register_summary_v66()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_uid uuid := auth.uid();
  v_company uuid;
  v_role text;
  v_main_direct numeric := 0;
  v_transfers numeric := 0;
  v_main_expenses numeric := 0;
  v_all_expenses numeric := 0;
  v_holders jsonb := '[]'::jsonb;
  v_receipts jsonb := '[]'::jsonb;
  v_expense_rows jsonb := '[]'::jsonb;
  v_transfer_rows jsonb := '[]'::jsonb;
begin
  select company_id, role into v_company, v_role
  from public.profiles
  where id=v_uid and is_active=true and deleted_at is null;

  if v_company is null or v_role not in ('admin','manager','technician') then raise exception 'Oturum/şirket bilgisi bulunamadı.'; end if;

  select coalesce(sum(pay.amount),0) into v_main_direct
  from public.motus_cash_ledger pay
  where pay.company_id=v_company and pay.payment_method='cash' and pay.created_by is null;

  select coalesce(sum(amount),0) into v_transfers
  from public.cash_movements
  where company_id=v_company and movement_type='transfer_to_main';

  select coalesce(sum(amount),0) into v_main_expenses
  from public.cash_movements
  where company_id=v_company and movement_type='expense'
    and coalesce(payment_source,'main_cash')='main_cash';

  select coalesce(sum(amount),0) into v_all_expenses
  from public.cash_movements
  where company_id=v_company and movement_type='expense';

  select coalesce(jsonb_agg(x order by (x->>'full_name')), '[]'::jsonb)
  into v_holders
  from (
    select jsonb_build_object(
      'profile_id', pr.id,
      'full_name', pr.full_name,
      'role', pr.role,
      'received', coalesce((
        select sum(pay.amount) from public.motus_cash_ledger pay
        where pay.company_id=v_company and pay.payment_method='cash' and pay.created_by=pr.id
      ),0),
      'transferred', coalesce((
        select sum(cm.amount) from public.cash_movements cm
        where cm.company_id=v_company and cm.movement_type='transfer_to_main' and cm.from_profile_id=pr.id
      ),0),
      'expenses', coalesce((
        select sum(cm.amount) from public.cash_movements cm
        where cm.company_id=v_company and cm.movement_type='expense'
          and cm.payment_source='personnel_cash' and cm.source_profile_id=pr.id
      ),0),
      'balance', (
        coalesce((select sum(pay.amount) from public.motus_cash_ledger pay
          where pay.company_id=v_company and pay.payment_method='cash' and pay.created_by=pr.id),0)
        - coalesce((select sum(cm.amount) from public.cash_movements cm
          where cm.company_id=v_company and cm.movement_type='transfer_to_main' and cm.from_profile_id=pr.id),0)
        - coalesce((select sum(cm.amount) from public.cash_movements cm
          where cm.company_id=v_company and cm.movement_type='expense'
            and cm.payment_source='personnel_cash' and cm.source_profile_id=pr.id),0)
      )
    ) x
    from public.profiles pr
    where pr.company_id=v_company and pr.role not in ('admin','manager') and ((pr.deleted_at is null and pr.is_active=true) or exists(select 1 from public.motus_cash_ledger l where l.company_id=v_company and l.created_by=pr.id))
  ) q;

  select coalesce(jsonb_agg(x order by (x->>'payment_date') desc), '[]'::jsonb)
  into v_receipts
  from (
    select jsonb_build_object(
      'id', pay.id,
      'amount', pay.amount,
      'payment_date', pay.payment_date,
      'customer_id', pay.customer_id,
      'customer_name', coalesce(c.full_name,c.company_name,'Müşteri'),
      'receiver_id', pay.created_by,
      'receiver_name', coalesce(pr.full_name,'Ana Kasa'),
      'receiver_role', coalesce(pr.role,'main'), 'recorded_by', pay.recorder_id,
      'description', coalesce(pay.description,'Nakit tahsilat')
    ) x
    from public.motus_cash_ledger pay
    left join public.customers c on c.id=pay.customer_id
    left join public.profiles pr on pr.id=pay.created_by
    where pay.company_id=v_company and pay.payment_method='cash'
    order by pay.payment_date desc
    limit 500
  ) q;

  select coalesce(jsonb_agg(x order by (x->>'expense_at') desc), '[]'::jsonb)
  into v_expense_rows
  from (
    select jsonb_build_object(
      'id', cm.id,
      'amount', cm.amount,
      'category', coalesce(cm.expense_category,'other'),
      'beneficiary_profile_id', cm.beneficiary_profile_id,
      'beneficiary_name', coalesce(bp.full_name,'-'),
      'beneficiary_role', coalesce(bp.role,''),
      'payment_source', coalesce(cm.payment_source,'main_cash'),
      'source_profile_id', cm.source_profile_id,
      'source_profile_name', coalesce(sp.full_name,'-'),
      'note', coalesce(cm.note,''),
      'document_no', coalesce(cm.document_no,''),
      'expense_at', coalesce(cm.expense_at,cm.created_at),
      'created_at', cm.created_at,
      'created_by_name', coalesce(cr.full_name,'-')
    ) x
    from public.cash_movements cm
    left join public.profiles bp on bp.id=cm.beneficiary_profile_id
    left join public.profiles sp on sp.id=cm.source_profile_id
    left join public.profiles cr on cr.id=cm.created_by
    where cm.company_id=v_company and cm.movement_type='expense'
    order by coalesce(cm.expense_at,cm.created_at) desc
    limit 500
  ) q;

  select coalesce(jsonb_agg(x order by (x->>'created_at') desc), '[]'::jsonb)
  into v_transfer_rows
  from (
    select jsonb_build_object(
      'id', cm.id,
      'amount', cm.amount,
      'from_profile_id', cm.from_profile_id,
      'from_profile_name', coalesce(fp.full_name,'-'),
      'note', coalesce(cm.note,''),
      'created_at', cm.created_at,
      'created_by_name', coalesce(cr.full_name,'-')
    ) x
    from public.cash_movements cm
    left join public.profiles fp on fp.id=cm.from_profile_id
    left join public.profiles cr on cr.id=cm.created_by
    where cm.company_id=v_company and cm.movement_type='transfer_to_main'
    order by cm.created_at desc
    limit 200
  ) q;

  if v_role = 'technician' then
    v_main_direct:=0; v_transfers:=0; v_main_expenses:=0; v_all_expenses:=0;
    v_holders := coalesce((select jsonb_agg(e) from jsonb_array_elements(v_holders) e where e->>'profile_id'=v_uid::text),'[]'::jsonb);
    v_receipts := coalesce((select jsonb_agg(e) from jsonb_array_elements(v_receipts) e where e->>'receiver_id'=v_uid::text),'[]'::jsonb);
    v_expense_rows := coalesce((select jsonb_agg(e) from jsonb_array_elements(v_expense_rows) e where e->>'source_profile_id'=v_uid::text),'[]'::jsonb);
    v_transfer_rows := coalesce((select jsonb_agg(e) from jsonb_array_elements(v_transfer_rows) e where e->>'from_profile_id'=v_uid::text),'[]'::jsonb);
  end if;

  return jsonb_build_object(
    'main_cash', v_main_direct+v_transfers-v_main_expenses,
    'main_direct_cash', v_main_direct,
    'transfers_to_main', v_transfers,
    'expenses_total', v_all_expenses,
    'main_expenses_total', v_main_expenses,
    'holders', v_holders,
    'cash_receipts', v_receipts,
    'expenses', v_expense_rows,
    'transfers', v_transfer_rows
  );
end;
$function$;
CREATE OR REPLACE FUNCTION public.cash_register_summary_v68()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_uid uuid := auth.uid();
  v_company uuid;
  v_base jsonb;
  v_today_start timestamptz := (date_trunc('day',now() at time zone 'Europe/Istanbul') at time zone 'Europe/Istanbul');
  v_today_end timestamptz := (date_trunc('day',now() at time zone 'Europe/Istanbul') at time zone 'Europe/Istanbul') + interval '1 day';
  v_month_start timestamptz := (date_trunc('month',now() at time zone 'Europe/Istanbul') at time zone 'Europe/Istanbul');
  v_month_end timestamptz := (date_trunc('month',now() at time zone 'Europe/Istanbul') at time zone 'Europe/Istanbul') + interval '1 month';
  v_today_card_gross numeric := 0;
  v_today_card_commission numeric := 0;
  v_today_card_net numeric := 0;
  v_month_card_gross numeric := 0;
  v_month_card_commission numeric := 0;
  v_month_card_net numeric := 0;
  v_card_rows jsonb := '[]'::jsonb;
begin
  select company_id into v_company
  from public.profiles
  where id=v_uid and is_active=true and deleted_at is null;

  if v_company is null then
    raise exception 'Oturum/şirket bilgisi bulunamadı.';
  end if;

  v_base := public.cash_register_summary_v66();
  if public.current_user_role()='technician' then return v_base; end if;

  select
    coalesce(sum(p.amount),0),
    coalesce(sum(coalesce(p.card_commission_amount,0)),0),
    coalesce(sum(coalesce(nullif(p.net_amount,0), p.amount-coalesce(p.card_commission_amount,0))),0)
  into v_today_card_gross, v_today_card_commission, v_today_card_net
  from public.payments p
  where p.company_id=v_company
    and p.payment_method='card'
    and p.payment_date>=v_today_start and p.payment_date<v_today_end;

  select
    coalesce(sum(p.amount),0),
    coalesce(sum(coalesce(p.card_commission_amount,0)),0),
    coalesce(sum(coalesce(nullif(p.net_amount,0), p.amount-coalesce(p.card_commission_amount,0))),0)
  into v_month_card_gross, v_month_card_commission, v_month_card_net
  from public.payments p
  where p.company_id=v_company
    and p.payment_method='card'
    and p.payment_date>=v_month_start and p.payment_date<v_month_end;

  select coalesce(jsonb_agg(x order by (x->>'payment_date') desc), '[]'::jsonb)
  into v_card_rows
  from (
    select jsonb_build_object(
      'id', p.id,
      'customer_id', p.customer_id,
      'customer_name', coalesce(c.full_name,c.company_name,'Müşteri'),
      'gross_amount', p.amount,
      'commission_rate', coalesce(p.card_commission_rate,0),
      'commission_amount', coalesce(p.card_commission_amount,0),
      'net_amount', coalesce(nullif(p.net_amount,0),p.amount-coalesce(p.card_commission_amount,0)),
      'installments', coalesce(p.card_installments,1),
      'payment_date', p.payment_date,
      'technician_id', sr.assigned_technician_id,
      'technician_name', coalesce(tp.full_name,'-'),
      'secretary_id', case when cp.role='secretary' then sr.created_by else null end,
      'secretary_name', case when cp.role='secretary' then coalesce(cp.full_name,'-') else '-' end,
      'description', coalesce(p.description,'Kart tahsilatı')
    ) x
    from public.payments p
    left join public.customers c on c.id=p.customer_id
    left join public.service_requests sr on sr.id=p.service_request_id
    left join public.profiles tp on tp.id=sr.assigned_technician_id
    left join public.profiles cp on cp.id=sr.created_by
    where p.company_id=v_company and p.payment_method='card'
    order by p.payment_date desc
    limit 500
  ) q;

  return v_base
    || jsonb_build_object(
      'today_card_gross', v_today_card_gross,
      'today_card_commission', v_today_card_commission,
      'today_card_net', v_today_card_net,
      'month_card_gross', v_month_card_gross,
      'month_card_commission', v_month_card_commission,
      'month_card_net', v_month_card_net,
      'card_receipts', v_card_rows
    );
end;
$function$;
CREATE OR REPLACE FUNCTION public.cash_register_summary_v69()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_uid uuid := auth.uid();
  v_company uuid;
  v_role text;
  v_base jsonb;
  v_total_revenue numeric := 0;
  v_received numeric := 0;
  v_transferred numeric := 0;
  v_person_expenses numeric := 0;
  v_cash_on_hand numeric := 0;
begin
  select company_id, role into v_company, v_role
  from public.profiles
  where id=v_uid and is_active=true and deleted_at is null;

  if v_company is null then
    raise exception 'Oturum/şirket bilgisi bulunamadı.';
  end if;

  v_base := public.cash_register_summary_v68();

  if v_role='technician' then
    select coalesce(sum(s.total_amount),0)
      into v_total_revenue
    from public.services s
    where s.company_id=v_company and s.technician_id=v_uid;

    select coalesce(sum(p.amount),0)
      into v_received
    from public.motus_cash_ledger p
    where p.company_id=v_company
      and p.payment_method='cash'
      and p.created_by=v_uid;

    select coalesce(sum(cm.amount),0)
      into v_transferred
    from public.cash_movements cm
    where cm.company_id=v_company
      and cm.movement_type='transfer_to_main'
      and cm.from_profile_id=v_uid;

    select coalesce(sum(cm.amount),0)
      into v_person_expenses
    from public.cash_movements cm
    where cm.company_id=v_company
      and cm.movement_type='expense'
      and cm.payment_source='personnel_cash'
      and cm.source_profile_id=v_uid;

    v_cash_on_hand := v_received-v_transferred-v_person_expenses;
  end if;

  return v_base || jsonb_build_object(
    'technician_total_revenue', v_total_revenue,
    'technician_cash_on_hand', v_cash_on_hand
  );
end;
$function$;
CREATE OR REPLACE FUNCTION public.cash_transfer_to_main_v66(p_from_profile_id uuid, p_amount numeric, p_note text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_uid uuid := auth.uid();
  v_company uuid;
  v_role text;
  v_received numeric := 0;
  v_transferred numeric := 0;
  v_person_expenses numeric := 0;
begin
  select company_id,role into v_company,v_role from public.profiles
  where id=v_uid and is_active=true and deleted_at is null;
  if v_company is null or v_role not in ('admin','manager') then raise exception 'Bu işlem için yönetici yetkisi gerekir.'; end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(v_company::text,70));
  if p_amount is null or p_amount<=0 or p_amount>100000000 or p_amount<>round(p_amount,2) then raise exception 'Tutar sıfırdan büyük olmalıdır.'; end if;
  if not exists(select 1 from public.profiles p where p.id=p_from_profile_id and p.company_id=v_company and p.deleted_at is null) then raise exception 'Personel bulunamadı.'; end if;

  select coalesce(sum(amount),0) into v_received from public.motus_cash_ledger
   where company_id=v_company and payment_method='cash' and created_by=p_from_profile_id;
  select coalesce(sum(amount),0) into v_transferred from public.cash_movements
   where company_id=v_company and movement_type='transfer_to_main' and from_profile_id=p_from_profile_id;
  select coalesce(sum(amount),0) into v_person_expenses from public.cash_movements
   where company_id=v_company and movement_type='expense' and payment_source='personnel_cash' and source_profile_id=p_from_profile_id;

  if p_amount>(v_received-v_transferred-v_person_expenses) then raise exception 'Personel kasasında yeterli nakit yok.'; end if;

  insert into public.cash_movements(company_id,movement_type,from_profile_id,amount,note,created_by)
  values(v_company,'transfer_to_main',p_from_profile_id,p_amount,nullif(btrim(p_note),''),v_uid);
end;
$function$;
CREATE OR REPLACE FUNCTION public.cash_add_expense_v66(p_category text, p_amount numeric, p_payment_source text, p_beneficiary_profile_id uuid DEFAULT NULL::uuid, p_source_profile_id uuid DEFAULT NULL::uuid, p_note text DEFAULT NULL::text, p_document_no text DEFAULT NULL::text, p_expense_at timestamp with time zone DEFAULT now())
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_uid uuid := auth.uid(); v_company uuid; v_role text; v_available numeric := 0;
begin
  select company_id,role into v_company,v_role from public.profiles
  where id=v_uid and is_active=true and deleted_at is null;
  if v_company is null or v_role not in ('admin','manager') then raise exception 'Bu işlem için yönetici yetkisi gerekir.'; end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(v_company::text,70));
  if p_amount is null or p_amount<=0 or p_amount>100000000 or p_amount<>round(p_amount,2) then raise exception 'Tutar sıfırdan büyük olmalıdır.'; end if;
  if coalesce(p_payment_source,'') not in ('main_cash','personnel_cash') then raise exception 'Geçersiz ödeme kaynağı.'; end if;
  if p_beneficiary_profile_id is not null and not exists(select 1 from public.profiles p where p.id=p_beneficiary_profile_id and p.company_id=v_company) then raise exception 'Gider kişisi bulunamadı.'; end if;

  if p_payment_source='main_cash' then
    select greatest(0,
      coalesce((select sum(pay.amount) from public.motus_cash_ledger pay where pay.company_id=v_company and pay.payment_method='cash' and pay.created_by is null),0)
      + coalesce((select sum(amount) from public.cash_movements where company_id=v_company and movement_type='transfer_to_main'),0)
      - coalesce((select sum(amount) from public.cash_movements where company_id=v_company and movement_type='expense' and coalesce(payment_source,'main_cash')='main_cash'),0)
    ) into v_available;
  else
    if p_source_profile_id is null or not exists(select 1 from public.profiles where id=p_source_profile_id and company_id=v_company and role not in ('admin','manager')) then raise exception 'Personel kasası seçilmelidir.'; end if;
    select greatest(0,
      coalesce((select sum(amount) from public.motus_cash_ledger where company_id=v_company and payment_method='cash' and created_by=p_source_profile_id),0)
      - coalesce((select sum(amount) from public.cash_movements where company_id=v_company and movement_type='transfer_to_main' and from_profile_id=p_source_profile_id),0)
      - coalesce((select sum(amount) from public.cash_movements where company_id=v_company and movement_type='expense' and payment_source='personnel_cash' and source_profile_id=p_source_profile_id),0)
    ) into v_available;
  end if;
  if p_amount>v_available then raise exception 'Seçilen kasada yeterli nakit yok.'; end if;

  insert into public.cash_movements(company_id,movement_type,amount,note,created_by,expense_category,beneficiary_profile_id,payment_source,source_profile_id,document_no,expense_at)
  values(v_company,'expense',p_amount,nullif(btrim(p_note),''),v_uid,coalesce(nullif(btrim(p_category),''),'other'),p_beneficiary_profile_id,p_payment_source,p_source_profile_id,nullif(btrim(p_document_no),''),coalesce(p_expense_at,now()));
end;
$function$;
create or replace function public.cash_register_summary_v65() returns jsonb language sql security definer set search_path='' as $$select public.cash_register_summary_v66()$$;
create or replace function public.cash_transfer_to_main_v65(p_from_profile_id uuid,p_amount numeric,p_note text default null) returns void language sql security definer set search_path='' as $$select public.cash_transfer_to_main_v66(p_from_profile_id,p_amount,p_note)$$;
create or replace function public.cash_add_expense_v65(p_amount numeric,p_note text) returns void language sql security definer set search_path='' as $$select public.cash_add_expense_v66('other',p_amount,'main_cash',null,null,p_note,null,now())$$;
CREATE OR REPLACE FUNCTION public.cash_update_expense_v66(p_movement_id uuid, p_category text, p_amount numeric, p_payment_source text, p_beneficiary_profile_id uuid DEFAULT NULL::uuid, p_source_profile_id uuid DEFAULT NULL::uuid, p_note text DEFAULT NULL::text, p_document_no text DEFAULT NULL::text, p_expense_at timestamp with time zone DEFAULT now())
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_uid uuid:=auth.uid(); v_company uuid; v_role text; v_available numeric; v_old public.cash_movements%rowtype;
begin
  select company_id,role into v_company,v_role from public.profiles where id=v_uid and is_active=true and deleted_at is null;
  if v_company is null or v_role not in ('admin','manager') then raise exception 'Bu işlem için yönetici yetkisi gerekir.'; end if;
  if p_amount is null or p_amount<=0 then raise exception 'Tutar sıfırdan büyük olmalıdır.'; end if;
  if coalesce(p_payment_source,'') not in ('main_cash','personnel_cash') then raise exception 'Geçersiz ödeme kaynağı.'; end if;
  if p_payment_source='personnel_cash' and p_source_profile_id is null then raise exception 'Personel kasası seçilmelidir.'; end if;

  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(v_company::text,70));
  if p_amount>100000000 or p_amount<>round(p_amount,2) then raise exception 'Geçersiz tutar';end if;
  select * into v_old from public.cash_movements where id=p_movement_id and company_id=v_company and movement_type='expense' for update;
  if not found then raise exception 'Gider kaydı bulunamadı.';end if;
  if p_beneficiary_profile_id is not null and not exists(select 1 from public.profiles where id=p_beneficiary_profile_id and company_id=v_company) then raise exception 'Gider kişisi bulunamadı';end if;
  if p_payment_source='main_cash' then
    select coalesce((select sum(amount) from public.motus_cash_ledger where company_id=v_company and created_by is null),0)
      +coalesce((select sum(amount) from public.cash_movements where company_id=v_company and movement_type='transfer_to_main'),0)
      -coalesce((select sum(amount) from public.cash_movements where company_id=v_company and movement_type='expense' and coalesce(payment_source,'main_cash')='main_cash' and id<>p_movement_id),0) into v_available;
  else
    if not exists(select 1 from public.profiles where id=p_source_profile_id and company_id=v_company and role not in ('admin','manager')) then raise exception 'Personel bulunamadı';end if;
    select coalesce((select sum(amount) from public.motus_cash_ledger where company_id=v_company and created_by=p_source_profile_id),0)
      -coalesce((select sum(amount) from public.cash_movements where company_id=v_company and movement_type='transfer_to_main' and from_profile_id=p_source_profile_id),0)
      -coalesce((select sum(amount) from public.cash_movements where company_id=v_company and movement_type='expense' and payment_source='personnel_cash' and source_profile_id=p_source_profile_id and id<>p_movement_id),0) into v_available;
  end if;
  if p_amount>v_available then raise exception 'Seçilen kasada yeterli nakit yok.';end if;
  update public.cash_movements set
    amount=p_amount,
    expense_category=coalesce(nullif(btrim(p_category),''),'other'),
    beneficiary_profile_id=p_beneficiary_profile_id,
    payment_source=p_payment_source,
    source_profile_id=p_source_profile_id,
    note=nullif(btrim(p_note),''),
    document_no=nullif(btrim(p_document_no),''),
    expense_at=coalesce(p_expense_at,expense_at,created_at)
  where id=p_movement_id and company_id=v_company and movement_type='expense';
  if not found then raise exception 'Gider kaydı bulunamadı.'; end if;
end;
$function$;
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
  if jsonb_typeof(items) is distinct from 'array' or jsonb_array_length(items)=0 or jsonb_array_length(items)>30 then raise exception 'Yapılan ürünleri girin';end if;
  if exists(select 1 from jsonb_array_elements(items) i where nullif(i->>'product_id','') is null or coalesce((i->>'quantity')::numeric,0)<=0 or (i->>'quantity')::numeric>10000 or (i->>'quantity')::numeric<>round((i->>'quantity')::numeric,2) or (i->>'unit_price')::numeric is null or (i->>'unit_price')::numeric<0 or (i->>'unit_price')::numeric>10000000 or (i->>'unit_price')::numeric<>round((i->>'unit_price')::numeric,2)) then raise exception 'Ürün, adet veya fiyat geçersiz';end if;
  if (select count(*) from jsonb_array_elements(items))<>(select count(distinct i->>'product_id') from jsonb_array_elements(items) i) then raise exception 'Aynı ürünü tek satırda toplayın';end if;
  if collected<0 or collected>100000000 or collected<>round(collected,2) or (collected>0 and method_value not in ('cash','card','transfer')) then raise exception 'Tahsilat geçersiz';end if;
  update public.service_requests set assigned_technician_id=tech, service_type=actual_type where id=rid;
  if collected>0 and method_value='cash' and p ? 'cash_target' then holder:=public.motus_payment_destination(co,tech,p->>'cash_target'); end if;
  svc_id:=public.motus_record_completed_internal(rid,note_value,0,0,collected,case when collected=0 then 'open_account' else method_value end,items,performed);
  if collected>0 then
   update public.payments set cash_destination=case when method_value='cash' and p ? 'cash_target' then case when holder is null then 'main' else 'personnel' end end,
    cash_holder_profile_id=holder,net_amount=collected,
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
end $function$;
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
 'role',role_name,'payment_rows',coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'amount',p.amount,'method',p.payment_method,'date',p.payment_date,'recorder',(select full_name from public.profiles where id=p.created_by and company_id=co),'cash_destination',p.cash_destination,'holder',(select full_name from public.profiles where id=p.cash_holder_profile_id and company_id=co)) order by p.payment_date desc) from public.payments p where p.company_id=co and p.service_request_id=p_id),'[]'::jsonb),
 'locked',exists(select 1 from public.services where company_id=co and service_request_id=p_id),
 'items',coalesce((select jsonb_agg(to_jsonb(i)) from public.service_items i where i.company_id=co and i.service_request_id=p_id),'[]'::jsonb),
 'products',coalesce((select jsonb_agg(jsonb_build_object('id',id,'name',name) order by name) from public.products where company_id=co and is_active),'[]'::jsonb),
 'technicians',coalesce((select jsonb_agg(jsonb_build_object('id',id,'full_name',full_name) order by full_name) from public.profiles where company_id=co and role='technician' and is_active and deleted_at is null and (role_name<>'technician' or id=auth.uid())),'[]'::jsonb))
 into res;
 return res;
end $function$;

create or replace function public.motus_add_job_payment(p jsonb) returns void
language plpgsql security definer set search_path='' as $$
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
 insert into public.payments(company_id,customer_id,service_request_id,service_id,amount,payment_method,description,payment_date,created_by,cash_destination,cash_holder_profile_id,net_amount)
 values(co,j.customer_id,j.id,s.id,amount,method,'Servis tahsilatı',(paydate::timestamp+interval '12 hours') at time zone 'Europe/Istanbul',actor,case when method='cash' then case when holder is null then 'main' else 'personnel' end end,holder,amount);
 update public.services set collected_amount=prior+amount,payment_method=method where id=s.id;
 update public.service_requests set collected_amount=prior+amount,payment_status=case when prior+amount>=s.total_amount then 'paid' else 'partial' end,updated_at=clock_timestamp() where id=j.id;
end $$;
revoke all on function public.motus_add_job_payment(jsonb) from public,anon;
grant execute on function public.motus_add_job_payment(jsonb) to authenticated;
