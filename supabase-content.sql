-- =====================================================================
--  R. K. COMPUTERS  |  Product content: images, details and real reviews
--
--  HOW TO USE
--    Supabase dashboard > SQL Editor > New query > paste this whole file > Run.
--    Run it AFTER supabase-setup.sql and supabase-orders.sql. Safe to run twice.
--
--  WHAT IT DOES
--    1. Product details you can edit: warranty, highlights, specs table.
--    2. Store-wide text you can edit: delivery, returns, EMI offer, top banner.
--    3. Real customer reviews (they appear only after you approve them) and
--       star ratings that are calculated from those approved reviews.
--       The old made-up ratings and review counts are reset to zero.
--    4. A public "product-images" storage bucket so you can upload your own photos
--       from the admin (admins only can upload, anyone can view).
--    5. Removes the demo-template image links that were copied from another
--       website, so the shop shows a clean placeholder until you upload a photo.
-- =====================================================================


-- ---------- 1. PRODUCT DETAILS --------------------------------------------

alter table public.products add column if not exists warranty   text  not null default '';
alter table public.products add column if not exists highlights jsonb not null default '[]'::jsonb;
alter table public.products add column if not exists specs      jsonb not null default '[]'::jsonb;

do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'products_highlights_check') then
    alter table public.products add constraint products_highlights_check
      check (jsonb_typeof(highlights) = 'array' and jsonb_array_length(highlights) <= 8);
  end if;
  if not exists (select 1 from pg_constraint where conname = 'products_specs_check') then
    alter table public.products add constraint products_specs_check
      check (jsonb_typeof(specs) = 'array' and jsonb_array_length(specs) <= 25);
  end if;
  if not exists (select 1 from pg_constraint where conname = 'products_warranty_len') then
    alter table public.products add constraint products_warranty_len check (length(warranty) <= 120);
  end if;
end $$;


-- ---------- 2. STORE-WIDE TEXT --------------------------------------------

alter table public.store_settings add column if not exists default_warranty   text    not null default '';
alter table public.store_settings add column if not exists delivery_text      text    not null default '2–4 business days across India';
alter table public.store_settings add column if not exists returns_text       text    not null default '7-day easy return if unopened';
alter table public.store_settings add column if not exists default_highlights jsonb   not null default '["Cash on delivery available","GST invoice included"]'::jsonb;
alter table public.store_settings add column if not exists emi_enabled        boolean not null default false;
alter table public.store_settings add column if not exists emi_text           text    not null default 'No-cost EMI available';
alter table public.store_settings add column if not exists banner_text        text    not null default 'Cash on delivery available · 100% genuine, authorised stock';

grant update (default_warranty, delivery_text, returns_text, default_highlights, emi_enabled, emi_text, banner_text)
  on public.store_settings to authenticated;


-- ---------- 3. REAL REVIEWS ------------------------------------------------

create table if not exists public.reviews (
  id          bigint generated always as identity primary key,
  product_id  text not null references public.products(id) on delete cascade,
  name        text not null check (length(name) between 2 and 60),
  email       text not null,                       -- private: never shown to visitors
  rating      integer not null check (rating between 1 and 5),
  body        text not null check (length(body) between 10 and 1000),
  status      text not null default 'pending' check (status in ('pending','approved','rejected')),
  verified    boolean not null default false,      -- true when the email has a delivered order for this product
  created_at  timestamptz not null default now()
);
create index if not exists reviews_product_idx on public.reviews (product_id, status, created_at desc);

alter table public.reviews enable row level security;
revoke all on public.reviews from anon, authenticated;

-- visitors: see approved reviews only, and never the email column
grant select (id, product_id, name, rating, body, verified, created_at) on public.reviews to anon;
drop policy if exists "Anyone can read approved reviews" on public.reviews;
create policy "Anyone can read approved reviews" on public.reviews
  for select to anon using (status = 'approved');

-- admins: read everything, approve / reject, delete
grant select, delete on public.reviews to authenticated;
grant update (status) on public.reviews to authenticated;
drop policy if exists "Admins read reviews" on public.reviews;
create policy "Admins read reviews" on public.reviews
  for select to authenticated using (public.is_admin());
drop policy if exists "Admins moderate reviews" on public.reviews;
create policy "Admins moderate reviews" on public.reviews
  for update to authenticated using (public.is_admin()) with check (public.is_admin());
drop policy if exists "Admins delete reviews" on public.reviews;
create policy "Admins delete reviews" on public.reviews
  for delete to authenticated using (public.is_admin());

