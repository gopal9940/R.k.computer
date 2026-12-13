-- =====================================================================
--  R. K. COMPUTERS  |  Order emails
--
--  HOW TO USE
--    Supabase dashboard > SQL Editor > New query > paste this whole file > Run.
--    Run it AFTER the other .sql files. Safe to run twice.
--    Then open the admin > Emails and follow the 4 steps shown there.
--
--  WHAT IT DOES
--    * When an order is placed, you get a "new order" email, and the customer
--      gets a confirmation.
--    * When you mark an order Shipped, Delivered or Cancelled in the admin,
--      the customer gets an email about it.
--    * Emails are sent through Resend (resend.com) using your own API key.
--      Everything runs inside Supabase: there is no server to set up.
--    * An email problem can NEVER stop an order from being placed.
--
--  NOTHING IS SENT until you switch it on in the admin (Emails page).
-- =====================================================================


-- ---------- 0. SENDING TOOLS (Supabase provides these) ----------------------

do $$ begin
  create extension if not exists pg_net;
exception when others then
  raise notice 'pg_net could not be enabled here. In Supabase open Database > Extensions and switch on pg_net.';
end $$;


-- ---------- 1. SETTINGS (admins only) ---------------------------------------

create table if not exists public.email_settings (
  id                         integer primary key default 1 check (id = 1),
  enabled                    boolean not null default false,
  from_name                  text    not null default 'R. K. Computers' check (length(from_name) <= 60),
  from_email                 text    not null default 'onboarding@resend.dev' check (length(from_email) <= 120),
  reply_to                   text    not null default '' check (length(reply_to) <= 120),
  owner_email                text    not null default '' check (length(owner_email) <= 120),
  site_url                   text    not null default '' check (length(site_url) <= 200),
  footer_note                text    not null default '' check (length(footer_note) <= 300),
  send_owner_new_order       boolean not null default true,
  send_customer_confirmation boolean not null default true,
  send_customer_shipped      boolean not null default true,
  send_customer_delivered    boolean not null default true,
  send_customer_cancelled    boolean not null default true,
  updated_at                 timestamptz not null default now()
);
insert into public.email_settings (id) values (1) on conflict (id) do nothing;

alter table public.email_settings enable row level security;
revoke all on public.email_settings from anon, authenticated;
grant select on public.email_settings to authenticated;
grant update (enabled, from_name, from_email, reply_to, owner_email, site_url, footer_note,
              send_owner_new_order, send_customer_confirmation, send_customer_shipped,
              send_customer_delivered, send_customer_cancelled, updated_at)
  on public.email_settings to authenticated;
drop policy if exists "Admins read email settings" on public.email_settings;
create policy "Admins read email settings" on public.email_settings
  for select to authenticated using (public.is_admin());
drop policy if exists "Admins change email settings" on public.email_settings;
create policy "Admins change email settings" on public.email_settings
  for update to authenticated using (public.is_admin()) with check (public.is_admin());

-- your Resend API key: stored here, never shown again, never readable from the website or the admin
create table if not exists public.email_secret (
  id       integer primary key default 1 check (id = 1),
  api_key  text not null default ''
);
insert into public.email_secret (id) values (1) on conflict (id) do nothing;
alter table public.email_secret enable row level security;
revoke all on public.email_secret from anon, authenticated;


-- ---------- 2. THE OUTBOX (a log of every email) ----------------------------

create table if not exists public.email_queue (
  id            bigint generated always as identity primary key,
  created_at    timestamptz not null default now(),
  kind          text not null check (kind in ('order_placed','order_shipped','order_delivered','order_cancelled','owner_new_order','test')),
  to_email      text not null,
  subject       text not null,
  html          text not null,
  body_text     text not null default '',
  order_number  text,
  status        text not null default 'pending' check (status in ('pending','sending','sent','failed','skipped')),
  attempts      integer not null default 0,
  request_id    bigint,
  request_at    timestamptz,
  last_error    text,
  sent_at       timestamptz
);
alter table public.email_queue add column if not exists request_at timestamptz;
create index if not exists email_queue_status_idx  on public.email_queue (status, created_at);
create index if not exists email_queue_created_idx on public.email_queue (created_at desc);

alter table public.email_queue enable row level security;
revoke all on public.email_queue from anon, authenticated;
grant select on public.email_queue to authenticated;
drop policy if exists "Admins read the email log" on public.email_queue;
create policy "Admins read the email log" on public.email_queue
  for select to authenticated using (public.is_admin());


