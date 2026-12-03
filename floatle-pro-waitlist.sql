-- Floatle: Founding Teacher / Pro waitlist (already applied to the Floatle Supabase project on Dec 3, 2026).
-- Kept here as a record. Visitors can only ADD an email through join_pro_waitlist(); nobody can read the list
-- from the browser. To see it: Supabase -> Table Editor -> pro_waitlist (Export -> CSV for emailing).
-- After you email someone that Pro is live, you can fill in notified_at for them.

create table if not exists public.pro_waitlist (
  id bigint generated always as identity primary key,
  email text not null,
  user_id uuid references auth.users(id) on delete set null,
  plan text not null default 'founding',
  source text not null default 'site',
  updates_ok boolean not null default false,
  created_at timestamptz not null default now(),
  notified_at timestamptz
);
create unique index if not exists pro_waitlist_email_key on public.pro_waitlist (lower(email));
alter table public.pro_waitlist enable row level security;
revoke all on public.pro_waitlist from anon, authenticated;

create or replace function public.join_pro_waitlist(p_email text, p_plan text default 'founding', p_source text default 'site', p_updates_ok boolean default false)
returns text  -- 'added' | 'already' | 'invalid' | 'student'
language plpgsql
security definer
set search_path = public
as $$
declare
  e text := lower(trim(coalesce(p_email, '')));
  pl text := case when p_plan in ('founding','yearly','monthly') then p_plan else 'founding' end;
  src text := left(coalesce(nullif(trim(p_source), ''), 'site'), 40);
  uid uuid := auth.uid();
begin
  if length(e) > 254 or e !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    return 'invalid';
  end if;
  if split_part(e, '@', 2) = any(array['live.wpcsd.k12.ny.us']) then
    return 'student';
  end if;
  if exists (select 1 from public.pro_waitlist w where lower(w.email) = e) then
    update public.pro_waitlist
       set updates_ok = updates_ok or coalesce(p_updates_ok, false),
           user_id = coalesce(user_id, uid)
     where lower(email) = e;
    return 'already';
  end if;
  insert into public.pro_waitlist (email, user_id, plan, source, updates_ok)
  values (e, uid, pl, src, coalesce(p_updates_ok, false));
  return 'added';
end;
$$;
revoke all on function public.join_pro_waitlist(text, text, text, boolean) from public;
grant execute on function public.join_pro_waitlist(text, text, text, boolean) to anon, authenticated;
