/* =====================================================================
   R. K. COMPUTERS  |  Supabase connection  (Stage 1: live products + admin login)

   Used by every page (website and admin). It holds ONLY public values:
   the Project URL and the publishable key. Both are safe to be seen.
   NEVER put your secret key or any password in this file.

   - Website: loads products from your database. If Supabase can't be reached,
     the built-in product list in each page keeps working.
   - Admin: real sign-in (Supabase Auth) and saving products to the database.
   ===================================================================== */
(function (w) {
  'use strict';

  var CFG = {
    url: 'https://uirmdzdnqooyqsfzjpae.supabase.co',
    key: 'sb_publishable_yTGpCyKMz6er2PRzhuw7Ww_wClO1DUn'
  };
  var SUPA_JS = 'https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2.107.0';
  var CACHE_KEY = 'rk_live_catalog_v1';
  var SESSION_KEY = 'rk_sb';

  /* ---------- editable website text (home banner, contact details, footer). Defaults = what the site always said ---------- */
  var DEFAULT_SITE = {
    hero: { eyebrow: "Graphics Cards \u00b7 Built for What's Next", title: 'Power without compromise.',
            text: 'Shop genuine NVIDIA GeForce RTX and AMD Radeon graphics cards with expert build guidance and fast delivery across India.',
            cta1Label: 'Shop Graphics Cards', cta1Url: 'shop.html?cat=Graphics+Cards', cta2Label: 'Start a Build', cta2Url: 'pc-builder.html', image: '' },
    topPicks: [],
    brands: ['NVIDIA', 'AMD', 'GIGABYTE', 'ASUS', 'Corsair', 'Intel', 'Logitech'],
    contact: { storeName: 'R. K. Computers',
               address: 'No12 SUNGAWAR AGARARAM STREET MOUNT ROAD, Wallers Rd, near Mega color xerox, 3rd street,\nChindatripet, Chennai, Tamil Nadu-600002.',
               phone: '+91 99403 38486', whatsapp: '919940338486', email: '', hours: '' },
    footer: { about: "India's home for genuine PC hardware, pre-built systems, and gaming gear \u2014 with expert build guidance and fast delivery.",
              payments: ['COD'], note: 'Genuine sealed stock \u00b7 GST invoice on every order' }
  };
  function siteMerge(raw) {
    var out = JSON.parse(JSON.stringify(DEFAULT_SITE));
    if (!raw || typeof raw !== 'object') return out;
    Object.keys(out).forEach(function (k) {
      var v = raw[k];
      if (v === undefined || v === null) return;
      if (Array.isArray(out[k])) { if (Array.isArray(v)) out[k] = v; }
      else if (typeof v === 'object') Object.keys(out[k]).forEach(function (kk) { if (typeof v[kk] === typeof out[k][kk] || Array.isArray(out[k][kk]) && Array.isArray(v[kk])) out[k][kk] = v[kk]; });
    });
    return out;
  }

  /* ---------- clean placeholder for any photo that is missing or fails to load ---------- */
  var PLACEHOLDER = 'data:image/svg+xml,' + encodeURIComponent(
    "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 400 400'><rect width='400' height='400' fill='#eceffc'/>" +
    "<g fill='none' stroke='#9aa0c8' stroke-width='10' stroke-linecap='round' stroke-linejoin='round'><rect x='110' y='125' width='180' height='125' rx='14'/><path d='M170 290h60M200 250v40'/></g>" +
    "<text x='200' y='345' font-family='sans-serif' font-size='22' text-anchor='middle' fill='#9aa0c8'>Photo coming soon</text></svg>");
  if (typeof document !== 'undefined') {
    document.addEventListener('error', function (e) {
      var t = e.target;
      if (t && t.tagName === 'IMG' && t.src !== PLACEHOLDER && !t.getAttribute('data-rkfb')) { t.setAttribute('data-rkfb', '1'); t.src = PLACEHOLDER; }
    }, true);
  }

  /* ---------- search-engine details (title, description, address, preview, structured data) ---------- */
  var SITE_URL = 'https://computer2000.online/';   // your website address; change it here if you ever move to another domain
  var seo = {
    meta: function (attr, key, val) {
      var el = document.head.querySelector('meta[' + attr + '="' + key + '"]');
      if (!el) { el = document.createElement('meta'); el.setAttribute(attr, key); document.head.appendChild(el); }
      el.setAttribute('content', val);
    },
    link: function (rel, href) {
      var el = document.head.querySelector('link[rel="' + rel + '"]');
      if (!el) { el = document.createElement('link'); el.setAttribute('rel', rel); document.head.appendChild(el); }
      el.setAttribute('href', href);
    },
    jsonLd: function (id, obj) {
      var el = document.getElementById(id);
      if (!el) { el = document.createElement('script'); el.type = 'application/ld+json'; el.id = id; document.head.appendChild(el); }
      el.textContent = JSON.stringify(obj);
    },
    // o: { title, description, path, image, type, noindex }
    page: function (o) {
      var url = SITE_URL + (o.path || ''), img = o.image || (SITE_URL + 'og-image.png');
      if (o.title) { document.title = o.title; seo.meta('property', 'og:title', o.title); seo.meta('name', 'twitter:title', o.title); }
      if (o.description) { seo.meta('name', 'description', o.description); seo.meta('property', 'og:description', o.description); seo.meta('name', 'twitter:description', o.description); }
      seo.link('canonical', url); seo.meta('property', 'og:url', url);
      seo.meta('property', 'og:image', img); seo.meta('name', 'twitter:image', img);
      if (o.type) seo.meta('property', 'og:type', o.type);
      seo.meta('name', 'robots', o.noindex ? 'noindex, follow' : 'index, follow');
    },
    trim: function (t, n) { t = String(t || '').replace(/\s+/g, ' ').trim(); return t.length > n ? t.slice(0, n - 1).replace(/\s+\S*$/, '') + '…' : t; }
  };

  /* ---------- tiny REST helper (no library needed) ---------- */
  function req(method, path, o) {
    o = o || {};
    var h = { apikey: CFG.key };                       // the publishable key goes in "apikey" only
    if (o.token) h.Authorization = 'Bearer ' + o.token; // a signed-in user's token goes here
    if (o.body !== undefined) h['Content-Type'] = 'application/json';
    if (o.prefer) h.Prefer = o.prefer;
    var ctl = typeof AbortController !== 'undefined' ? new AbortController() : null;
    var timer = ctl ? setTimeout(function () { ctl.abort(); }, o.timeout || 9000) : null;
    return fetch(CFG.url + path, {
      method: method, headers: h, signal: ctl ? ctl.signal : undefined, keepalive: !!o.keepalive,
      body: o.body !== undefined ? JSON.stringify(o.body) : undefined
    }).then(function (res) {
      return res.text().then(function (text) {
        var data = null; try { data = text ? JSON.parse(text) : null; } catch (e) { data = text; }
        return { ok: res.ok, status: res.status, data: data };
      });
    }, function () { return { ok: false, network: true, status: 0, data: null }; })
      .then(function (r) { if (timer) clearTimeout(timer); return r; });
  }
  function errMsg(r) {
    if (!r) return 'Unknown error';
    if (r.network) return "Can't reach Supabase. Check your internet connection.";
    var d = r.data;
    return (d && (d.message || d.msg || d.error_description || d.error)) || ('HTTP ' + r.status);
  }

  /* ---------- row <-> product mapping ---------- */
  // which optional columns your database has (so older databases keep working until you run the newer SQL files)
  var has = { content: false, builder: false };
  function fromRow(r) {
    if ('warranty' in r) has.content = true;
    if ('builder_slot' in r) has.builder = true;
    var img = r.image || PLACEHOLDER;
    var gal = Array.isArray(r.gallery) ? r.gallery.filter(Boolean) : [];
    return {
      id: r.id, name: r.name, brand: r.brand, cat: r.category,
      price: Number(r.price), was: Number(r.original_price), img: img,
      stockQty: Number(r.stock_qty), rating: Number(r.rating), reviewCount: Number(r.review_count),
      gallery: gal.length ? gal : [img],
      desc: r.description || '',
      warranty: r.warranty || '',
      highlights: Array.isArray(r.highlights) ? r.highlights : [],
      specs: Array.isArray(r.specs) ? r.specs : [],
      builderSlot: r.builder_slot || '',
      builder: (r.builder_specs && typeof r.builder_specs === 'object' && !Array.isArray(r.builder_specs)) ? r.builder_specs : {},
      _hidden: r.is_active === false ? true : undefined
    };
  }
  function toRow(p) {
    // rating and review_count are NOT sent: the database calculates them from approved reviews
    var row = {
      id: p.id, name: p.name, brand: p.brand, category: p.cat,
      price: p.price, original_price: p.was, image: p.img === PLACEHOLDER ? '' : (p.img || ''),
      gallery: (p.gallery || []).filter(function (x) { return x && x !== PLACEHOLDER; }), stock_qty: p.stockQty,
      description: p.desc || '', is_active: !p._hidden
    };
    if (has.content) { row.warranty = p.warranty || ''; row.highlights = p.highlights || []; row.specs = p.specs || []; }
    if (has.builder) { row.builder_slot = p.builderSlot || null; row.builder_specs = p.builder || {}; }
    return row;
  }
  function sigOf(list) {
    return JSON.stringify((list || []).map(function (p) {
      return [p.id, p.name, p.brand, p.cat, p.price, p.was, p.img, p.stockQty, p.rating, p.reviewCount, p.desc, (p.gallery || []).join('|'), p.warranty || '', JSON.stringify(p.highlights || []), JSON.stringify(p.specs || []), p.builderSlot || '', JSON.stringify(p.builder || {})];
    }));
  }

  /* =====================================================================
     WEBSITE SIDE
     ===================================================================== */
  var live = { base: [], catalog: null, sig: '', started: false, lastFetch: 0 };
  var catalogListeners = [];
  var SETTINGS_KEY = 'rk_live_settings_v1';
  // shipping + GST used for the cart/checkout estimate (the database does the real calculation)
  var store = { freeOver: 2000, ship: 249, gst: 18, deliveryText: '2–4 business days across India', returnsText: '7-day easy return if unopened',
                defaultWarranty: '', defaultHighlights: ['Cash on delivery available', 'GST invoice included'], emiEnabled: false, emiText: 'No-cost EMI available', bannerText: null, site: null };
  var settingsListeners = [];
  try { var cs = JSON.parse(localStorage.getItem(SETTINGS_KEY)); if (cs && isFinite(cs.freeOver) && isFinite(cs.ship) && isFinite(cs.gst)) { for (var k0 in store) { if (cs[k0] !== undefined) store[k0] = cs[k0]; } } } catch (e) { /* defaults */ }
  function applyBanner() {
    var el = document.querySelector('.topbanner');
    if (!el || store.bannerText === null) return;
    if (store.bannerText === '') el.style.display = 'none'; else { el.style.display = ''; el.textContent = store.bannerText; }
  }
  settingsListeners.push(applyBanner);
  function refreshSettings() {
    return req('GET', '/rest/v1/store_settings?select=*&id=eq.1').then(function (r) {
      if (!r.ok || !Array.isArray(r.data) || !r.data[0]) return;
      var d = r.data[0];
      store.freeOver = +d.free_shipping_over; store.ship = +d.shipping_fee; store.gst = +d.gst_percent;
      if (d.delivery_text !== undefined) {
        store.deliveryText = d.delivery_text; store.returnsText = d.returns_text; store.defaultWarranty = d.default_warranty || '';
        store.defaultHighlights = Array.isArray(d.default_highlights) ? d.default_highlights : []; store.emiEnabled = !!d.emi_enabled;
        store.emiText = d.emi_text; store.bannerText = d.banner_text;
      }
      if (d.site_content !== undefined) store.site = d.site_content;
      try { localStorage.setItem(SETTINGS_KEY, JSON.stringify(store)); } catch (e) { /* ignore */ }
      settingsListeners.forEach(function (f) { try { f(); } catch (e) { /* ignore */ } });
    });
  }

  function readCache() {
    try {
      var c = JSON.parse(localStorage.getItem(CACHE_KEY));
      return Array.isArray(c) && c.length ? c : null;
    } catch (e) { return null; }
  }
  function writeCache(list) { try { localStorage.setItem(CACHE_KEY, JSON.stringify(list)); } catch (e) { /* ignore */ } }

  // keep the website's familiar order: built-in products first, new ones after
  function orderLike(items, created) {
    var idx = {}; live.base.forEach(function (id, i) { idx[id] = i; });
    return items.map(function (p, i) { return { p: p, i: i, c: created[p.id] || '' }; }).sort(function (a, b) {
      var ai = idx[a.p.id], bi = idx[b.p.id];
      if (ai != null && bi != null) return ai - bi;
      if (ai != null) return -1;
      if (bi != null) return 1;
      return a.c < b.c ? -1 : a.c > b.c ? 1 : a.i - b.i;
    }).map(function (x) { return x.p; });
  }

  function fetchCatalog() {
    return req('GET', '/rest/v1/products?select=*&order=created_at.asc,id.asc').then(function (r) {
      if (!r.ok || !Array.isArray(r.data) || !r.data.length) return null;   // empty or failed: keep what we have
      var created = {}; r.data.forEach(function (x) { created[x.id] = x.created_at; });
      return orderLike(r.data.map(fromRow), created);
    });
  }

  var RELOAD_PAGES = ['index', 'shop', 'product', 'wishlist', 'compare', 'setups'];
  function pageName() {
    var n = (location.pathname.split('/').pop() || 'index').replace(/\.html$/i, '');
    return n || 'index';
  }
  function typing() {
    var a = document.activeElement;
    return !!a && /^(INPUT|TEXTAREA|SELECT)$/.test(a.tagName);
  }
  var reloadTimer = null;
  function maybeReload() {
    if (RELOAD_PAGES.indexOf(pageName()) < 0) return;      // cart, checkout, PC builder, account: never interrupt
    clearTimeout(reloadTimer);
    (function attempt(tries) {
      reloadTimer = setTimeout(function () {
        if (typing() && tries < 20) return attempt(tries + 1);   // wait while someone is typing
        try {
          var log = JSON.parse(sessionStorage.getItem('rk_live_reloads') || '[]').filter(function (t) { return Date.now() - t < 30000; });
          if (log.length >= 3) return;                            // safety: never loop
          log.push(Date.now()); sessionStorage.setItem('rk_live_reloads', JSON.stringify(log));
        } catch (e) { /* ignore */ }
        location.reload();
      }, 1200);
    })(0);
  }

  function applyList(CATALOG, list) {
    CATALOG.splice.apply(CATALOG, [0, CATALOG.length].concat(list));
    live.sig = sigOf(CATALOG);
  }

  function refresh(CATALOG) {
    live.lastFetch = Date.now();
    return fetchCatalog().then(function (items) {
      if (!items) return;
      writeCache(items);
      if (sigOf(items) !== live.sig) { applyList(CATALOG, items); catalogListeners.forEach(function (f) { try { f(); } catch (e) { /* ignore */ } }); maybeReload(); }
    });
  }

  function listenRealtime(CATALOG) {
    var go = (function () { var t; return function () { clearTimeout(t); t = setTimeout(function () { refresh(CATALOG); }, 400); }; })();
    function sub() {
      try {
        var client = w.supabase.createClient(CFG.url, CFG.key, { auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false } });
        client.channel('rk-products').on('postgres_changes', { event: '*', schema: 'public', table: 'products' }, go).subscribe();
      } catch (e) { /* live updates are optional */ }
    }
    if (w.supabase && w.supabase.createClient) return sub();
    var s = document.createElement('script');
    s.src = SUPA_JS; s.async = true; s.onload = sub; s.onerror = function () { /* offline: fine, pages still refresh on focus */ };
    document.head.appendChild(s);
  }

  // Call right after the page's built-in `const CATALOG = [...]`
  function start(CATALOG) {
    if (live.started) return; live.started = true;
    live.base = CATALOG.map(function (p) { return p.id; });
    var cached = readCache();
    if (cached) applyList(CATALOG, cached); else live.sig = sigOf(CATALOG);

    var boot = function () {
      applyBanner();
      refreshSettings();
      refresh(CATALOG);
      listenRealtime(CATALOG);
      document.addEventListener('visibilitychange', function () {
        if (document.visibilityState === 'visible' && Date.now() - live.lastFetch > 30000) refresh(CATALOG);
      });
    };
    if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', boot); else boot();
  }

  // newsletter + "notify me" (anyone may insert; only admins can read)
  function subscribeEmail(email) {
    return req('POST', '/rest/v1/newsletter_subscribers', { body: { email: String(email).trim().toLowerCase() }, prefer: 'return=minimal' })
      .then(function (r) { return r.ok || (r.data && r.data.code === '23505'); });   // already subscribed = fine
  }
  function restockRequest(productId, email) {
    return req('POST', '/rest/v1/restock_requests', { body: { product_id: productId, email: String(email).trim() }, prefer: 'return=minimal' })
      .then(function (r) { return r.ok; });
  }

  // Place a cash-on-delivery order. The database works out the real prices, stock, shipping and GST.
  function placeOrder(items, customer, coupon) {
    return req('POST', '/rest/v1/rpc/place_order', { body: { p_items: items, p_customer: customer, p_coupon: coupon || null }, timeout: 20000 }).then(function (r) {
      if (r.ok && r.data && r.data.number) return { ok: true, order: r.data };
      if (r.network) return { ok: false, message: "We couldn't reach the store. Check your internet connection and try again. Your cart is safe." };
      var m = (r.data && r.data.message) || '';
      // show our friendly messages; hide technical ones
      return { ok: false, message: (r.data && r.data.code === 'P0001' && m) ? m : 'Something went wrong placing your order. Please try again, or call us.' };
    });
  }
  function getReviews(productId) {
    return req('GET', '/rest/v1/reviews?select=name,rating,body,verified,created_at&product_id=eq.' + encodeURIComponent(productId) + '&order=created_at.desc&limit=50').then(function (r) {
      return (r.ok && Array.isArray(r.data)) ? { ok: true, list: r.data } : { ok: false };
    });
  }
  function submitReview(productId, name, email, rating, body) {
    return req('POST', '/rest/v1/rpc/submit_review', { body: { p_product: productId, p_name: name, p_email: email, p_rating: rating, p_body: body }, timeout: 15000 }).then(function (r) {
      if (r.ok) return { ok: true, verified: !!(r.data && r.data.verified) };
      if (r.network) return { ok: false, message: "We couldn't reach the store. Please try again." };
      var m = (r.data && r.data.message) || '';
      return { ok: false, message: (r.data && r.data.code === 'P0001' && m) ? m : 'Something went wrong. Please try again.' };
    });
  }
  var SETUP_KEY = 'rk_live_setups_v1';
  function cachedSetups() { try { var c = JSON.parse(localStorage.getItem(SETUP_KEY)); return Array.isArray(c) && c.length ? c : null; } catch (e) { return null; } }
  function mapSetup(r) { return { id: r.id, name: r.name, use: r.use_label || '', tagline: r.tagline || '', items: Array.isArray(r.items) ? r.items : [] }; }
  function getSetups() {
    return req('GET', '/rest/v1/desk_setups?select=*&order=sort_order.asc,created_at.asc').then(function (r) {
      if (!r.ok || !Array.isArray(r.data)) return null;
      var list = r.data.map(mapSetup);
      try { localStorage.setItem(SETUP_KEY, JSON.stringify(list)); } catch (e) { /* ignore */ }
      return list;
    });
  }
  var PRESET_KEY = 'rk_live_presets_v1';
  function cachedPresets() { try { var c = JSON.parse(localStorage.getItem(PRESET_KEY)); return Array.isArray(c) && c.length ? c : null; } catch (e) { return null; } }
  function mapPreset(r) { return { id: r.id, name: r.name, use: r.use_case, tagline: r.tagline || '', parts: r.parts || {} }; }
  function getPresets() {
    return req('GET', '/rest/v1/builder_presets?select=*&order=sort_order.asc,created_at.asc').then(function (r) {
      if (!r.ok || !Array.isArray(r.data)) return null;
      var list = r.data.map(mapPreset);
      try { localStorage.setItem(PRESET_KEY, JSON.stringify(list)); } catch (e) { /* ignore */ }
      return list;
    });
  }
  function checkCoupon(code) {
    return req('POST', '/rest/v1/rpc/check_coupon', { body: { p_code: code } }).then(function (r) {
      if (r.ok && r.data && r.data.valid) return { ok: true, percent: +r.data.percent };
      return { ok: false, network: !!r.network };
    });
  }
  function trackOrder(number, email) {
    return req('POST', '/rest/v1/rpc/track_order', { body: { p_number: number, p_email: email } }).then(function (r) {
      if (r.network) return { ok: false, network: true };
      return { ok: r.ok, order: r.ok ? r.data : null };
    });
  }

  /* =====================================================================
     ADMIN SIDE
     ===================================================================== */
  function getSession() { try { return JSON.parse(sessionStorage.getItem(SESSION_KEY) || 'null'); } catch (e) { return null; } }
  function setSession(s) { try { if (s) sessionStorage.setItem(SESSION_KEY, JSON.stringify(s)); else sessionStorage.removeItem(SESSION_KEY); } catch (e) { /* ignore */ } }
  function sessionFrom(d) {
    return { access_token: d.access_token, refresh_token: d.refresh_token, expires_at: Date.now() + (Number(d.expires_in) || 3600) * 1000,
             email: (d.user && d.user.email) || '', uid: (d.user && d.user.id) || '' };
  }

  var admin = {
    session: getSession,
    hasSession: function () { var s = getSession(); return !!(s && s.access_token); },
    email: function () { var s = getSession(); return s ? s.email : ''; },

    // returns {ok:true} or {ok:false, message}
    signIn: function (email, password) {
      return req('POST', '/auth/v1/token?grant_type=password', { body: { email: email, password: password } }).then(function (r) {
        if (r.network) return { ok: false, message: errMsg(r) };
        if (!r.ok) {
          var c = r.data && (r.data.error_code || r.data.code);
          if (r.status === 429 || c === 'over_request_rate_limit') return { ok: false, message: 'Too many attempts. Wait a few minutes and try again.' };
          if (c === 'email_not_confirmed') return { ok: false, message: 'This user is not confirmed. In Supabase, open Authentication → Users and confirm it.' };
          return { ok: false, message: 'Incorrect email or password.' };
        }
        var s = sessionFrom(r.data);
        return req('GET', '/rest/v1/admin_users?select=user_id', { token: s.access_token }).then(function (a) {
          if (!a.ok) return { ok: false, message: 'Signed in, but the admin list could not be read: ' + errMsg(a) };
          if (!Array.isArray(a.data) || !a.data.length) {
            req('POST', '/auth/v1/logout', { token: s.access_token, keepalive: true });
            return { ok: false, message: 'This account is not on the admin list. In Supabase, add it to admin_users (step 4 of the setup).' };
          }
          setSession(s);
          return { ok: true };
        });
      });
    },

    // a valid access token, refreshing it when it is about to expire (or null if signed out)
    token: function () {
      var s = getSession();
      if (!s) return Promise.resolve(null);
      if (s.expires_at - Date.now() > 60000) return Promise.resolve(s.access_token);
      return req('POST', '/auth/v1/token?grant_type=refresh_token', { body: { refresh_token: s.refresh_token } }).then(function (r) {
        if (!r.ok) { setSession(null); return null; }
        var n = sessionFrom(r.data); if (!n.email) n.email = s.email; if (!n.uid) n.uid = s.uid;
        setSession(n); return n.access_token;
      });
    },

    signOut: function () {
      var s = getSession(); setSession(null);
      if (s) req('POST', '/auth/v1/logout', { token: s.access_token, keepalive: true });
    },

    // verifies the current password, then sets the new one. Returns {ok} or {ok:false,message}
    changePassword: function (oldPw, newPw) {
      var email = admin.email();
      return req('POST', '/auth/v1/token?grant_type=password', { body: { email: email, password: oldPw } }).then(function (c) {
        if (!c.ok) return { ok: false, message: c.network ? errMsg(c) : 'Your current password is incorrect.' };
        return admin.token().then(function (t) {
          if (!t) return { ok: false, message: 'Your session expired. Sign in again.' };
          return req('PUT', '/auth/v1/user', { token: t, body: { password: newPw } }).then(function (r) {
            return r.ok ? { ok: true } : { ok: false, message: errMsg(r) };
          });
        });
      });
    },

    // authenticated REST call
    call: function (method, path, o) {
      o = o || {};
      return admin.token().then(function (t) {
        if (!t) return { ok: false, status: 401, data: { message: 'Your session expired. Sign in again.' }, expired: true };
        o.token = t;
        return req(method, path, o);
      });
    },

    loadAll: function () {
      return Promise.all([
        admin.call('GET', '/rest/v1/products?select=*&order=created_at.desc,id.asc'),
        admin.call('GET', '/rest/v1/newsletter_subscribers?select=email,created_at&order=created_at.desc'),
        admin.call('GET', '/rest/v1/restock_requests?select=product_id,email,created_at&order=created_at.desc'),
        admin.call('GET', '/rest/v1/orders?select=*&order=created_at.desc&limit=2000'),
        admin.call('GET', '/rest/v1/store_settings?select=*&id=eq.1'),
        admin.call('GET', '/rest/v1/reviews?select=*&order=created_at.desc&limit=500'),
        admin.call('GET', '/rest/v1/builder_presets?select=*&order=sort_order.asc,created_at.asc'),
        admin.call('GET', '/rest/v1/desk_setups?select=*&order=sort_order.asc,created_at.asc')
      ]);
    },
    saveProducts: function (list) {
      if (!list.length) return Promise.resolve({ ok: true });
      return admin.call('POST', '/rest/v1/products?on_conflict=id', { body: list.map(toRow), prefer: 'resolution=merge-duplicates,return=minimal' });
    },
    deleteProducts: function (ids) {
      if (!ids.length) return Promise.resolve({ ok: true });
      var q = ids.map(function (i) { return '"' + String(i).replace(/"/g, '') + '"'; }).join(',');
      return admin.call('DELETE', '/rest/v1/products?id=in.(' + encodeURIComponent(q) + ')', { prefer: 'return=minimal' });
    },
    setOrderStatus: function (number, status) {
      return admin.call('PATCH', '/rest/v1/orders?number=eq.' + encodeURIComponent(number), { body: { status: status }, prefer: 'return=minimal' });
    },
    saveSettings: function (v) {
      var map = { freeOver: 'free_shipping_over', ship: 'shipping_fee', gst: 'gst_percent', defaultWarranty: 'default_warranty', deliveryText: 'delivery_text',
                  returnsText: 'returns_text', defaultHighlights: 'default_highlights', emiEnabled: 'emi_enabled', emiText: 'emi_text', bannerText: 'banner_text', siteContent: 'site_content', lowStock: 'low_stock_threshold' };
      var body = { updated_at: new Date().toISOString() };
      Object.keys(map).forEach(function (k) { if (v[k] !== undefined) body[map[k]] = v[k]; });
      return admin.call('PATCH', '/rest/v1/store_settings?id=eq.1', { body: body, prefer: 'return=minimal' });
    },
    loadEmails: function () {
      return Promise.all([
        admin.call('GET', '/rest/v1/email_settings?select=*&id=eq.1'),
        admin.call('GET', '/rest/v1/email_queue?select=id,created_at,kind,to_email,subject,order_number,status,attempts,last_error&order=created_at.desc&limit=50'),
        admin.call('POST', '/rest/v1/rpc/email_key_is_set', { body: {} })
      ]);
    },
    saveEmailSettings: function (v) {
      var b = {}; Object.keys(v).forEach(function (k) { b[k] = v[k]; }); b.updated_at = new Date().toISOString();
      return admin.call('PATCH', '/rest/v1/email_settings?id=eq.1', { body: b, prefer: 'return=minimal' });
    },
    setEmailKey: function (key) { return admin.call('POST', '/rest/v1/rpc/set_email_api_key', { body: { p_key: key } }); },
    emailRefresh: function () { return admin.call('POST', '/rest/v1/rpc/email_refresh', { body: {} }); },
    retryEmail: function (id) { return admin.call('POST', '/rest/v1/rpc/retry_email', { body: { p_id: id } }); },
    sendTestEmail: function (to) { return admin.call('POST', '/rest/v1/rpc/send_test_email', { body: { p_to: to } }); },
    savePreset: function (p) {
      return admin.call('POST', '/rest/v1/builder_presets?on_conflict=id', { body: [{ id: p.id, name: p.name, use_case: p.use, tagline: p.tagline || '', parts: p.parts, sort_order: p.sort, is_active: p.active !== false, updated_at: new Date().toISOString() }], prefer: 'resolution=merge-duplicates,return=minimal' });
    },
    saveSetup: function (p) {
      return admin.call('POST', '/rest/v1/desk_setups?on_conflict=id', { body: [{ id: p.id, name: p.name, use_label: p.use || '', tagline: p.tagline || '', items: p.items, sort_order: p.sort, is_active: p.active !== false, updated_at: new Date().toISOString() }], prefer: 'resolution=merge-duplicates,return=minimal' });
    },
    deleteSetup: function (id) {
      return admin.call('DELETE', '/rest/v1/desk_setups?id=eq.' + encodeURIComponent(id), { prefer: 'return=minimal' });
    },
    deletePreset: function (id) {
      return admin.call('DELETE', '/rest/v1/builder_presets?id=eq.' + encodeURIComponent(id), { prefer: 'return=minimal' });
    },
    setReviewStatus: function (id, status) {
      return admin.call('PATCH', '/rest/v1/reviews?id=eq.' + encodeURIComponent(id), { body: { status: status }, prefer: 'return=minimal' });
    },
    deleteReview: function (id) {
      return admin.call('DELETE', '/rest/v1/reviews?id=eq.' + encodeURIComponent(id), { prefer: 'return=minimal' });
    },
    // shrink a photo to max 1200px and upload it to your product-images bucket; resolves {ok,url} or {ok:false,message}
    uploadImage: function (file) {
      function shrink() {
        return new Promise(function (resolve, reject) {
          var u = URL.createObjectURL(file), im = new Image();
          im.onload = function () {
            var sc = Math.min(1, 1200 / Math.max(im.width, im.height)), c = document.createElement('canvas');
            c.width = Math.max(1, Math.round(im.width * sc)); c.height = Math.max(1, Math.round(im.height * sc));
            c.getContext('2d').drawImage(im, 0, 0, c.width, c.height); URL.revokeObjectURL(u);
            c.toBlob(function (b) {
              if (b && b.type === 'image/webp') return resolve(b);
              c.toBlob(function (b2) { resolve(b2 || file); }, file.type === 'image/png' ? 'image/png' : 'image/jpeg', 0.88);
            }, 'image/webp', 0.86);
          };
          im.onerror = function () { URL.revokeObjectURL(u); reject(new Error('unreadable')); };
          im.src = u;
        });
      }
      if (!file || !/^image\/(jpeg|png|webp)$/.test(file.type)) return Promise.resolve({ ok: false, message: 'Please choose a JPG, PNG or WebP photo.' });
      return admin.token().then(function (t) {
        if (!t) return { ok: false, message: 'Your session expired. Sign in again.' };
        return shrink().then(function (blob) {
          var ext = blob.type === 'image/webp' ? 'webp' : blob.type === 'image/png' ? 'png' : 'jpg';
          var path = 'p/' + Date.now().toString(36) + '-' + Math.random().toString(36).slice(2, 8) + '.' + ext;
          return fetch(CFG.url + '/storage/v1/object/product-images/' + path, {
            method: 'POST', body: blob,
            headers: { apikey: CFG.key, Authorization: 'Bearer ' + t, 'Content-Type': blob.type, 'cache-control': 'max-age=31536000', 'x-upsert': 'false' }
          }).then(function (res) {
            if (res.ok) return { ok: true, url: CFG.url + '/storage/v1/object/public/product-images/' + path };
            return res.json().catch(function () { return {}; }).then(function (d) {
              return { ok: false, message: (d && (d.message || d.error)) || ('Upload failed (HTTP ' + res.status + ')') };
            });
          }, function () { return { ok: false, message: "Can't reach Supabase. Check your internet connection." }; });
        }, function () { return { ok: false, message: 'That file could not be read as an image.' }; });
      });
    },
    deleteSubscriber: function (email) {
      return admin.call('DELETE', '/rest/v1/newsletter_subscribers?email=eq.' + encodeURIComponent(email), { prefer: 'return=minimal' });
    }
  };

  w.RKLive = {
    siteUrl: SITE_URL, seo: seo, cfg: CFG, req: req, errMsg: errMsg, fromRow: fromRow, toRow: toRow, sigOf: sigOf,
    start: start, subscribeEmail: subscribeEmail, restockRequest: restockRequest, admin: admin,
    store: store, site: function () { return siteMerge(store.site); }, siteMerge: siteMerge, getSetups: getSetups, cachedSetups: cachedSetups, placeholder: PLACEHOLDER, onCatalog: function (f) { catalogListeners.push(f); }, getPresets: getPresets, cachedPresets: cachedPresets, mapPreset: mapPreset, onSettings: function (f) { settingsListeners.push(f); }, getReviews: getReviews, submitReview: submitReview, placeOrder: placeOrder, checkCoupon: checkCoupon, trackOrder: trackOrder
  };
})(window);
