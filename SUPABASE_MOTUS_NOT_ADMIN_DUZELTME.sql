alter policy motus_notes_add on public.motus_customer_notes with check (
 company_id = (select public.current_company_id()) and author_id = (select auth.uid()) and (
 ((select public.current_user_role()) in ('manager','admin','secretary') and exists (
 select 1 from public.customers c where c.id = motus_customer_notes.customer_id and c.company_id = motus_customer_notes.company_id and c.deleted_at is null))
 or ((select public.current_user_role()) = 'technician' and exists (
 select 1 from public.service_requests s where s.company_id = motus_customer_notes.company_id and s.customer_id = motus_customer_notes.customer_id and s.assigned_technician_id = (select auth.uid())))
 ));