-- ratings shown on the shop are calculated from APPROVED reviews only
create or replace function public.refresh_product_rating(p_id text)
returns void language sql security definer set search_path = public as $$
  update public.products p set
    rating       = coalesce((select round(avg(r.rating)::numeric, 1) from public.reviews r where r.product_id = p.id and r.status = 'approved'), 0),
    review_count = (select count(*) from public.reviews r where r.product_id = p.id and r.status = 'approved')
  where p.id = p_id;
$$;

create or replace function public.reviews_refresh_trigger()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if tg_op in ('INSERT','UPDATE') then perform public.refresh_product_rating(new.product_id); end if;
  if tg_op in ('UPDATE','DELETE') then perform public.refresh_product_rating(old.product_id); end if;
  return null;
end;
$$;
drop trigger if exists reviews_refresh on public.reviews;
create trigger reviews_refresh after insert or update or delete on public.reviews
  for each row execute function public.reviews_refresh_trigger();

-- the only way a visitor can leave a review (it starts as "pending")
create or replace function public.submit_review(p_product text, p_name text, p_email text, p_rating integer, p_body text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_name  text := btrim(coalesce(p_name,''));
  v_email text := lower(btrim(coalesce(p_email,'')));
  v_body  text := btrim(coalesce(p_body,''));
  v_ver   boolean;
begin
  if length(v_name) < 2 or length(v_name) > 60 then raise exception 'Please enter your name.'; end if;
  if length(v_email) > 254 or v_email !~ '^[^@[:space:]]+@[^@[:space:]]+[.][^@[:space:]]+$' then
    raise exception 'Please enter a valid email address. It is kept private.';
  end if;
  if p_rating is null or p_rating not between 1 and 5 then raise exception 'Please choose a rating from 1 to 5.'; end if;
  if length(v_body) < 10 then raise exception 'Please write at least a few words (10 characters or more).'; end if;
  if length(v_body) > 1000 then raise exception 'Please keep your review under 1000 characters.'; end if;
  if not exists (select 1 from public.products where id = p_product and is_active) then
    raise exception 'That product could not be found.';
  end if;
  if exists (select 1 from public.reviews where product_id = p_product and lower(email) = v_email) then
    raise exception 'You have already reviewed this product. Thank you!';
  end if;
  if (select count(*) from public.reviews where lower(email) = v_email and created_at > now() - interval '1 day') >= 5 then
    raise exception 'Too many reviews from this email today. Please try again tomorrow.';
  end if;

  v_ver := exists (
    select 1 from public.orders o
     where o.customer_email = v_email and o.status = 'Delivered'
       and o.items @> jsonb_build_array(jsonb_build_object('id', p_product))
  );
  insert into public.reviews (product_id, name, email, rating, body, verified)
  values (p_product, v_name, v_email, p_rating, v_body, v_ver);
  return jsonb_build_object('ok', true, 'verified', v_ver);
end;
$$;
revoke all on function public.submit_review(text, text, text, integer, text) from public;
grant execute on function public.submit_review(text, text, text, integer, text) to anon, authenticated;

-- reset the old made-up ratings and review counts (recalculated from real reviews)
do $$ declare r record; begin
  for r in select id from public.products loop perform public.refresh_product_rating(r.id); end loop;
end $$;


-- ---------- 4. PRODUCT IMAGES (storage) ------------------------------------

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('product-images', 'product-images', true, 2097152, array['image/jpeg','image/png','image/webp'])
on conflict (id) do update
  set public = true, file_size_limit = 2097152, allowed_mime_types = array['image/jpeg','image/png','image/webp'];

drop policy if exists "Admins upload product images" on storage.objects;
create policy "Admins upload product images" on storage.objects
  for insert to authenticated with check (bucket_id = 'product-images' and public.is_admin());
drop policy if exists "Admins replace product images" on storage.objects;
create policy "Admins replace product images" on storage.objects
  for update to authenticated using (bucket_id = 'product-images' and public.is_admin());
drop policy if exists "Admins delete product images" on storage.objects;
create policy "Admins delete product images" on storage.objects
  for delete to authenticated using (bucket_id = 'product-images' and public.is_admin());


-- ---------- 5. REMOVE THE COPIED DEMO-TEMPLATE IMAGES ----------------------

update public.products
   set image = '', gallery = '[]'::jsonb
 where image like 'https://codervent.com/%';
