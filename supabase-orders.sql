-- =====================================================================
--  R. K. COMPUTERS  |  Stage 2: real orders (cash on delivery)
--
--  HOW TO USE
--    Supabase dashboard > SQL Editor > New query > paste this whole file > Run.
--    Run it AFTER supabase-setup.sql. It is safe to run more than once.
--
--  WHAT IT CREATES
--    store_settings   free-shipping limit, shipping fee and GST % (admins can change them)
--    coupons          discount codes (SAVE10 is added for you)
--    orders           every order placed on the website (only admins can read them)
--    place_order()    the ONLY way the website can create an order. It works out the
--                     real prices, discount, shipping, GST and stock inside Supabase,
--                     so nobody can change a price from their browser.
--    track_order()    lets a customer see their own order by number + email
--    check_coupon()   checks a coupon code at checkout
--    + cancelling an order puts its items back into stock
-- =====================================================================


-- ---------- 1. TABLES ----------------------------------------------------

create table if not exists public.store_settings (
  id                  integer primary key default 1 check (id = 1),
  free_shipping_over  integer not null default 2000 check (free_shipping_over >= 0),
  shipping_fee        integer not null default 249  check (shipping_fee >= 0),
  gst_percent         numeric(4,1) not null default 18 check (gst_percent >= 0 and gst_percent <= 40),
  updated_at          timestamptz not null default now()
);
insert into public.store_settings (id) values (1) on conflict (id) do nothing;

create table if not exists public.coupons (
  code        text primary key check (code = upper(code) and length(code) between 3 and 30),
  percent     integer not null check (percent between 1 and 90),
  is_active   boolean not null default true,
  created_at  timestamptz not null default now()
);
insert into public.coupons (code, percent) values ('SAVE10', 10) on conflict (code) do nothing;

create sequence if not exists public.order_number_seq start 10001;

create table if not exists public.orders (
  id              bigint generated always as identity primary key,
  number          text not null unique,
  created_at      timestamptz not null default now(),
  status          text not null default 'New'
                  check (status in ('New','Processing','Shipped','Delivered','Cancelled')),
  payment_method  text not null default 'cod' check (payment_method in ('cod','online')),
  customer_name   text not null,
  customer_email  text not null,
  customer_phone  text not null,
  address         text not null,
  city            text not null,
  pin_code        text not null,
  state           text not null,
  items           jsonb not null,
  subtotal        integer not null check (subtotal >= 0),
  discount        integer not null default 0 check (discount >= 0),
  shipping        integer not null default 0 check (shipping >= 0),
  tax             integer not null default 0 check (tax >= 0),
  total           integer not null check (total >= 0),
  coupon_code     text
);
create index if not exists orders_created_idx on public.orders (created_at desc);
create index if not exists orders_email_idx   on public.orders (lower(customer_email), created_at desc);


-- ---------- 2. SECURITY --------------------------------------------------

alter table public.store_settings enable row level security;
alter table public.coupons        enable row level security;
alter table public.orders         enable row level security;

-- start from nothing, then give back only what is needed
revoke all on public.store_settings from anon, authenticated;
revoke all on public.coupons        from anon, authenticated;
revoke all on public.orders         from anon, authenticated;

-- settings: everyone can read (the cart needs them); only admins can change
grant select on public.store_settings to anon, authenticated;
grant update (free_shipping_over, shipping_fee, gst_percent, updated_at) on public.store_settings to authenticated;
drop policy if exists "Anyone can read settings" on public.store_settings;
create policy "Anyone can read settings" on public.store_settings
  for select to anon, authenticated using (true);
drop policy if exists "Admins can change settings" on public.store_settings;
create policy "Admins can change settings" on public.store_settings
  for update to authenticated using (public.is_admin()) with check (public.is_admin());

-- coupons: admins only (customers check a code through check_coupon())
grant select, insert, update, delete on public.coupons to authenticated;
drop policy if exists "Admins manage coupons" on public.coupons;
create policy "Admins manage coupons" on public.coupons
  for all to authenticated using (public.is_admin()) with check (public.is_admin());

