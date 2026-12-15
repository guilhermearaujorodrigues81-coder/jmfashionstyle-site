-- Studio JM | Execute no SQL Editor do Supabase.
-- Mantém os bloqueios manuais, as reservas e o expediente semanal normal.
CREATE OR REPLACE FUNCTION public.validate_appointment_schedule()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public'
AS $function$
DECLARE
  local_start timestamp := NEW.starts_at AT TIME ZONE 'America/Sao_Paulo';
  local_end timestamp := NEW.ends_at AT TIME ZONE 'America/Sao_Paulo';
  bh public.business_hours;
BEGIN
  IF local_start::date BETWEEN DATE '2026-12-01' AND DATE '2026-12-31'
     AND EXISTS (SELECT 1 FROM public.professionals
                 WHERE id = NEW.professional_id AND name = 'Cristiano')
  THEN
    IF local_start::time < TIME '08:00' OR local_end::time > TIME '20:00'
       OR local_end::date <> local_start::date THEN
      RAISE EXCEPTION 'Horário fora do expediente';
    END IF;
  ELSE
    SELECT * INTO bh FROM public.business_hours
    WHERE weekday = EXTRACT(DOW FROM local_start);
    IF NOT FOUND OR NOT bh.is_open THEN
      RAISE EXCEPTION 'Studio fechado neste dia';
    END IF;
    IF local_start::time < bh.opens_at OR local_end::time > bh.closes_at THEN
      RAISE EXCEPTION 'Horário fora do expediente';
    END IF;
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
