-- =====================================================================
--  R. K. COMPUTERS  |  Database setup for Supabase  (Stage 1: live products)
--
--  HOW TO USE
--    Supabase dashboard > SQL Editor > New query > paste this whole file > Run.
--    It is safe to run more than once (it will not duplicate or wipe anything).
--
--  WHAT IT CREATES
--    products               your catalog (the website reads it, only admins can change it)
--    newsletter_subscribers anyone can subscribe, only admins can read the list
--    restock_requests       "notify me" requests, only admins can read them
--    admin_users            the short list of people allowed to manage the store
--    + live updates (realtime) switched on for products
--    + your 27 current products, loaded as a starting catalog
-- =====================================================================


-- ---------- 1. TABLES ----------------------------------------------------

create table if not exists public.products (
  id              text primary key,
  name            text    not null check (length(trim(name)) >= 3),
  brand           text    not null check (length(trim(brand)) >= 1),
  category        text    not null check (length(trim(category)) >= 1),
  price           integer not null check (price > 0),
  original_price  integer not null check (original_price >= price),
  image           text    not null default '',
  gallery         jsonb   not null default '[]'::jsonb,
  stock_qty       integer not null default 0 check (stock_qty >= 0),
  rating          numeric(2,1) not null default 0 check (rating >= 0 and rating <= 5),
  review_count    integer not null default 0 check (review_count >= 0),
  description     text    not null default '',
  is_active       boolean not null default true,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now()
);

create table if not exists public.admin_users (
  user_id     uuid primary key references auth.users (id) on delete cascade,
  created_at  timestamptz not null default now()
);

create table if not exists public.newsletter_subscribers (
  id          bigint generated always as identity primary key,
  email       text not null unique
              check (length(email) <= 254 and email = lower(email) and email ~ '^[^@[:space:]]+@[^@[:space:]]+[.][^@[:space:]]+$'),
  created_at  timestamptz not null default now()
);

create table if not exists public.restock_requests (
  id          bigint generated always as identity primary key,
  product_id  text not null references public.products (id) on delete cascade,
  email       text not null
              check (length(email) <= 254 and email ~ '^[^@[:space:]]+@[^@[:space:]]+[.][^@[:space:]]+$'),
  created_at  timestamptz not null default now()
);


-- ---------- 2. HELPERS ---------------------------------------------------

-- keeps "updated_at" correct whenever a product changes
create or replace function public.set_updated_at()
returns trigger language plpgsql as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

drop trigger if exists products_set_updated_at on public.products;
create trigger products_set_updated_at
  before update on public.products
  for each row execute function public.set_updated_at();

-- "is the person making this request one of the store admins?"
create or replace function public.is_admin()
returns boolean
language sql stable security definer
set search_path = public
as $$
  select exists (select 1 from public.admin_users where user_id = auth.uid());
$$;
revoke all on function public.is_admin() from public;
grant execute on function public.is_admin() to anon, authenticated;


-- ---------- 3. SECURITY (Row Level Security) -----------------------------
-- RLS is what actually protects your data. With it ON, the public key in the
-- website can only do what the policies below allow, and nothing else.

alter table public.products                enable row level security;
alter table public.admin_users             enable row level security;
alter table public.newsletter_subscribers  enable row level security;
alter table public.restock_requests        enable row level security;

-- products: everyone can read active products; only admins can add / edit / delete
drop policy if exists "Anyone can read active products" on public.products;
create policy "Anyone can read active products" on public.products
  for select to anon, authenticated using (is_active or public.is_admin());

drop policy if exists "Admins can add products" on public.products;
create policy "Admins can add products" on public.products
  for insert to authenticated with check (public.is_admin());

drop policy if exists "Admins can edit products" on public.products;
create policy "Admins can edit products" on public.products
  for update to authenticated using (public.is_admin()) with check (public.is_admin());

drop policy if exists "Admins can delete products" on public.products;
create policy "Admins can delete products" on public.products
  for delete to authenticated using (public.is_admin());

