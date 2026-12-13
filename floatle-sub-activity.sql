-- Floatle: "Show me when a sub opens this board"
-- Already applied to the Floatle Supabase project on Dec 13, 2026 (migration "sub_board_activity").
-- Kept here as a record. Safe to run again.
--
-- The sub view checks in every 20 seconds while the board is the tab on screen. Each check-in
-- calls log_board_activity(), which records times only (never names, IPs or anything about the sub):
-- one row per board, per device, per day. Only the board's owner can read the rows; they're kept 30 days.
-- Nothing is recorded when the teacher turned it off in Share (board data "watchSub": false)
-- or when the owner is the one viewing (Preview as a sub).

create table if not exists public.board_activity (
  owner uuid not null,
  board_id text not null,
  device text not null,
  day date not null,
  first_at timestamptz not null default now(),
  last_seen timestamptz not null default now(),
  present_at timestamptz,
  timer_at timestamptz,
  plan_at timestamptz,
  primary key (owner, board_id, day, device)
);
create index if not exists board_activity_day_idx on public.board_activity (day);
alter table public.board_activity enable row level security;
drop policy if exists "owner reads own board activity" on public.board_activity;
create policy "owner reads own board activity" on public.board_activity
  for select to authenticated using (owner = (select auth.uid()));
revoke insert, update, delete on public.board_activity from anon, authenticated;

create or replace function public.log_board_activity(p_code text, p_device text, p_day date, p_event text)
returns void
language plpgsql
security definer
set search_path to 'public'
as $$
declare s record;
begin
  if p_event not in ('open','seen','present','timer','plan') then return; end if;
  if p_device is null or length(p_device) < 8 or length(p_device) > 40 then return; end if;
  if p_day is null or abs(p_day - current_date) > 1 then return; end if;
  select owner, board_id, data into s from public.shared_boards where code = upper(p_code) limit 1;
  if not found then return; end if;
  if coalesce((s.data->>'watchSub')::boolean, true) = false then return; end if;
  if auth.uid() is not null and auth.uid() = s.owner then return; end if;
  insert into public.board_activity as a (owner, board_id, device, day, present_at, timer_at, plan_at)
  values (s.owner, s.board_id, p_device, p_day,
          case when p_event = 'present' then now() end,
          case when p_event = 'timer' then now() end,
          case when p_event = 'plan' then now() end)
  on conflict (owner, board_id, day, device) do update set
    last_seen = now(),
    present_at = coalesce(a.present_at, excluded.present_at),
    timer_at = coalesce(a.timer_at, excluded.timer_at),
    plan_at = coalesce(a.plan_at, excluded.plan_at);
  if p_event = 'open' then
    delete from public.board_activity where day < current_date - 30;
  end if;
end $$;
revoke all on function public.log_board_activity(text, text, date, text) from public;
grant execute on function public.log_board_activity(text, text, date, text) to anon, authenticated;
notify pgrst, 'reload schema';
