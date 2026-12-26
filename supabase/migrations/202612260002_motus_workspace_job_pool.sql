create or replace view public.motus_workspace_job_pool with (security_invoker=true) as
select p.*,coalesce((select jsonb_agg(jsonb_build_object('product_name',i.product_name,'quantity',i.quantity,'unit_price',i.unit_price,'line_total',i.line_total) order by i.id) from public.service_items i where i.service_request_id=p.id and i.company_id=public.current_company_id()),'[]'::jsonb) as actual_items
from public.motus_job_pool p;
revoke all on public.motus_workspace_job_pool from public,anon;
grant select on public.motus_workspace_job_pool to authenticated;
