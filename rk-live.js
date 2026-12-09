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
  function fromRow(r) {
    var img = r.image || '';
    return {
      id: r.id, name: r.name, brand: r.brand, cat: r.category,
      price: Number(r.price), was: Number(r.original_price), img: img,
      stockQty: Number(r.stock_qty), rating: Number(r.rating), reviewCount: Number(r.review_count),
      gallery: (Array.isArray(r.gallery) && r.gallery.length) ? r.gallery : [img, img, img],
      desc: r.description || '',
      _hidden: r.is_active === false ? true : undefined
    };
  }
  function toRow(p) {
    return {
      id: p.id, name: p.name, brand: p.brand, category: p.cat,
      price: p.price, original_price: p.was, image: p.img || '',
      gallery: p.gallery || [], stock_qty: p.stockQty, rating: p.rating,
      review_count: p.reviewCount || 0, description: p.desc || '', is_active: !p._hidden
    };
  }
  function sigOf(list) {
    return JSON.stringify((list || []).map(function (p) {
      return [p.id, p.name, p.brand, p.cat, p.price, p.was, p.img, p.stockQty, p.rating, p.reviewCount, p.desc, (p.gallery || []).join('|')];
    }));
  }

  /* =====================================================================
     WEBSITE SIDE
     ===================================================================== */
  var live = { base: [], catalog: null, sig: '', started: false, lastFetch: 0 };
  var SETTINGS_KEY = 'rk_live_settings_v1';
  // shipping + GST used for the cart/checkout estimate (the database does the real calculation)
  var store = { freeOver: 2000, ship: 249, gst: 18 };
  try { var cs = JSON.parse(localStorage.getItem(SETTINGS_KEY)); if (cs && isFinite(cs.freeOver) && isFinite(cs.ship) && isFinite(cs.gst)) { store.freeOver = +cs.freeOver; store.ship = +cs.ship; store.gst = +cs.gst; } } catch (e) { /* defaults */ }
  function refreshSettings() {
    return req('GET', '/rest/v1/store_settings?select=free_shipping_over,shipping_fee,gst_percent&id=eq.1').then(function (r) {
      if (!r.ok || !Array.isArray(r.data) || !r.data[0]) return;
      store.freeOver = +r.data[0].free_shipping_over; store.ship = +r.data[0].shipping_fee; store.gst = +r.data[0].gst_percent;
      try { localStorage.setItem(SETTINGS_KEY, JSON.stringify(store)); } catch (e) { /* ignore */ }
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
      if (sigOf(items) !== live.sig) { applyList(CATALOG, items); maybeReload(); }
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
        admin.call('GET', '/rest/v1/store_settings?select=*&id=eq.1')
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
      return admin.call('PATCH', '/rest/v1/store_settings?id=eq.1', { body: { free_shipping_over: v.freeOver, shipping_fee: v.ship, gst_percent: v.gst, updated_at: new Date().toISOString() }, prefer: 'return=minimal' });
    },
    deleteSubscriber: function (email) {
      return admin.call('DELETE', '/rest/v1/newsletter_subscribers?email=eq.' + encodeURIComponent(email), { prefer: 'return=minimal' });
    }
  };

  w.RKLive = {
    cfg: CFG, req: req, errMsg: errMsg, fromRow: fromRow, toRow: toRow, sigOf: sigOf,
    start: start, subscribeEmail: subscribeEmail, restockRequest: restockRequest, admin: admin,
    store: store, placeOrder: placeOrder, checkCoupon: checkCoupon, trackOrder: trackOrder
  };
})(window);