-- ---------- 3. WRITING THE EMAILS -------------------------------------------

create or replace function public.email_esc(t text) returns text language sql immutable as $$
  select replace(replace(replace(replace(replace(coalesce(t,''),'&','&amp;'),'<','&lt;'),'>','&gt;'),'"','&quot;'),'''','&#39;');
$$;

-- 1234567 -> ₹12,34,567 (Indian digit grouping)
create or replace function public.email_inr(n bigint) returns text language plpgsql immutable as $$
declare s text := abs(n)::text; r text;
begin
  if length(s) <= 3 then r := s;
  else r := regexp_replace(substr(s, 1, length(s) - 3), '(\d)(?=(\d\d)+$)', '\1,', 'g') || ',' || right(s, 3);
  end if;
  return case when n < 0 then '-₹' else '₹' end || r;
end;
$$;

create or replace function public.email_site_link(s public.email_settings, path text) returns text
language sql immutable as $$
  select case when s.site_url = '' then '' else regexp_replace(s.site_url, '/+$', '') || '/' || path end;
$$;

create or replace function public.email_wrap(p_title text, p_body text, s public.email_settings) returns text
language plpgsql stable security definer set search_path = public as $$
declare c jsonb; store text; phone text; mail text; foot text;
begin
  select coalesce(site_content->'contact', '{}'::jsonb) into c from public.store_settings where id = 1;
  store := coalesce(nullif(c->>'storeName',''), s.from_name);
  phone := coalesce(c->>'phone',''); mail := coalesce(c->>'email','');
  foot := public.email_esc(store) || case when phone <> '' then ' &middot; ' || public.email_esc(phone) else '' end
          || case when mail <> '' then ' &middot; ' || public.email_esc(mail) else '' end;
  return '<!doctype html><html><body style="margin:0;padding:0;background:#f3f4f8;font-family:Arial,Helvetica,sans-serif;color:#1c1e2e">'
    || '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#f3f4f8;padding:24px 12px"><tr><td align="center">'
    || '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:600px;background:#ffffff;border-radius:14px;overflow:hidden">'
    || '<tr><td style="background:#5b2bd6;padding:18px 24px;color:#ffffff;font-size:18px;font-weight:bold">' || public.email_esc(store) || '</td></tr>'
    || '<tr><td style="padding:24px"><h1 style="margin:0 0 14px;font-size:21px">' || public.email_esc(p_title) || '</h1>' || p_body || '</td></tr>'
    || '<tr><td style="padding:16px 24px;background:#f7f7fb;color:#6b6f85;font-size:12px;line-height:1.5">'
    ||   case when s.footer_note <> '' then public.email_esc(s.footer_note) || '<br>' else '' end || foot
    || '</td></tr></table></td></tr></table></body></html>';
end;
$$;

-- items, totals and delivery address
create or replace function public.email_order_block(o public.orders) returns text
language plpgsql immutable as $$
declare rows_html text := ''; it jsonb;
  td text := 'padding:8px 0;border-bottom:1px solid #ececf3;font-size:14px';
begin
  for it in select value from jsonb_array_elements(o.items) loop
    rows_html := rows_html || '<tr><td style="' || td || '">' || public.email_esc(it->>'name') || ' &times; ' || public.email_esc(it->>'qty')
      || '</td><td align="right" style="' || td || ';white-space:nowrap">' || public.email_inr(((it->>'price')::bigint) * ((it->>'qty')::bigint)) || '</td></tr>';
  end loop;
  return '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="margin:14px 0">' || rows_html
    || '<tr><td style="padding:6px 0;font-size:13px;color:#6b6f85">Subtotal</td><td align="right" style="font-size:13px;color:#6b6f85">' || public.email_inr(o.subtotal) || '</td></tr>'
    || case when o.discount > 0 then '<tr><td style="padding:2px 0;font-size:13px;color:#6b6f85">Discount' || case when o.coupon_code is not null then ' (' || public.email_esc(o.coupon_code) || ')' else '' end || '</td><td align="right" style="font-size:13px;color:#6b6f85">-' || public.email_inr(o.discount) || '</td></tr>' else '' end
    || '<tr><td style="padding:2px 0;font-size:13px;color:#6b6f85">Shipping</td><td align="right" style="font-size:13px;color:#6b6f85">' || case when o.shipping = 0 then 'Free' else public.email_inr(o.shipping) end || '</td></tr>'
    || '<tr><td style="padding:2px 0;font-size:13px;color:#6b6f85">GST</td><td align="right" style="font-size:13px;color:#6b6f85">' || public.email_inr(o.tax) || '</td></tr>'
    || '<tr><td style="padding:10px 0 0;font-size:16px;font-weight:bold">Total</td><td align="right" style="padding:10px 0 0;font-size:16px;font-weight:bold">' || public.email_inr(o.total) || '</td></tr></table>'
    || '<p style="margin:14px 0 4px;font-size:13px;color:#6b6f85">Deliver to</p><p style="margin:0;font-size:14px;line-height:1.5">'
    || public.email_esc(o.customer_name) || '<br>' || public.email_esc(o.address) || '<br>' || public.email_esc(o.city) || ', ' || public.email_esc(o.state) || ' ' || public.email_esc(o.pin_code)
    || '<br>' || public.email_esc(o.customer_phone) || '</p>';
end;
$$;

create or replace function public.email_order_text(o public.orders) returns text
language plpgsql immutable as $$
declare t text := ''; it jsonb;
begin
  for it in select value from jsonb_array_elements(o.items) loop
    t := t || '- ' || (it->>'name') || ' x ' || (it->>'qty') || '  ' || public.email_inr(((it->>'price')::bigint) * ((it->>'qty')::bigint)) || E'\n';
  end loop;
  return t || E'\nSubtotal: ' || public.email_inr(o.subtotal)
    || case when o.discount > 0 then E'\nDiscount: -' || public.email_inr(o.discount) else '' end
    || E'\nShipping: ' || case when o.shipping = 0 then 'Free' else public.email_inr(o.shipping) end
    || E'\nGST: ' || public.email_inr(o.tax) || E'\nTotal: ' || public.email_inr(o.total)
    || E'\n\nDeliver to:\n' || o.customer_name || E'\n' || o.address || E'\n' || o.city || ', ' || o.state || ' ' || o.pin_code || E'\n' || o.customer_phone;
end;
$$;

-- free mailbox providers can never be used as a sender address (email services reject them)
create or replace function public.email_is_freemail(addr text) returns boolean language sql immutable as $$
  select lower(split_part(coalesce(addr, ''), '@', 2)) in ('gmail.com','googlemail.com','yahoo.com','yahoo.in','yahoo.co.in','ymail.com','outlook.com','hotmail.com',
    'live.com','msn.com','icloud.com','me.com','aol.com','proton.me','protonmail.com','rediffmail.com','zoho.com','gmx.com','mail.com');
$$;

-- put one email in the outbox
create or replace function public.queue_email(p_kind text, p_to text, p_subject text, p_html text, p_text text, p_order text)
returns void language sql security definer set search_path = public as $$
  insert into public.email_queue (kind, to_email, subject, html, body_text, order_number) values (p_kind, p_to, p_subject, p_html, p_text, p_order);
$$;

-- decides which emails an order event needs and writes them
create or replace function public.enqueue_order_email(o public.orders, op text, old_status text)
returns void language plpgsql security definer set search_path = public as $$
declare
  s public.email_settings; c jsonb; store text; first_name text; link text; body text; pay text; extra text := ''; it jsonb;
begin
  select * into s from public.email_settings where id = 1;
  if not s.enabled then return; end if;
  select coalesce(site_content->'contact', '{}'::jsonb) into c from public.store_settings where id = 1;
  store := coalesce(nullif(c->>'storeName',''), s.from_name);
  first_name := split_part(btrim(o.customer_name), ' ', 1);
  pay := '<div style="background:#f4f0ff;border-radius:10px;padding:12px 14px;font-size:14px;margin:12px 0">Payment: <b>Cash on delivery</b>. Please keep <b>' || public.email_inr(o.total) || '</b> ready when your order arrives.</div>';
  link := public.email_site_link(s, 'track-order.html');

  if op = 'INSERT' then
    if s.send_customer_confirmation then
      body := '<p style="font-size:15px;line-height:1.5">Hi ' || public.email_esc(first_name) || ', thank you for your order. We have received it and will confirm it shortly. Your order number is <b>' || public.email_esc(o.number) || '</b>.</p>'
        || pay || public.email_order_block(o)
        || case when link <> '' then '<p style="font-size:14px;line-height:1.5;margin-top:16px">Track your order any time with your order number and this email address: <a href="' || public.email_esc(link) || '">' || public.email_esc(link) || '</a></p>' else '' end;
      perform public.queue_email('order_placed', o.customer_email, 'Order ' || o.number || ' received - ' || store,
        public.email_wrap('Thank you for your order, ' || first_name || '!', body, s),
        'Hi ' || first_name || E',\n\nThank you for your order ' || o.number || E'. Payment: cash on delivery, keep ' || public.email_inr(o.total) || E' ready.\n\n' || public.email_order_text(o) || case when link <> '' then E'\n\nTrack it: ' || link else '' end, o.number);
    end if;
    if s.send_owner_new_order and s.owner_email <> '' then
      body := '<p style="font-size:15px;line-height:1.5"><b>' || public.email_esc(o.customer_name) || '</b> just placed order <b>' || public.email_esc(o.number) || '</b> for <b>' || public.email_inr(o.total) || '</b> (cash on delivery).</p>'
        || '<p style="font-size:14px;margin:6px 0">Phone: ' || public.email_esc(o.customer_phone) || '<br>Email: ' || public.email_esc(o.customer_email) || '</p>'
        || public.email_order_block(o)
        || case when s.site_url <> '' then '<p style="font-size:14px;margin-top:16px"><a href="' || public.email_esc(public.email_site_link(s, 'admin-orders.html?q=' || o.number)) || '">Open this order in the admin</a></p>' else '' end;
      perform public.queue_email('owner_new_order', s.owner_email, 'New order ' || o.number || ' - ' || public.email_inr(o.total) || ' (COD)',
        public.email_wrap('New order ' || o.number, body, s),
        'New order ' || o.number || ' from ' || o.customer_name || ' (' || o.customer_phone || E') for ' || public.email_inr(o.total) || E' (COD)\n\n' || public.email_order_text(o), o.number);
    end if;

  elsif op = 'UPDATE' and old_status is distinct from o.status then
    if o.status = 'Shipped' and s.send_customer_shipped then
      body := '<p style="font-size:15px;line-height:1.5">Hi ' || public.email_esc(first_name) || ', good news: your order <b>' || public.email_esc(o.number) || '</b> has been shipped and is on its way to you.</p>' || pay || public.email_order_block(o)
        || case when link <> '' then '<p style="font-size:14px;margin-top:16px">Track it: <a href="' || public.email_esc(link) || '">' || public.email_esc(link) || '</a></p>' else '' end;
      perform public.queue_email('order_shipped', o.customer_email, 'Your order ' || o.number || ' is on its way',
        public.email_wrap('Your order is on its way', body, s),
        'Hi ' || first_name || E',\n\nYour order ' || o.number || E' has been shipped. Payment: cash on delivery, keep ' || public.email_inr(o.total) || E' ready.\n\n' || public.email_order_text(o), o.number);
    elsif o.status = 'Delivered' and s.send_customer_delivered then
      for it in select value from jsonb_array_elements(o.items) loop
        if s.site_url <> '' then
          extra := extra || '<li style="margin:4px 0"><a href="' || public.email_esc(public.email_site_link(s, 'product.html?id=' || (it->>'id') || '#reviewsRoot')) || '">' || public.email_esc(it->>'name') || '</a></li>';
        end if;
      end loop;
      body := '<p style="font-size:15px;line-height:1.5">Hi ' || public.email_esc(first_name) || ', your order <b>' || public.email_esc(o.number) || '</b> has been delivered. Thank you for shopping with us!</p>'
        || case when extra <> '' then '<p style="font-size:14px;line-height:1.5">How did it go? Your review helps other shoppers:</p><ul style="font-size:14px;padding-left:18px">' || extra || '</ul>' else '' end;
      perform public.queue_email('order_delivered', o.customer_email, 'Your order ' || o.number || ' was delivered',
        public.email_wrap('Delivered. Thank you!', body, s),
        'Hi ' || first_name || E',\n\nYour order ' || o.number || E' has been delivered. Thank you for shopping with us!', o.number);
    elsif o.status = 'Cancelled' and s.send_customer_cancelled then
      body := '<p style="font-size:15px;line-height:1.5">Hi ' || public.email_esc(first_name) || ', your order <b>' || public.email_esc(o.number) || '</b> has been cancelled. Nothing is due, because you had not paid online.</p>'
        || '<p style="font-size:14px;line-height:1.5">If you did not expect this, just reply to this email'
        || case when coalesce(c->>'phone','') <> '' then ' or call us on ' || public.email_esc(c->>'phone') else '' end || '.</p>';
      perform public.queue_email('order_cancelled', o.customer_email, 'Your order ' || o.number || ' was cancelled',
        public.email_wrap('Your order was cancelled', body, s),
        'Hi ' || first_name || E',\n\nYour order ' || o.number || E' has been cancelled. Nothing is due. If you did not expect this, reply to this email.', o.number);
    end if;
  end if;

  perform public.dispatch_emails();
end;
$$;


-- ---------- 4. SENDING (through Resend) -------------------------------------

-- checks what the sending service answered and updates the log
create or replace function public.reconcile_emails() returns void
language plpgsql security definer set search_path = public as $$
declare q record; resp record;
begin
  for q in select * from public.email_queue where status = 'sending' loop
    begin
      select * into resp from net._http_response where id = q.request_id;
      if found then
        if resp.status_code between 200 and 299 then
          update public.email_queue set status = 'sent', sent_at = now(), last_error = null where id = q.id;
        else
          update public.email_queue set status = case when attempts >= 5 then 'failed' else 'pending' end,
                 last_error = left(coalesce('Resend said ' || resp.status_code || ': ' || resp.content, resp.error_msg, 'No answer'), 400)
           where id = q.id;
        end if;
      elsif coalesce(q.request_at, q.created_at) < now() - interval '10 minutes' then
        update public.email_queue set status = case when attempts >= 5 then 'failed' else 'pending' end, last_error = 'No answer from the sending service. Will retry.' where id = q.id;
      end if;
    exception when others then null;
    end;
  end loop;
  delete from public.email_queue where created_at < now() - interval '90 days';
end;
$$;

create or replace function public.dispatch_emails() returns integer
language plpgsql security definer set search_path = public as $$
declare s public.email_settings; k text; q record; n integer := 0; sender text; reply text; payload jsonb; rid bigint; c jsonb; customer boolean; unusable boolean; test_sender text;
begin
  begin
    select * into s from public.email_settings where id = 1;
    if not s.enabled then return 0; end if;
    select api_key into k from public.email_secret where id = 1;
    select coalesce(site_content->'contact', '{}'::jsonb) into c from public.store_settings where id = 1;
    unusable := lower(s.from_email) like '%@resend.dev' or public.email_is_freemail(s.from_email);   -- no own domain yet
    sender := '"' || replace(s.from_name, '"', '') || '" <' || case when unusable then 'onboarding@resend.dev' else s.from_email end || '>';
    reply := coalesce(nullif(s.reply_to, ''), nullif(c->>'email', ''));

    for q in select * from public.email_queue where status = 'pending' and attempts < 5 order by id limit 20 loop
      customer := q.kind in ('order_placed','order_shipped','order_delivered','order_cancelled');
      if coalesce(k, '') = '' then
        update public.email_queue set last_error = 'No Resend API key saved yet. Add it in Admin > Emails.' where id = q.id;
        continue;
      end if;
      if customer and unusable then
        update public.email_queue set status = 'skipped', last_error = case when public.email_is_freemail(s.from_email)
          then 'A Gmail, Yahoo or Outlook address cannot be used as the sender. Customer emails need an address on your own domain (Admin > Emails, step 3).'
          else 'Customer emails need a sender address on your own domain (Admin > Emails, step 3).' end where id = q.id;
        continue;
      end if;
      begin
        payload := jsonb_build_object('from', sender, 'to', jsonb_build_array(q.to_email), 'subject', q.subject, 'html', q.html, 'text', q.body_text);
        if reply is not null then payload := payload || jsonb_build_object('reply_to', reply); end if;
        select net.http_post(url := 'https://api.resend.com/emails',
                             headers := jsonb_build_object('Authorization', 'Bearer ' || k, 'Content-Type', 'application/json'),
                             body := payload, timeout_milliseconds := 15000) into rid;
        update public.email_queue set status = 'sending', request_id = rid, request_at = now(), attempts = attempts + 1 where id = q.id;   -- the last error stays visible until the email succeeds
        n := n + 1;
      exception when others then
        update public.email_queue set attempts = attempts + 1, last_error = left('Could not start sending: ' || sqlerrm, 400),
               status = case when attempts + 1 >= 5 then 'failed' else 'pending' end where id = q.id;
      end;
    end loop;
  exception when others then
    return n;
  end;
  return n;
end;
$$;

-- runs every 5 minutes: finishes the log and retries what failed
create or replace function public.email_cron() returns void
language plpgsql security definer set search_path = public as $$
begin
  perform public.reconcile_emails();
  perform public.dispatch_emails();
end;
$$;

-- never block an order because of an email problem
create or replace function public.orders_email_trigger() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  begin
    perform public.enqueue_order_email(new, tg_op, case when tg_op = 'UPDATE' then old.status else null end);
  exception when others then
    null;
  end;
  return null;
end;
$$;
drop trigger if exists orders_email on public.orders;
create trigger orders_email after insert or update of status on public.orders
  for each row execute function public.orders_email_trigger();

do $$ begin
  create extension if not exists pg_cron;
  perform cron.unschedule(jobid) from cron.job where jobname = 'rk-email-retry';
  perform cron.schedule('rk-email-retry', '*/5 * * * *', 'select public.email_cron()');
exception when others then
  raise notice 'pg_cron is not enabled, so failed emails are retried only when you press Refresh in Admin > Emails. (Database > Extensions > pg_cron)';
end $$;


-- ---------- 5. WHAT THE ADMIN PAGE CALLS ------------------------------------

create or replace function public.set_email_api_key(p_key text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'Admins only.'; end if;
  if p_key is null or length(btrim(p_key)) not between 10 and 200 or p_key !~ '^[A-Za-z0-9_\-]+$' then
    raise exception 'That does not look like a Resend API key. It starts with re_ and has no spaces.';
  end if;
  update public.email_secret set api_key = btrim(p_key) where id = 1;
end;
$$;

create or replace function public.email_key_is_set() returns boolean
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'Admins only.'; end if;
  return exists (select 1 from public.email_secret where id = 1 and api_key <> '');
end;
$$;

create or replace function public.email_refresh() returns jsonb
language plpgsql security definer set search_path = public as $$
declare r jsonb;
begin
  if not public.is_admin() then raise exception 'Admins only.'; end if;
  perform public.reconcile_emails();
  perform public.dispatch_emails();
  select jsonb_build_object('pending', count(*) filter (where status in ('pending','sending')), 'failed', count(*) filter (where status = 'failed'),
                            'sent', count(*) filter (where status = 'sent')) into r from public.email_queue;
  return r;
end;
$$;

create or replace function public.retry_email(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'Admins only.'; end if;
  update public.email_queue set status = 'pending', attempts = 0, last_error = null where id = p_id and status in ('failed','skipped','pending');
  perform public.dispatch_emails();
end;
$$;

create or replace function public.send_test_email(p_to text) returns void
language plpgsql security definer set search_path = public as $$
declare s public.email_settings; v text := lower(btrim(coalesce(p_to, '')));
begin
  if not public.is_admin() then raise exception 'Admins only.'; end if;
  if v !~ '^[^@[:space:]]+@[^@[:space:]]+[.][^@[:space:]]+$' or length(v) > 120 then raise exception 'Enter a valid email address.'; end if;
  select * into s from public.email_settings where id = 1;
  perform public.queue_email('test', v, 'Test email from ' || s.from_name,
    public.email_wrap('It works!', '<p style="font-size:15px;line-height:1.5">This is a test email from your shop. If you can read this, your order emails are set up correctly.</p>', s),
    'This is a test email from your shop. If you can read this, your order emails are set up correctly.', null);
  perform public.dispatch_emails();
end;
$$;

revoke all on function public.email_wrap(text, text, public.email_settings), public.queue_email(text, text, text, text, text, text),
  public.enqueue_order_email(public.orders, text, text), public.reconcile_emails(), public.dispatch_emails(), public.email_cron(),
  public.orders_email_trigger() from public, anon, authenticated;
revoke all on function public.set_email_api_key(text), public.email_key_is_set(), public.email_refresh(), public.retry_email(bigint), public.send_test_email(text) from public, anon;
grant execute on function public.set_email_api_key(text), public.email_key_is_set(), public.email_refresh(), public.retry_email(bigint), public.send_test_email(text) to authenticated;
