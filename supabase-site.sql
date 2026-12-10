-- =====================================================================
--  R. K. COMPUTERS  |  Desk setups and editable site content
--
--  HOW TO USE
--    Supabase dashboard > SQL Editor > New query > paste this whole file > Run.
--    Run it AFTER the other .sql files. Safe to run twice (it never overwrites
--    what you have already edited).
--
--  WHAT IT DOES
--    1. Desk setups (the bundles on the Setups page) become a table you can
--       edit from the admin: name, description and which products are in it.
--    2. Adds one place for editable website text: the home page banner, the
--       top picks, the brand strip, and your contact details and footer.
-- =====================================================================


-- ---------- 1. DESK SETUPS --------------------------------------------------

create table if not exists public.desk_setups (
  id          text primary key check (id ~ '^[a-z0-9][a-z0-9-]{1,60}$'),
  name        text not null check (length(name) between 3 and 60),
  use_label   text not null default '' check (length(use_label) <= 60),
  tagline     text not null default '' check (length(tagline) <= 160),
  items       jsonb not null check (jsonb_typeof(items) = 'array' and jsonb_array_length(items) between 1 and 8),  -- product ids
  sort_order  integer not null default 100,
  is_active   boolean not null default true,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);

alter table public.desk_setups enable row level security;
revoke all on public.desk_setups from anon, authenticated;
grant select on public.desk_setups to anon;
grant select, insert, update, delete on public.desk_setups to authenticated;

drop policy if exists "Anyone can read active setups" on public.desk_setups;
create policy "Anyone can read active setups" on public.desk_setups
  for select to anon using (is_active);
drop policy if exists "Admins manage setups" on public.desk_setups;
create policy "Admins manage setups" on public.desk_setups
  for all to authenticated using (public.is_admin()) with check (public.is_admin());

insert into public.desk_setups (id, name, use_label, tagline, items, sort_order)
values
  ('streamer','Streamer Desk','Streaming & content','Look sharp on camera and keep gameplay smooth.','["lg-24gn650", "logitech-c920", "logitech-g305", "keychron-k8"]'::jsonb,10),
  ('esports','Competitive Esports Desk','Competitive gaming','A fast QHD panel, a featherweight mouse and tactile keys.','["asus-vg27aq", "logitech-g-pro-x-superlight-2", "keychron-k8"]'::jsonb,20),
  ('home-office','Home Office Desk','Work from home','Comfortable all-day typing and clicking, with a webcam for calls.','["lg-24gn650", "logitech-mx-master-3s", "keychron-k8", "logitech-c920"]'::jsonb,30),
  ('creator-desk','Creator Desk','Design & video editing','A sharp QHD display with precision peripherals.','["asus-vg27aq", "logitech-mx-master-3s", "keychron-k8", "logitech-c920"]'::jsonb,40),
  ('student','Student Starter Desk','Study & online classes','The essentials for class and homework without overspending.','["lg-24gn650", "logitech-m185", "logitech-c920"]'::jsonb,50)
on conflict (id) do nothing;


-- ---------- 2. EDITABLE SITE CONTENT ----------------------------------------

alter table public.store_settings add column if not exists site_content jsonb not null default '{}'::jsonb;

do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'store_settings_site_content_check') then
    alter table public.store_settings add constraint store_settings_site_content_check
      check (jsonb_typeof(site_content) = 'object' and pg_column_size(site_content) < 30000);
  end if;
end $$;

grant update (site_content) on public.store_settings to authenticated;
