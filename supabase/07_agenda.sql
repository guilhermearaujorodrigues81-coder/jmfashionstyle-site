-- Studio JM 7 | Executar uma vez no SQL Editor. Não altera reservas ou créditos.
begin;
create table if not exists public.studio_hours (
 professional_id uuid references public.professionals(id) on delete cascade,
 day_key text not null check(day_key ~ '^([0-6]|[0-9]{4}-[0-9]{2}-[0-9]{2})$'),
 opens integer not null, closes integer not null,
 primary key(professional_id,day_key),
 check ((opens=0 and closes=0) or (opens>=0 and closes<=23 and opens<closes))
);
alter table public.studio_hours enable row level security;
revoke all on public.studio_hours from anon,authenticated;
grant select,insert,update,delete on public.studio_hours to authenticated;
drop policy if exists studio_hours_admin on public.studio_hours;
create policy studio_hours_admin on public.studio_hours for all to authenticated
 using(public.is_admin()) with check(public.is_admin());

-- A data específica prevalece sobre a semana. 0 e 0 indicam folga.
insert into public.studio_hours(professional_id,day_key,opens,closes)
 select p.id,to_char(date '2026-12-01'+i,'YYYY-MM-DD'),8,21
 from public.professionals p cross join generate_series(0,30) i
 where p.name='Cristiano' on conflict do nothing;

create or replace function public.studio_day(p_prof uuid,p_day date)
returns table(opens int,closes int) language sql stable security definer set search_path='' as $$
 with rules as (
 select h.opens,h.closes,case when length(h.day_key)>1 then 1 else 2 end as priority
 from public.studio_hours h where h.professional_id=p_prof
 and h.day_key in (to_char(p_day,'YYYY-MM-DD'),extract(dow from p_day)::int::text)
 union all
 select extract(hour from b.opens_at)::int,extract(hour from b.closes_at)::int,3
 from public.business_hours b where b.weekday=extract(dow from p_day) and b.is_open
 union all select 0,0,4)
 select r.opens,r.closes from rules r order by priority limit 1
$$;
revoke all on function public.studio_day(uuid,date) from public,anon;
grant execute on function public.studio_day(uuid,date) to authenticated;

-- Somente horários, sem dados de clientes.
create or replace function public.studio_slots(p_prof uuid,p_day date)
returns table(slot int,available boolean) language sql stable security definer set search_path='' as $$
 with slots as (
 select i, (p_day+make_time(i,0,0)) at time zone 'America/Sao_Paulo' as t
 from public.studio_day(p_prof,p_day) h cross join lateral generate_series(h.opens,h.closes-1) i
 where exists(select 1 from public.professionals where id=p_prof and active))
 select i,t>now() and not exists(
 select 1 from public.appointments a where a.professional_id=p_prof and a.status in ('pending','confirmed')
 and a.starts_at<t+interval '1 hour' and a.ends_at>t)
 and not exists(select 1 from public.schedule_blocks b where b.professional_id=p_prof
 and b.starts_at<t+interval '1 hour' and b.ends_at>t)
 from slots order by i
$$;
revoke all on function public.studio_slots(uuid,date) from public,anon;
grant execute on function public.studio_slots(uuid,date) to authenticated;

CREATE OR REPLACE FUNCTION public.validate_appointment_schedule()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public'
AS $function$
DECLARE
  local_start timestamp := NEW.starts_at AT TIME ZONE 'America/Sao_Paulo';
  local_end timestamp := NEW.ends_at AT TIME ZONE 'America/Sao_Paulo';
  hours record;
BEGIN
  IF TG_OP='UPDATE' AND OLD.status IN ('pending','confirmed') AND
     (OLD.professional_id,OLD.starts_at,OLD.ends_at) IS NOT DISTINCT FROM
     (NEW.professional_id,NEW.starts_at,NEW.ends_at) THEN
    RETURN NEW;
  END IF;
  SELECT * INTO hours FROM public.studio_day(NEW.professional_id,local_start::date);
  IF hours.opens=hours.closes THEN RAISE EXCEPTION 'Sem expediente nesta data'; END IF;
  IF NEW.starts_at <= now() THEN RAISE EXCEPTION 'Este horário já passou'; END IF;
  IF local_start::time < make_time(hours.opens,0,0)
     OR local_end::time > make_time(hours.closes,0,0)
     OR local_start::date <> local_end::date THEN
    RAISE EXCEPTION 'Horário fora do expediente';
  END IF;

  IF local_end - local_start <> INTERVAL '60 minutes' THEN
    RAISE EXCEPTION 'Cada atendimento deve ter 60 minutos';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.appointments a
    WHERE a.professional_id = NEW.professional_id
      AND a.id IS DISTINCT FROM NEW.id
      AND a.status IN ('pending','confirmed')
      AND tstzrange(a.starts_at,a.ends_at,'[)') &&
          tstzrange(NEW.starts_at,NEW.ends_at,'[)')
  ) THEN
    RAISE EXCEPTION 'Horário já ocupado';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.schedule_blocks b
    WHERE b.professional_id = NEW.professional_id
      AND tstzrange(b.starts_at,b.ends_at,'[)') &&
          tstzrange(NEW.starts_at,NEW.ends_at,'[)')
  ) THEN
    RAISE EXCEPTION 'Horário bloqueado';
  END IF;
  RETURN NEW;
END;
$function$;

do $
begin
 if not exists(select 1 from pg_trigger where tgrelid='public.appointments'::regclass
 and tgfoid='public.validate_appointment_schedule()'::regprocedure and tgenabled in ('O','A'))
 then raise exception 'Validação de agendamentos ausente. Nenhuma alteração aplicada.'; end if;
end $;
commit;