-- admin list: admins can look at it; nobody can change it through the website
drop policy if exists "Admins can see the admin list" on public.admin_users;
create policy "Admins can see the admin list" on public.admin_users
  for select to authenticated using (public.is_admin());

-- newsletter: anyone can subscribe; only admins can read or remove emails
drop policy if exists "Anyone can subscribe" on public.newsletter_subscribers;
create policy "Anyone can subscribe" on public.newsletter_subscribers
  for insert to anon, authenticated with check (true);

drop policy if exists "Admins can read subscribers" on public.newsletter_subscribers;
create policy "Admins can read subscribers" on public.newsletter_subscribers
  for select to authenticated using (public.is_admin());

drop policy if exists "Admins can remove subscribers" on public.newsletter_subscribers;
create policy "Admins can remove subscribers" on public.newsletter_subscribers
  for delete to authenticated using (public.is_admin());

-- restock requests: anyone can ask; only admins can read or clear them
drop policy if exists "Anyone can request a restock alert" on public.restock_requests;
create policy "Anyone can request a restock alert" on public.restock_requests
  for insert to anon, authenticated with check (true);

drop policy if exists "Admins can read restock requests" on public.restock_requests;
create policy "Admins can read restock requests" on public.restock_requests
  for select to authenticated using (public.is_admin());

drop policy if exists "Admins can clear restock requests" on public.restock_requests;
create policy "Admins can clear restock requests" on public.restock_requests
  for delete to authenticated using (public.is_admin());

-- table permissions (RLS above still decides which rows)
grant usage on schema public to anon, authenticated;
grant select                  on public.products               to anon, authenticated;
grant insert, update, delete  on public.products               to authenticated;
grant select                  on public.admin_users            to authenticated;
grant insert                  on public.newsletter_subscribers to anon, authenticated;
grant select, delete          on public.newsletter_subscribers to authenticated;
grant insert                  on public.restock_requests       to anon, authenticated;
grant select, delete          on public.restock_requests       to authenticated;


-- ---------- 4. LIVE UPDATES ----------------------------------------------
-- Streams every product change to the website the moment an admin saves it.

do $$
begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'products'
  ) then
    alter publication supabase_realtime add table public.products;
  end if;
end
$$;


-- ---------- 5. YOUR STARTING CATALOG (27 products) -----------------------

insert into public.products
  (id, name, brand, category, price, original_price, image, gallery, stock_qty, rating, review_count, description)
