-- Floatle: lesson plan import, "Read it with AI" daily limit
-- Already applied to the Floatle Supabase project on Dec 13, 2026 (migration "plan_ai_usage").
-- Kept here as a record. Safe to run again.
-- One row per teacher per day with how many times they used AI reading. Only the plan-to-board
-- function (service role) reads or writes it.
create table if not exists public.plan_ai_usage (
  user_id uuid not null,
  day date not null default current_date,
  n int not null default 0,
  primary key (user_id, day)
);
alter table public.plan_ai_usage enable row level security;
revoke all on public.plan_ai_usage from anon, authenticated;