-- orders: admins can read them and change the STATUS only. Nobody can create,
-- edit prices of, or delete an order directly. Orders are created by place_order().
grant select on public.orders to authenticated;
grant update (status) on public.orders to authenticated;
drop policy if exists "Admins can read orders" on public.orders;
create policy "Admins can read orders" on public.orders
  for select to authenticated using (public.is_admin());
drop policy if exists "Admins can update order status" on public.orders;
create policy "Admins can update order status" on public.orders
  for update to authenticated using (public.is_admin()) with check (public.is_admin());


-- ---------- 3. STATUS RULES + STOCK RETURN ON CANCEL ---------------------

create or replace function public.orders_status_guard()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.status is distinct from old.status then
    if old.status = 'Cancelled' then
      raise exception 'A cancelled order cannot be re-opened. Ask the customer to place a new order.';
    end if;
    if new.status = 'Cancelled' then
      -- put the items back into stock
      update public.products p
         set stock_qty = p.stock_qty + (i.value->>'qty')::integer
        from jsonb_array_elements(old.items) as i(value)
       where p.id = i.value->>'id';
    end if;
  end if;
  return new;
end;
$$;
drop trigger if exists orders_status_guard on public.orders;
create trigger orders_status_guard before update on public.orders
  for each row execute function public.orders_status_guard();


-- ---------- 4. check_coupon(): is this code valid? -----------------------

