-- Studio JM 7. Instalar depois da agenda. Não envia mensagens por si só.
begin;
create table if not exists public.studio_wa_consent (
 user_id uuid primary key references public.profiles(id) on delete cascade,
 phone text not null, opted_at timestamptz not null default now()
);
alter table public.studio_wa_consent enable row level security;
revoke all on public.studio_wa_consent from anon,authenticated;
grant select,delete on public.studio_wa_consent to authenticated;
grant insert(user_id,phone),update(user_id,phone) on public.studio_wa_consent to authenticated;
drop policy if exists wa_own on public.studio_wa_consent;
create policy wa_own on public.studio_wa_consent for all to authenticated
 using(user_id=auth.uid()) with check(user_id=auth.uid() and exists(
 select 1 from public.profiles p where p.id=auth.uid() and p.phone=studio_wa_consent.phone
 and regexp_replace(p.phone,'[^0-9]','','g') ~ '^(55)?[1-9][0-9]9[0-9]{8}$'));

create table if not exists public.studio_wa_jobs (
 id uuid primary key default gen_random_uuid(),
 appointment_id uuid not null references public.appointments(id) on delete cascade,
 starts_at timestamptz not null, due_at timestamptz not null,
 kind text not null check(kind in ('confirmed','day','soon')),
 state text not null default 'queued' check(state in ('queued','processing','accepted','failed','skipped')),
 attempted_at timestamptz, provider_id text, failure text,
 unique(appointment_id,starts_at,kind)
);
create index if not exists studio_wa_due on public.studio_wa_jobs(due_at) where state='queued';
alter table public.studio_wa_jobs enable row level security;
revoke all on public.studio_wa_jobs from anon,authenticated;
grant select,update on public.studio_wa_jobs to service_role;
grant select on public.studio_wa_jobs to authenticated;
drop policy if exists wa_admin on public.studio_wa_jobs;
create policy wa_admin on public.studio_wa_jobs for select to authenticated using(public.is_admin());

create or replace function public.studio_queue_wa() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if tg_op='UPDATE' and new.status=old.status and new.starts_at=old.starts_at and new.user_id=old.user_id then return new; end if;
 update public.studio_wa_jobs set state='skipped' where appointment_id=new.id and state='queued';
 if new.status='confirmed' and new.starts_at>now() and exists(
 select 1 from public.studio_wa_consent c join public.profiles p on p.id=c.user_id
 where c.user_id=new.user_id and c.phone=p.phone) then
   insert into public.studio_wa_jobs(appointment_id,starts_at,due_at,kind)
   select new.id,new.starts_at,due,kind from (values
    (now(),'confirmed'),(new.starts_at-interval '24 hours','day'),
    (new.starts_at-interval '2 hours','soon')) v(due,kind)
   where kind='confirmed' or due>now()+interval '15 minutes'
   on conflict(appointment_id,starts_at,kind) do update set state='queued',due_at=excluded.due_at
   where studio_wa_jobs.state='skipped' and studio_wa_jobs.attempted_at is null;
 end if;
 return new;
end $$;
revoke all on function public.studio_queue_wa() from public,anon,authenticated;
drop trigger if exists studio_wa_change on public.appointments;
create trigger studio_wa_change after insert or update of status,starts_at,user_id on public.appointments
 for each row execute function public.studio_queue_wa();

create or replace function public.studio_claim_wa()
returns table(job uuid,kind text,phone text,starts_at timestamptz)
language plpgsql security definer set search_path='' as $$
begin
 update public.studio_wa_jobs j set state='skipped' where j.state='queued'
 and (j.starts_at<=now() or j.due_at<now()-interval '30 minutes');
 return query
 with candidate as (
  select j.id from public.studio_wa_jobs j
  where j.state='queued' and j.due_at<=now() and j.starts_at>now()
  order by j.due_at limit 1 for update skip locked
 ), claimed as (
  update public.studio_wa_jobs j set state='processing',attempted_at=now()
  from candidate x where j.id=x.id returning j.*
 )
 select j.id,j.kind,case when a.status='confirmed' and a.starts_at=j.starts_at
 and c.phone=p.phone then c.phone else null end,j.starts_at
 from claimed j join public.appointments a on a.id=j.appointment_id
 join public.profiles p on p.id=a.user_id left join public.studio_wa_consent c on c.user_id=a.user_id;
end $$;
revoke all on function public.studio_claim_wa() from public,anon,authenticated;
grant execute on function public.studio_claim_wa() to service_role;
create table if not exists public.studio_wa_settings(id boolean primary key check(id), enabled boolean not null default false);
alter table public.studio_wa_settings enable row level security;
revoke all on public.studio_wa_settings from anon,authenticated;
insert into public.studio_wa_settings(id) values(true) on conflict do nothing;
create or replace function public.studio_wa_active() returns boolean language sql stable security definer set search_path='' as $
 select enabled from public.studio_wa_settings where id=true
$;
revoke all on function public.studio_wa_active() from public,anon;
grant execute on function public.studio_wa_active() to authenticated,service_role;
commit;
