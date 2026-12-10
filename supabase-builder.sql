-- =====================================================================
--  R. K. COMPUTERS  |  PC Builder: parts and ready-made builds you manage
--
--  HOW TO USE
--    Supabase dashboard > SQL Editor > New query > paste this whole file > Run.
--    Run it AFTER supabase-setup.sql, supabase-orders.sql and supabase-content.sql.
--    Safe to run twice (it never overwrites what you have edited).
--
--  WHAT IT DOES
--    1. Makes PC Builder parts NORMAL PRODUCTS. A part is a product with a
--       "builder slot" (CPU, motherboard...) and its compatibility details
--       (socket, watts, board size...). So its price, stock and photos are
--       managed in one place, and builds can really be ordered at checkout.
--    2. Adds the ready-made builds (presets) as a table you can edit.
--    3. Adds the 27 builder parts that were not in your shop yet, as normal
--       products. They start with stock 10 and NO photo: set the real stock
--       and upload photos in the admin. The other 13 parts were already in
--       your shop, so they are only tagged.
-- =====================================================================


-- ---------- 1. BUILDER FIELDS ON PRODUCTS ----------------------------------

alter table public.products add column if not exists builder_slot  text;
alter table public.products add column if not exists builder_specs jsonb not null default '{}'::jsonb;

do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'products_builder_slot_check') then
    alter table public.products add constraint products_builder_slot_check
      check (builder_slot is null or builder_slot in ('cpu','motherboard','cooler','ram','gpu','storage','case','psu'));
  end if;
  if not exists (select 1 from pg_constraint where conname = 'products_builder_specs_check') then
    alter table public.products add constraint products_builder_specs_check
      check (jsonb_typeof(builder_specs) = 'object');
  end if;
end $$;
create index if not exists products_builder_idx on public.products (builder_slot) where builder_slot is not null;


-- ---------- 2. READY-MADE BUILDS -------------------------------------------

create table if not exists public.builder_presets (
  id          text primary key check (id ~ '^[a-z0-9][a-z0-9-]{1,60}$'),
  name        text not null check (length(name) between 3 and 60),
  use_case    text not null default 'gaming' check (use_case in ('gaming','creator','office')),
  tagline     text not null default '' check (length(tagline) <= 160),
  parts       jsonb not null check (jsonb_typeof(parts) = 'object'),   -- e.g. {"cpu":"product-id","gpu":"product-id",...}
  sort_order  integer not null default 100,
  is_active   boolean not null default true,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);

alter table public.builder_presets enable row level security;
revoke all on public.builder_presets from anon, authenticated;
grant select on public.builder_presets to anon;
grant select, insert, update, delete on public.builder_presets to authenticated;

drop policy if exists "Anyone can read active builds" on public.builder_presets;
create policy "Anyone can read active builds" on public.builder_presets
  for select to anon using (is_active);
drop policy if exists "Admins manage builds" on public.builder_presets;
create policy "Admins manage builds" on public.builder_presets
  for all to authenticated using (public.is_admin()) with check (public.is_admin());


-- ---------- 3. THE BUILDER PARTS (as normal products) -----------------------

