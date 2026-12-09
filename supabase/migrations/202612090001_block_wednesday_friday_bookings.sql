begin;

create or replace function public.refresh_training_schedule()
returns integer language plpgsql security definer set search_path = public as $$
declare added integer;
begin
  -- Keep twelve weeks ahead in Central time and preserve manually closed slots.
  insert into public.training_slots (starts_at, duration_minutes, capacity, schedule_key)
  select (day::date + make_time(hour, 0, 0)) at time zone 'America/Chicago', 60, 12,
    'weekly-' || day::date::text || '-' || hour::text
  from generate_series(0, 83) as offsets(n)
  cross join lateral (select (now() at time zone 'America/Chicago')::date + n as day) as dates
  cross join generate_series(15, 18) as hours(hour)
  where extract(dow from day) in (1, 2, 4)
    and (day::date + make_time(hour, 0, 0)) at time zone 'America/Chicago' > now()
  on conflict (schedule_key) do nothing;
  get diagnostics added = row_count;
  return added;
end;
$$;

create or replace function public.reserve_slot(target_slot uuid, athletes integer)
returns void language plpgsql security definer set search_path = public as $$
begin
  if athletes is null or athletes < 1 or athletes > 12 then raise exception 'Choose between 1 and 12 athletes.'; end if;
  update public.training_slots set booked_count = booked_count + athletes
  where id = target_slot and is_open and starts_at > now() and booked_count + athletes <= capacity
    and extract(dow from starts_at at time zone 'America/Chicago') in (1, 2, 4);
  if not found then raise exception 'This training time does not have enough spots available.'; end if;
end;
$$;

-- Retain slot IDs and booked counts for any existing reservations.
update public.training_slots
set is_open = false
where is_open and starts_at > now()
  and extract(dow from starts_at at time zone 'America/Chicago') in (3, 5);

select public.refresh_training_schedule();
commit;