create or replace function public.check_coupon(p_code text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_pct integer;
begin
  select percent into v_pct from public.coupons
   where code = upper(btrim(coalesce(p_code,''))) and is_active;
  if v_pct is null then return jsonb_build_object('valid', false); end if;
  return jsonb_build_object('valid', true, 'percent', v_pct);
end;
$$;


-- ---------- 5. place_order(): the only way an order is created -----------

create or replace function public.place_order(p_items jsonb, p_customer jsonb, p_coupon text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  r          record;
  prod       public.products%rowtype;
  st         public.store_settings%rowtype;
  v_name     text := btrim(coalesce(p_customer->>'name',''));
  v_email    text := lower(btrim(coalesce(p_customer->>'email','')));
  v_phone    text := btrim(coalesce(p_customer->>'phone',''));
  v_addr     text := btrim(coalesce(p_customer->>'address',''));
  v_city     text := btrim(coalesce(p_customer->>'city',''));
  v_pin      text := btrim(coalesce(p_customer->>'pin',''));
  v_state    text := btrim(coalesce(p_customer->>'state',''));
  v_code     text := upper(btrim(coalesce(p_coupon,'')));
  v_pct      integer := 0;
  v_items    jsonb := '[]'::jsonb;
  v_sub      integer := 0;
  v_disc     integer := 0;
  v_ship     integer := 0;
  v_tax      integer := 0;
  v_total    integer := 0;
  v_number   text;
  v_created  timestamptz;
begin
  -- who is ordering
  if length(v_name) < 2 or length(v_name) > 100 then raise exception 'Please enter your full name.'; end if;
  if length(v_email) > 254 or v_email !~ '^[^@[:space:]]+@[^@[:space:]]+[.][^@[:space:]]+$' then raise exception 'Please enter a valid email address.'; end if;
  if length(v_phone) > 25 or length(regexp_replace(v_phone,'[^0-9]','','g')) not between 7 and 15 then raise exception 'Please enter a valid phone number.'; end if;
  if length(v_addr) < 5 or length(v_addr) > 300 then raise exception 'Please enter your full address.'; end if;
  if length(v_city) < 2 or length(v_city) > 80 then raise exception 'Please enter your city.'; end if;
  if v_pin !~ '^[0-9A-Za-z -]{4,10}$' then raise exception 'Please enter a valid PIN code.'; end if;
  if length(v_state) < 2 or length(v_state) > 80 then raise exception 'Please enter your state.'; end if;

  -- the cart
  if p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) not between 1 and 30 then
    raise exception 'Your cart is empty.';
  end if;
  if exists (
    select 1 from jsonb_array_elements(p_items) e
     where jsonb_typeof(e) <> 'object' or coalesce(e->>'id','') = '' or coalesce(e->>'qty','') !~ '^[1-9][0-9]{0,2}$'
  ) then raise exception 'Some items in your cart are invalid. Please refresh and try again.'; end if;

  -- slow down bots that try to empty your stock
  if (select count(*) from public.orders where customer_email = v_email and created_at > now() - interval '1 hour') >= 5 then
    raise exception 'Too many orders from this email in the last hour. Please try again later.';
  end if;

  if v_code <> '' then
    select percent into v_pct from public.coupons where code = v_code and is_active;
    if v_pct is null then raise exception 'That coupon code is invalid or has expired.'; end if;
  end if;

  -- lock each product, check stock, take the REAL price from the database
  for r in
    select e->>'id' as id, sum((e->>'qty')::integer)::integer as qty
      from jsonb_array_elements(p_items) e
     group by e->>'id' order by e->>'id'
  loop
    select * into prod from public.products where id = r.id and is_active for update;
    if not found then
      raise exception 'Sorry, an item in your cart is no longer available. Please refresh your cart.';
    end if;
    if prod.stock_qty <= 0 then
      raise exception '"%" is out of stock.', prod.name;
    elsif prod.stock_qty < r.qty then
      raise exception 'Only % of "%" left in stock. Please lower the quantity.', prod.stock_qty, prod.name;
    end if;
    update public.products set stock_qty = stock_qty - r.qty where id = prod.id;
    v_sub := v_sub + prod.price * r.qty;
    v_items := v_items || jsonb_build_array(jsonb_build_object(
      'id', prod.id, 'name', prod.name, 'qty', r.qty, 'price', prod.price, 'img', prod.image));
  end loop;

  select * into st from public.store_settings where id = 1;
  v_disc  := round(v_sub * v_pct / 100.0)::integer;
  v_ship  := case when v_sub > st.free_shipping_over then 0 else st.shipping_fee end;
  v_tax   := round((v_sub - v_disc) * st.gst_percent / 100.0)::integer;
  v_total := v_sub - v_disc + v_ship + v_tax;

  v_number := 'RK-' || nextval('public.order_number_seq');
  insert into public.orders
    (number, payment_method, customer_name, customer_email, customer_phone, address, city, pin_code, state,
     items, subtotal, discount, shipping, tax, total, coupon_code)
  values
    (v_number, 'cod', v_name, v_email, v_phone, v_addr, v_city, v_pin, v_state,
     v_items, v_sub, v_disc, v_ship, v_tax, v_total, nullif(v_code,''))
  returning created_at into v_created;

  return jsonb_build_object(
    'number', v_number, 'created_at', v_created, 'status', 'New', 'payment_method', 'cod',
    'customer_name', v_name, 'customer_email', v_email, 'items', v_items,
    'subtotal', v_sub, 'discount', v_disc, 'shipping', v_ship, 'tax', v_tax, 'total', v_total);
end;
$$;


-- ---------- 6. track_order(): a customer sees THEIR order only -----------

create or replace function public.track_order(p_number text, p_email text)
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('number', o.number, 'created_at', o.created_at, 'status', o.status,
                            'total', o.total, 'items', o.items)
    from public.orders o
   where upper(o.number) = upper(btrim(coalesce(p_number,'')))
     and o.customer_email = lower(btrim(coalesce(p_email,'')))
   limit 1;
$$;


-- ---------- 7. who may call the functions --------------------------------

revoke all on function public.place_order(jsonb, jsonb, text) from public;
revoke all on function public.check_coupon(text)              from public;
revoke all on function public.track_order(text, text)         from public;
grant execute on function public.place_order(jsonb, jsonb, text) to anon, authenticated;
grant execute on function public.check_coupon(text)              to anon, authenticated;
grant execute on function public.track_order(text, text)         to anon, authenticated;