values
  ('rtx-4070', 'NVIDIA GeForce RTX 4070 12GB', 'GIGABYTE', 'Graphics Cards', 52990, 59990, 'https://codervent.com/fobia/demo/ltr/assets/images/products/12.png', '["https://codervent.com/fobia/demo/ltr/assets/images/products/12.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/07.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/17.png"]'::jsonb, 14, 4.6, 128, '12GB GDDR6X graphics card built for 1440p and entry 4K gaming with DLSS 3 support.'),
  ('rtx-4060ti', 'NVIDIA GeForce RTX 4060 Ti 8GB', 'ASUS', 'Graphics Cards', 38990, 42990, 'https://codervent.com/fobia/demo/ltr/assets/images/products/07.png', '["https://codervent.com/fobia/demo/ltr/assets/images/products/07.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/12.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/03.png"]'::jsonb, 22, 4.4, 96, 'Efficient 1440p performer with 8GB GDDR6 and dual-fan cooling.'),
  ('ryzen-7800x3d', 'AMD Ryzen 7 7800X3D', 'AMD', 'Processors', 34990, 38990, 'https://codervent.com/fobia/demo/ltr/assets/images/products/10.png', '["https://codervent.com/fobia/demo/ltr/assets/images/products/10.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/03.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/02.png"]'::jsonb, 31, 4.8, 214, '8-core gaming-first CPU with 3D V-Cache for class-leading frame rates.'),
  ('intel-i5-14600k', 'Intel Core i5-14600K', 'Intel', 'Processors', 27990, 31990, 'https://codervent.com/fobia/demo/ltr/assets/images/products/03.png', '["https://codervent.com/fobia/demo/ltr/assets/images/products/03.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/10.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/05.png"]'::jsonb, 4, 4.5, 167, '14-core hybrid processor balancing single-thread speed with multitasking headroom.'),
  ('gigabyte-b650', 'GIGABYTE B650 AORUS Elite AX', 'GIGABYTE', 'Motherboards', 16990, 19990, 'https://codervent.com/fobia/demo/ltr/assets/images/products/02.png', '["https://codervent.com/fobia/demo/ltr/assets/images/products/02.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/05.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/06.png"]'::jsonb, 19, 4.3, 58, 'AM5 ATX board with WiFi 6E, PCIe 4.0, and robust VRM for Ryzen builds.'),
  ('corsair-32gb', 'Corsair Vengeance 32GB DDR5-6000', 'Corsair', 'Memory', 9490, 11990, 'https://codervent.com/fobia/demo/ltr/assets/images/products/05.png', '["https://codervent.com/fobia/demo/ltr/assets/images/products/05.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/06.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/17.png"]'::jsonb, 47, 4.7, 301, 'Dual-channel 2x16GB kit tuned for AMD EXPO and Intel XMP 3.0.'),
  ('wd-2tb-nvme', 'WD Black SN850X 2TB NVMe Gen4', 'Western Digital', 'Storage', 14990, 17990, 'https://codervent.com/fobia/demo/ltr/assets/images/products/06.png', '["https://codervent.com/fobia/demo/ltr/assets/images/products/06.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/02.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/12.png"]'::jsonb, 26, 4.8, 189, 'Up to 7300MB/s reads — built for large game libraries and creative workloads.'),
  ('corsair-rm850', 'Corsair RM850x 850W 80+ Gold', 'Corsair', 'Power Supplies', 10990, 12990, 'https://codervent.com/fobia/demo/ltr/assets/images/products/17.png', '["https://codervent.com/fobia/demo/ltr/assets/images/products/17.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/05.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/10.png"]'::jsonb, 0, 4.6, 74, 'Fully modular, zero-RPM fan mode, 10-year warranty.'),
  ('lianli-o11', 'Lian Li O11 Dynamic EVO', 'Lian Li', 'Cases', 13990, 15990, 'https://codervent.com/fobia/demo/ltr/assets/images/products/04.png', '["https://codervent.com/fobia/demo/ltr/assets/images/products/04.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/17.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/02.png"]'::jsonb, 3, 4.7, 112, 'Dual-chamber ATX case with excellent airflow and cable management.'),
  ('logitech-g502', 'Logitech G502 Hero Wireless', 'Logitech', 'Gaming Gear', 6990, 8490, 'https://codervent.com/fobia/demo/ltr/assets/images/products/10.png', '["https://codervent.com/fobia/demo/ltr/assets/images/products/10.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/03.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/07.png"]'::jsonb, 38, 4.5, 245, '25K DPI wireless gaming mouse with 11 programmable buttons.'),
  ('keychron-k8', 'Keychron K8 Pro Mechanical Keyboard', 'Keychron', 'Gaming Gear', 8990, 9990, 'https://codervent.com/fobia/demo/ltr/assets/images/products/02.png', '["https://codervent.com/fobia/demo/ltr/assets/images/products/02.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/10.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/05.png"]'::jsonb, 17, 4.4, 88, 'Hot-swappable TKL board with QMK/VIA support and wireless connectivity.'),
  ('prebuilt-vortex', 'Vortex Gaming Rig — RTX 4070 / R7 7800X3D', 'R. K. Computers', 'Pre-Built PCs', 139990, 154990, 'https://codervent.com/fobia/demo/ltr/assets/images/products/12.png', '["https://codervent.com/fobia/demo/ltr/assets/images/products/12.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/10.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/04.png"]'::jsonb, 6, 4.9, 41, 'Ready-to-ship 1440p gaming system, 240Hz ready, 2-year warranty.'),
  ('corsair-h100i', 'Corsair iCUE H100i RGB 240mm AIO Cooler', 'Corsair', 'Cooling', 12990, 14990, 'https://codervent.com/fobia/demo/ltr/assets/images/products/05.png', '["https://codervent.com/fobia/demo/ltr/assets/images/products/05.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/17.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/10.png"]'::jsonb, 21, 4.6, 97, '240mm liquid cooler with addressable RGB and near-silent pump noise under load.'),
  ('deepcool-ak620', 'Deepcool AK620 Dual-Tower Air Cooler', 'Deepcool', 'Cooling', 5490, 6490, 'https://codervent.com/fobia/demo/ltr/assets/images/products/03.png', '["https://codervent.com/fobia/demo/ltr/assets/images/products/03.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/10.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/02.png"]'::jsonb, 4, 4.7, 63, 'Dual-tower air cooler that rivals AIO performance without the pump or tubing.'),
  ('asus-vg27aq', 'ASUS TUF Gaming VG27AQ 27" QHD 165Hz', 'ASUS', 'Monitors', 27990, 32990, 'https://codervent.com/fobia/demo/ltr/assets/images/products/07.png', '["https://codervent.com/fobia/demo/ltr/assets/images/products/07.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/12.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/17.png"]'::jsonb, 9, 4.5, 134, '27-inch QHD IPS panel with 165Hz refresh and G-Sync compatibility for smooth, sharp competitive play.'),
  ('lg-24gn650', 'LG UltraGear 24GN650 24" FHD 144Hz', 'LG', 'Monitors', 14990, 17990, 'https://codervent.com/fobia/demo/ltr/assets/images/products/12.png', '["https://codervent.com/fobia/demo/ltr/assets/images/products/12.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/07.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/03.png"]'::jsonb, 16, 4.4, 201, 'Budget-friendly 144Hz 1ms monitor that''s an easy first upgrade from 60Hz.'),
  ('tg-kryonaut', 'Thermal Grizzly Kryonaut Thermal Paste 1g', 'Thermal Grizzly', 'Accessories', 990, 1290, 'https://codervent.com/fobia/demo/ltr/assets/images/products/06.png', '["https://codervent.com/fobia/demo/ltr/assets/images/products/06.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/02.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/17.png"]'::jsonb, 54, 4.8, 412, 'High-performance non-conductive thermal compound for CPU and GPU repastes.'),
  ('logitech-c920', 'Logitech C920 HD Pro Webcam', 'Logitech', 'Accessories', 6490, 7990, 'https://codervent.com/fobia/demo/ltr/assets/images/products/10.png', '["https://codervent.com/fobia/demo/ltr/assets/images/products/10.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/03.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/07.png"]'::jsonb, 12, 4.5, 178, '1080p autofocus webcam with stereo mics — a reliable step up for calls and streaming.'),
  ('asus-b760f', 'ASUS ROG Strix B760-F Gaming WiFi', 'ASUS', 'Motherboards', 18990, 21990, 'https://codervent.com/fobia/demo/ltr/assets/images/products/02.png', '["https://codervent.com/fobia/demo/ltr/assets/images/products/02.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/05.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/06.png"]'::jsonb, 11, 4.5, 72, 'LGA1700 ATX board with WiFi 6E and PCIe 5.0 — the Intel counterpart to our AM5 board.'),
  ('msi-a750gf', 'MSI MPG A750GF 750W 80+ Gold', 'MSI', 'Power Supplies', 8990, 10490, 'https://codervent.com/fobia/demo/ltr/assets/images/products/17.png', '["https://codervent.com/fobia/demo/ltr/assets/images/products/17.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/05.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/10.png"]'::jsonb, 18, 4.4, 55, 'Fully modular 750W Gold-rated supply with flat cables and a 10-year warranty.'),
  ('nzxt-h5flow', 'NZXT H5 Flow Mid-Tower Case', 'NZXT', 'Cases', 7990, 8990, 'https://codervent.com/fobia/demo/ltr/assets/images/products/04.png', '["https://codervent.com/fobia/demo/ltr/assets/images/products/04.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/17.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/02.png"]'::jsonb, 24, 4.6, 149, 'High-airflow mid-tower with a clean interior and tool-free panels — a more affordable alternative to the O11.'),
  ('kingston-16gb', 'Kingston Fury Beast 16GB DDR5-5600', 'Kingston', 'Memory', 4990, 5990, 'https://codervent.com/fobia/demo/ltr/assets/images/products/05.png', '["https://codervent.com/fobia/demo/ltr/assets/images/products/05.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/06.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/17.png"]'::jsonb, 33, 4.5, 167, '2x8GB budget-friendly kit for builds that don''t need 32GB on day one.'),
  ('logitech-m185', 'Logitech M185 Wireless Mouse', 'Logitech', 'Gaming Gear', 726, 1195, 'https://codervent.com/fobia/demo/ltr/assets/images/products/10.png', '["https://codervent.com/fobia/demo/ltr/assets/images/products/10.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/03.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/07.png"]'::jsonb, 48, 4.3, 526, 'Compact 2.4GHz wireless mouse with a plug-and-play nano receiver — a simple, reliable everyday mouse.'),
  ('logitech-g305', 'Logitech G305 Lightspeed Wireless Gaming Mouse', 'Logitech', 'Gaming Gear', 2699, 3795, 'https://codervent.com/fobia/demo/ltr/assets/images/products/03.png', '["https://codervent.com/fobia/demo/ltr/assets/images/products/03.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/10.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/02.png"]'::jsonb, 27, 4.6, 318, 'Lightweight wireless gaming mouse with a 12,000 DPI sensor and up to 250 hours on a single battery.'),
  ('logitech-mx-anywhere-3s', 'Logitech MX Anywhere 3S Compact Wireless Mouse', 'Logitech', 'Gaming Gear', 6490, 9225, 'https://codervent.com/fobia/demo/ltr/assets/images/products/07.png', '["https://codervent.com/fobia/demo/ltr/assets/images/products/07.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/12.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/05.png"]'::jsonb, 14, 4.7, 142, 'Travel-friendly mouse with fast scrolling and precise tracking on nearly any surface, including glass.'),
  ('logitech-mx-master-3s', 'Logitech MX Master 3S Wireless Performance Mouse', 'Logitech', 'Gaming Gear', 9785, 12495, 'https://codervent.com/fobia/demo/ltr/assets/images/products/12.png', '["https://codervent.com/fobia/demo/ltr/assets/images/products/12.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/07.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/17.png"]'::jsonb, 5, 4.8, 267, 'Ergonomic 8K DPI mouse with near-silent clicks and a magnetic scroll wheel, built for all-day productivity.'),
  ('logitech-g-pro-x-superlight-2', 'Logitech G PRO X SUPERLIGHT 2 Wireless Gaming Mouse', 'Logitech', 'Gaming Gear', 12695, 17995, 'https://codervent.com/fobia/demo/ltr/assets/images/products/04.png', '["https://codervent.com/fobia/demo/ltr/assets/images/products/04.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/12.png", "https://codervent.com/fobia/demo/ltr/assets/images/products/10.png"]'::jsonb, 8, 4.9, 89, 'Sub-60g esports mouse with a 44K DPI sensor and USB-C fast charging, built for competitive play.')
on conflict (id) do nothing;


-- ---------- 6. MAKE YOURSELF THE ADMIN (do this AFTER creating your user) --
-- 1) Supabase dashboard > Authentication > Users > "Add user" > create your own
--    email + password (tick "Auto Confirm User").
-- 2) Replace the email below with that exact email, remove the two dashes at
--    the start of the lines, and run just these lines.
--
-- insert into public.admin_users (user_id)
-- select id from auth.users where email = 'you@example.com'
-- on conflict do nothing;
