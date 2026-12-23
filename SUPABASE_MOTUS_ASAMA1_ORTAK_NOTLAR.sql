-- Append-only staff notes and call attempts. No customer or historical record is deleted.
begin;
create table public.motus_customer_notes (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  customer_id uuid not null references public.customers(id) on delete cascade,
  author_id uuid not null default auth.uid(),
  author_name text not null,
  kind text not null check (kind in ('note', 'call')),
  body text not null check (length(btrim(body)) between 1 and 2000),
  created_at timestamptz not null default now(),
  check (kind <> 'call' or body = 'Arama başlatıldı')
);
create index motus_customer_notes_customer_idx on public.motus_customer_notes(company_id, customer_id, created_at desc, id desc);
alter table public.motus_customer_notes enable row level security;
revoke all on public.motus_customer_notes from public, anon, authenticated;
grant select on public.motus_customer_notes to authenticated;
grant insert (company_id, customer_id, kind, body) on public.motus_customer_notes to authenticated;

create function public.motus_customer_note_author() returns trigger
language plpgsql security invoker set search_path = '' as $$
begin
  new.author_id := auth.uid();
  select p.full_name into new.author_name
    from public.profiles p where p.id = auth.uid() and p.is_active
    and p.company_id = new.company_id;
  if new.author_id is null or new.author_name is null then
    raise exception 'Oturum doğrulanamadı';
  end if;
  new.created_at := now();
  new.body := btrim(new.body);
  return new;
end;
$$;
revoke execute on function public.motus_customer_note_author() from public, anon, authenticated;
create trigger motus_customer_notes_author before insert on public.motus_customer_notes
for each row execute function public.motus_customer_note_author();

create policy motus_notes_read on public.motus_customer_notes for select to authenticated
using (
  company_id = (select public.current_company_id()) and (
    (select public.current_user_role()) in ('manager','admin','secretary')
    or ((select public.current_user_role()) = 'technician' and exists (
      select 1 from public.service_requests s where s.company_id = motus_customer_notes.company_id
      and s.customer_id = motus_customer_notes.customer_id and s.assigned_technician_id = (select auth.uid())
    ))
  )
);
create policy motus_notes_add on public.motus_customer_notes for insert to authenticated
with check (
  company_id = (select public.current_company_id()) and author_id = (select auth.uid()) and (
    ((select public.current_user_role()) in ('manager','secretary') and exists (
      select 1 from public.customers c where c.id = motus_customer_notes.customer_id
      and c.company_id = motus_customer_notes.company_id and c.deleted_at is null
    ))
    or ((select public.current_user_role()) = 'technician' and exists (
      select 1 from public.service_requests s where s.company_id = motus_customer_notes.company_id
      and s.customer_id = motus_customer_notes.customer_id and s.assigned_technician_id = (select auth.uid())
    ))
  )
);
commit;
