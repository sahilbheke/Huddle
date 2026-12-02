-- The board's activity calendar.
--
-- 1. Fix: space_grid joined every row of space_members without filtering by
--    space, so a person who belongs to several spaces got their days repeated
--    once per space (the "wrapping rows" on the board).
-- 2. The calendar shows the current month and the two before it, so allow up
--    to 120 days (was 60).

create or replace function public.space_grid(p_space uuid, p_days int default 21)
returns table (user_id uuid, name text, day date, status text)
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_member(p_space) then raise exception 'not a member of this space'; end if;
  return query
  with bounds as (
    select (now() at time zone s.timezone)::date as today from spaces s where s.id = p_space
  ),
  span as (
    select generate_series(b.today - (least(greatest(p_days, 1), 120) - 1), b.today, interval '1 day')::date as day
    from bounds b
  )
  select sm.user_id, p.name, sp.day,
         coalesce(d.status, case when sp.day = (select today from bounds) then 'today' else 'none' end)
  from space_members sm
  join profiles p on p.id = sm.user_id
  cross join span sp
  left join day_status d on d.space_id = p_space and d.user_id = sm.user_id and d.local_date = sp.day
  where sm.space_id = p_space
  order by sm.user_id, sp.day;
end $$;
