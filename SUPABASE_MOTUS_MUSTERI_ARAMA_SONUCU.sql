alter table public.motus_customer_notes add column outcome text, add column follow_up_date date;
alter table public.motus_customer_notes add constraint motus_notes_outcome_valid check (
 (outcome is null or (kind='note' and outcome in ('unanswered','later','contacted','maintained','wrong_number','do_not_call')))
 and (follow_up_date is null or (kind='note' and outcome in ('unanswered','later','contacted','maintained')))
 and (outcome is distinct from 'later' or follow_up_date is not null)
);
grant insert (outcome, follow_up_date) on public.motus_customer_notes to authenticated;