insert into public.products (id, name, brand, category, price, original_price, stock_qty, description, builder_slot, builder_specs)
values
  ('cpu-i3-12100f','Intel Core i3-12100F','Intel','Processors',8490,8490,10,'4C/8T · LGA1700','cpu','{"meta":"4C/8T · LGA1700","socket":"LGA1700","watts":58}'::jsonb),
  ('cpu-r5-7600','AMD Ryzen 5 7600','AMD','Processors',17990,17990,10,'6C/12T · AM5','cpu','{"meta":"6C/12T · AM5","socket":"AM5","watts":88}'::jsonb),
  ('cpu-i7-14700k','Intel Core i7-14700K','Intel','Processors',38990,38990,10,'20C/28T · LGA1700','cpu','{"meta":"20C/28T · LGA1700","socket":"LGA1700","watts":220}'::jsonb),
  ('cpu-7950x','AMD Ryzen 9 7950X','AMD','Processors',52990,52990,10,'16C/32T · AM5','cpu','{"meta":"16C/32T · AM5","socket":"AM5","watts":230}'::jsonb),
  ('mb-b760m','MSI PRO B760M-E DDR5','MSI','Motherboards',11490,11490,10,'LGA1700 · mATX','motherboard','{"meta":"LGA1700 · mATX","socket":"LGA1700","form":"mATX","ramType":"DDR5"}'::jsonb),
  ('mb-b650m','ASRock B650M Pro RS','ASRock','Motherboards',11990,11990,10,'AM5 · mATX','motherboard','{"meta":"AM5 · mATX","socket":"AM5","form":"mATX","ramType":"DDR5"}'::jsonb),
  ('mb-z790','ASUS Prime Z790-P','ASUS','Motherboards',15990,15990,10,'LGA1700 · ATX','motherboard','{"meta":"LGA1700 · ATX","socket":"LGA1700","form":"ATX"}'::jsonb),
  ('mb-x670e','MSI MAG X670E Tomahawk WiFi','MSI','Motherboards',29990,29990,10,'AM5 · ATX · PCIe 5.0','motherboard','{"meta":"AM5 · ATX · PCIe 5.0","socket":"AM5","form":"ATX","ramType":"DDR5"}'::jsonb),
  ('cool-ak400','Deepcool AK400 Air Cooler','Deepcool','Cooling',2490,2490,10,'Single tower · handles up to ~220W','cooler','{"meta":"Single tower · handles up to ~220W","maxTdp":220}'::jsonb),
  ('ram-32-6400','G.Skill Trident Z5 RGB 32GB DDR5-6400','G.Skill','Memory',11990,11990,10,'2x16GB','ram','{"meta":"2x16GB","ramType":"DDR5"}'::jsonb),
  ('ram-64-6000','Corsair Vengeance 64GB DDR5-6000','Corsair','Memory',19490,19490,10,'2x32GB','ram','{"meta":"2x32GB","ramType":"DDR5"}'::jsonb),
  ('gpu-3050','NVIDIA GeForce RTX 3050 6GB','NVIDIA','Graphics Cards',19990,19990,10,'ASUS Dual · entry 1080p','gpu','{"meta":"ASUS Dual · entry 1080p","watts":130}'::jsonb),
  ('gpu-7600','AMD Radeon RX 7600 8GB','AMD','Graphics Cards',26990,26990,10,'Sapphire Pulse · 1080p','gpu','{"meta":"Sapphire Pulse · 1080p","watts":165}'::jsonb),
  ('gpu-4060','NVIDIA GeForce RTX 4060 8GB','NVIDIA','Graphics Cards',29990,29990,10,'MSI Ventus · 1080p/1440p','gpu','{"meta":"MSI Ventus · 1080p/1440p","watts":115}'::jsonb),
  ('gpu-7800xt','AMD Radeon RX 7800 XT 16GB','AMD','Graphics Cards',44990,44990,10,'Sapphire Pulse','gpu','{"meta":"Sapphire Pulse","watts":263}'::jsonb),
  ('gpu-4070s','NVIDIA GeForce RTX 4070 SUPER 12GB','NVIDIA','Graphics Cards',58990,58990,10,'Zotac Twin Edge','gpu','{"meta":"Zotac Twin Edge","watts":220}'::jsonb),
  ('gpu-4080s','NVIDIA GeForce RTX 4080 SUPER 16GB','NVIDIA','Graphics Cards',102990,102990,10,'ASUS TUF · 4K-class','gpu','{"meta":"ASUS TUF · 4K-class","watts":320}'::jsonb),
  ('sto-500','Crucial P3 500GB NVMe Gen3','Crucial','Storage',3290,3290,10,'3500MB/s','storage','{"meta":"3500MB/s"}'::jsonb),
  ('sto-1tb','Samsung 980 Pro 1TB NVMe Gen4','Samsung','Storage',8490,8490,10,'7000MB/s','storage','{"meta":"7000MB/s"}'::jsonb),
  ('sto-990-2tb','Samsung 990 Pro 2TB NVMe Gen4','Samsung','Storage',17990,17990,10,'7450MB/s','storage','{"meta":"7450MB/s"}'::jsonb),
  ('case-q300l','Cooler Master MasterBox Q300L','Cooler Master','Cases',4490,4490,10,'Compact · fits mATX boards only','case','{"meta":"Compact · fits mATX boards only","fits":["mATX"]}'::jsonb),
  ('case-4000d','Corsair 4000D Airflow','Corsair','Cases',8990,8990,10,'Mid-tower · fits ATX & mATX','case','{"meta":"Mid-tower · fits ATX & mATX","fits":["ATX","mATX"]}'::jsonb),
  ('psu-550','Cooler Master MWE 550 Bronze V2','Cooler Master','Power Supplies',3990,3990,10,'550W · 80+ Bronze','psu','{"meta":"550W · 80+ Bronze","wattage":550}'::jsonb),
  ('psu-650','Corsair RM650x 650W Gold','Corsair','Power Supplies',8490,8490,10,'Fully modular','psu','{"meta":"Fully modular","wattage":650}'::jsonb),
  ('psu-750','MSI MPG A750GF 750W Gold','MSI','Power Supplies',8990,8990,10,'Fully modular','psu','{"meta":"Fully modular","wattage":750}'::jsonb),
  ('psu-850','Corsair RM850x 850W Gold','Corsair','Power Supplies',10990,10990,10,'Fully modular','psu','{"meta":"Fully modular","wattage":850}'::jsonb),
  ('psu-1000','Corsair RM1000x 1000W Gold','Corsair','Power Supplies',16990,16990,10,'Fully modular','psu','{"meta":"Fully modular","wattage":1000}'::jsonb)
