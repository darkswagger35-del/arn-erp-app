create or replace function public.motus_secretary_home(p_day date) returns jsonb language sql stable security invoker set search_path='' as $$
with ctx as materialized (select auth.uid() as uid,public.current_company_id() as co,(now() at time zone 'Europe/Istanbul')::date as today),
jobs as materialized (
select s.id,s.customer_id,s.assigned_technician_id,s.assigned_technician_name_snapshot,s.status,s.price,s.service_type,s.planned_date
from public.service_requests s join ctx on s.company_id=ctx.co and s.created_by=ctx.uid
where s.planned_date>=p_day::timestamp at time zone 'Europe/Istanbul' and s.planned_date<(p_day+1)::timestamp at time zone 'Europe/Istanbul'),
active as (select * from jobs where status in ('approved','assigned','in_progress') order by planned_date,id limit 20),
leads as materialized (select l.status,l.outcome_code,(l.follow_up_at at time zone 'Europe/Istanbul')::date as d,l.follow_up_at,l.updated_at from public.motus_visible_secretary_leads l),
queue as (select d,outcome_code,follow_up_at from leads where status in ('new','tracking') union all select follow_up_date,outcome,null from public.motus_card_callbacks)
select jsonb_build_object(
'today_jobs',coalesce((select jsonb_agg(to_jsonb(a)||jsonb_build_object('customer_name',coalesce(nullif(c.full_name,''),c.company_name,'Müşteri'),'technician_name',coalesce(t.full_name,nullif(a.assigned_technician_name_snapshot,''),'Atanmadı')) order by a.planned_date,a.id) from active a left join public.customers c on c.id=a.customer_id and c.company_id=ctx.co left join public.profiles t on t.id=a.assigned_technician_id and t.company_id=ctx.co),'[]'::jsonb),
'selected_completed',(select count(*) from jobs where status='completed'),
'selected_cancelled',(select count(*) from jobs where status::text in ('cancelled','canceled','could_not_complete')),
'new_count',(select count(*) from leads where status='new'),
'closed_count',(select count(*) from leads where status='closed'),
'won_today',(select count(*) from leads where status='won' and (updated_at at time zone 'Europe/Istanbul')::date=ctx.today),
'calls_today',(select count(*) from public.secretary_lead_activities where company_id=ctx.co and secretary_id=ctx.uid and created_at>=ctx.today::timestamp at time zone 'Europe/Istanbul' and created_at<(ctx.today+1)::timestamp at time zone 'Europe/Istanbul'),
'tracking_count',count(queue.*),'today_count',count(*) filter(where d=ctx.today),
'now_count',count(*) filter(where (follow_up_at is null and d=ctx.today) or follow_up_at between now()-interval '30 minutes' and now()+interval '30 minutes'),
'future_count',count(*) filter(where d>ctx.today),'overdue_count',count(*) filter(where d<ctx.today or follow_up_at<now()),'unanswered_count',count(*) filter(where outcome_code='unanswered'))
from ctx left join queue on true
group by ctx.uid,ctx.co,ctx.today
$$;
revoke all on function public.motus_secretary_home(date) from public,anon;
grant execute on function public.motus_secretary_home(date) to authenticated;