-- =====================================================================
--  R. K. COMPUTERS  |  Dashboard: low-stock warning level
--
--  HOW TO USE
--    Supabase dashboard > SQL Editor > New query > paste this whole file > Run.
--    Run it AFTER the other .sql files. Safe to run twice.
--
--  WHAT IT DOES
--    Adds one setting, "warn me when stock is at or below N units", which you
--    can change in the admin under Settings. The dashboard and the Products
--    page use it to show low-stock warnings. The default is 5 units.
-- =====================================================================

alter table public.store_settings
  add column if not exists low_stock_threshold integer not null default 5
  check (low_stock_threshold between 0 and 1000);

grant update (low_stock_threshold) on public.store_settings to authenticated;