on conflict (id) do nothing;

-- parts that were already in your shop: just tag them for the PC Builder
update public.products set builder_slot='cpu', builder_specs='{"meta":"14C/20T · LGA1700","socket":"LGA1700","watts":150}'::jsonb where id='intel-i5-14600k' and builder_slot is null;
update public.products set builder_slot='cpu', builder_specs='{"meta":"8C/16T · AM5","socket":"AM5","watts":120}'::jsonb where id='ryzen-7800x3d' and builder_slot is null;
update public.products set builder_slot='motherboard', builder_specs='{"meta":"AM5 · ATX · WiFi 6E","socket":"AM5","form":"ATX","ramType":"DDR5"}'::jsonb where id='gigabyte-b650' and builder_slot is null;
update public.products set builder_slot='motherboard', builder_specs='{"meta":"LGA1700 · ATX · WiFi 6E","socket":"LGA1700","form":"ATX"}'::jsonb where id='asus-b760f' and builder_slot is null;
update public.products set builder_slot='cooler', builder_specs='{"meta":"Dual tower · handles up to ~260W","maxTdp":260}'::jsonb where id='deepcool-ak620' and builder_slot is null;
update public.products set builder_slot='cooler', builder_specs='{"meta":"240mm liquid · handles up to ~300W","maxTdp":300}'::jsonb where id='corsair-h100i' and builder_slot is null;
update public.products set builder_slot='ram', builder_specs='{"meta":"2x8GB","ramType":"DDR5"}'::jsonb where id='kingston-16gb' and builder_slot is null;
update public.products set builder_slot='ram', builder_specs='{"meta":"2x16GB","ramType":"DDR5"}'::jsonb where id='corsair-32gb' and builder_slot is null;
update public.products set builder_slot='gpu', builder_specs='{"meta":"ASUS Dual","watts":160}'::jsonb where id='rtx-4060ti' and builder_slot is null;
update public.products set builder_slot='gpu', builder_specs='{"meta":"GIGABYTE Windforce","watts":200}'::jsonb where id='rtx-4070' and builder_slot is null;
update public.products set builder_slot='storage', builder_specs='{"meta":"7300MB/s"}'::jsonb where id='wd-2tb-nvme' and builder_slot is null;
update public.products set builder_slot='case', builder_specs='{"meta":"Mid-tower · fits ATX & mATX","fits":["ATX","mATX"]}'::jsonb where id='nzxt-h5flow' and builder_slot is null;
update public.products set builder_slot='case', builder_specs='{"meta":"Dual-chamber · fits ATX & mATX","fits":["ATX","mATX"]}'::jsonb where id='lianli-o11' and builder_slot is null;


-- ---------- 4. THE STARTER BUILDS ------------------------------------------

insert into public.builder_presets (id, name, use_case, tagline, parts, sort_order)
values
  ('starter-1080p','Starter 1080p','gaming','Smooth 1080p gaming without overspending.','{"cpu":"cpu-i3-12100f","motherboard":"mb-b760m","cooler":"cool-ak400","ram":"kingston-16gb","gpu":"gpu-7600","storage":"sto-500","case":"case-q300l","psu":"psu-550"}'::jsonb,10),
  ('mainstream-1440p','Mainstream 1440p','gaming','High-refresh 1440p on AMD''s AM5 platform, with room to upgrade.','{"cpu":"cpu-r5-7600","motherboard":"mb-b650m","cooler":"cool-ak400","ram":"corsair-32gb","gpu":"rtx-4070","storage":"sto-1tb","case":"case-4000d","psu":"psu-650"}'::jsonb,20),
  ('intel-value','Intel Value Gaming','gaming','A strong all-rounder on the Intel platform.','{"cpu":"intel-i5-14600k","motherboard":"mb-z790","cooler":"deepcool-ak620","ram":"corsair-32gb","gpu":"rtx-4060ti","storage":"sto-1tb","case":"nzxt-h5flow","psu":"psu-650"}'::jsonb,30),
  ('enthusiast','Enthusiast High-FPS','gaming','X3D gaming CPU paired with a 4K-class graphics card.','{"cpu":"ryzen-7800x3d","motherboard":"gigabyte-b650","cooler":"corsair-h100i","ram":"corsair-32gb","gpu":"gpu-4080s","storage":"wd-2tb-nvme","case":"lianli-o11","psu":"psu-850"}'::jsonb,40),
  ('creator','Creator Workstation','creator','16 cores and 64GB of RAM for rendering, editing and compiling.','{"cpu":"cpu-7950x","motherboard":"mb-x670e","cooler":"corsair-h100i","ram":"ram-64-6000","gpu":"gpu-4070s","storage":"sto-990-2tb","case":"nzxt-h5flow","psu":"psu-850"}'::jsonb,50)
on conflict (id) do nothing;
