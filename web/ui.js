/* HA app — moteur Maison : vues (onglets), fiche d'entité, confirmations, démarrage. */
(() => {
  'use strict';
  const H = window.HAPP, esc = H.esc, LS = H.LS;
  const DASH = 'dashboard-mobile';
  const HIDDEN = new Set(['custom:flo-nav3']);      // barre de navigation remplacée par celle de l'app

  // ---------- Toast, confirmation ----------
  H.toast = text => {
    if (H.native) return H.post('toast', { text });
    let t = document.getElementById('happ-toast');
    if (!t) { t = document.createElement('div'); t.id = 'happ-toast'; document.body.appendChild(t); }
    t.textContent = text; t.classList.add('on'); clearTimeout(t._t); t._t = setTimeout(() => t.classList.remove('on'), 2600);
  };
  const confirms = new Map(); let cid = 0;
  H.confirm = text => new Promise(res => {
    if (H.native) { const id = ++cid; confirms.set(id, res); H.post('confirm', { id, text }); return; }
    const d = document.createElement('div'); d.className = 'happ-dlg';
    d.innerHTML = `<div class="box"><p>${esc(text)}</p><div class="bt"><button class="no">Annuler</button><button class="ok">Confirmer</button></div></div>`;
    document.body.appendChild(d);
    const done = v => { d.remove(); res(v); };
    d.querySelector('.no').onclick = () => done(false);
    d.querySelector('.ok').onclick = () => done(true);
  });
  H.confirmed = (id, ok) => { const r = confirms.get(id); confirms.delete(id); if (r) r(!!ok); };

  // ---------- Fiche d'une entité (more-info) ----------
  let sheet = null;
  H.moreInfo = (id) => {
    closeSheet(true);
    const s = H.states[id];
    sheet = document.createElement('div'); sheet.className = 'happ-sheet';
    sheet.innerHTML = `<div class="bg"></div><div class="pn" role="dialog"><div class="grab"></div><div class="hd"><div class="ic"><ha-icon></ha-icon></div><div class="tt"><div class="nm"></div><div class="sv"></div></div><button class="x" aria-label="Fermer">${H.svgIcon('close', 20)}</button></div><div class="bd"></div><div class="lc"></div></div>`;
    document.body.appendChild(sheet);
    const pn = sheet.querySelector('.pn');
    sheet.querySelector('.bg').onclick = () => closeSheet();
    sheet.querySelector('.x').onclick = () => closeSheet();
    // glisser vers le bas pour fermer
    let y0 = null, dy = 0;
    pn.addEventListener('touchstart', e => { if (pn.scrollTop <= 0) y0 = e.touches[0].clientY; }, { passive: true });
    pn.addEventListener('touchmove', e => { if (y0 == null) return; dy = Math.max(0, e.touches[0].clientY - y0); pn.style.transform = `translateY(${dy}px)`; }, { passive: true });
    pn.addEventListener('touchend', () => { if (y0 == null) return; y0 = null; pn.style.transform = ''; if (dy > 110) closeSheet(); dy = 0; });
    const body = sheet.querySelector('.bd');
    const pop = H.popups[id];
    let inner = [];
    if (pop && pop.card) {
      const c = H.createCard(pop.card); body.appendChild(c); inner.push(c);
      if (pop.title) sheet.querySelector('.nm').textContent = pop.title;
    } else inner = buildControls(id, body);
    sheet._id = id; sheet._inner = inner;
    sheet._off = H.onHass(h => { refreshSheet(h); inner.forEach(c => { c.hass = h; }); });
    requestAnimationFrame(() => sheet && sheet.classList.add('on'));
    H.post('sheet', { open: true });
    if (!s) sheet.querySelector('.sv').textContent = 'Entité introuvable';
  };
  function refreshSheet(h) {
    if (!sheet) return;
    const s = h.states[sheet._id]; if (!s) return;
    const col = H.stateColor(s) || '#8a8f95';
    const ic = sheet.querySelector('.hd .ic');
    ic.style.color = col; ic.style.background = `color-mix(in srgb, ${col} 18%, transparent)`;
    sheet.querySelector('.hd ha-icon').setAttribute('icon', H.stateIcon(s));
    if (!H.popups[sheet._id] || !H.popups[sheet._id].title) sheet.querySelector('.nm').textContent = s.attributes.friendly_name || s.entity_id;
    sheet.querySelector('.sv').textContent = H.formatEntityState(s);
    sheet.querySelector('.lc').textContent = 'Modifié ' + H.relTime(new Date(s.last_changed));
    if (sheet._upd) sheet._upd(s);
  }
  function closeSheet(now) {
    if (!sheet) return;
    const sh = sheet; sheet = null;
    sh._off && sh._off();
    H.post('sheet', { open: false });
    if (now) return sh.remove();
    sh.classList.remove('on'); setTimeout(() => sh.remove(), 260);
  }
  H.closeSheet = closeSheet;
  function buildControls(id, body) {
    const s = H.states[id]; const d = id.split('.')[0]; const out = [];
    const btn = (label, icon, fn, cls = '') => { const b = document.createElement('button'); b.className = 'big ' + cls; b.innerHTML = (icon ? H.svgIcon(icon, 22) : '') + `<span>${esc(label)}</span>`; b.onclick = () => { H.post('haptic', { style: 'medium' }); fn(); }; return b; };
    const row = (...els) => { const r = document.createElement('div'); r.className = 'btns'; els.forEach(e => r.appendChild(e)); body.appendChild(r); return r; };
    const tgt = { entity_id: id };
    if (['light', 'switch', 'input_boolean', 'fan', 'automation', 'siren', 'humidifier'].includes(d)) {
      const t = document.createElement('button'); t.className = 'tog'; t.innerHTML = '<i></i>';
      t.onclick = () => { H.post('haptic', { style: 'medium' }); H.toggle(H.states[id]); };
      body.appendChild(t);
      let sl = null;
      if (d === 'light' && s && (s.attributes.supported_color_modes || []).some(m => m !== 'onoff')) {
        sl = document.createElement('input'); sl.type = 'range'; sl.min = 1; sl.max = 100; sl.className = 'sl';
        sl.onchange = () => H.callService('light', 'turn_on', { brightness_pct: Number(sl.value) }, tgt);
        body.appendChild(sl);
      }
      const upd = x => { t.classList.toggle('on', x.state === 'on'); t.style.setProperty('--c', H.stateColor(x) || '#ffc107'); if (sl && document.activeElement !== sl) sl.value = Math.round((x.attributes.brightness || 0) / 2.55); };
      sheet._upd = upd;
    } else if (d === 'cover') {
      row(btn('Ouvrir', 'arrow-up', () => H.callService('cover', 'open_cover', {}, tgt)), btn('Stop', 'stop', () => H.callService('cover', 'stop_cover', {}, tgt)), btn('Fermer', 'arrow-down', () => H.callService('cover', 'close_cover', {}, tgt)));
      if (s && s.attributes.current_position != null) {
        const sl = document.createElement('input'); sl.type = 'range'; sl.min = 0; sl.max = 100; sl.className = 'sl';
        sl.onchange = () => H.callService('cover', 'set_cover_position', { position: Number(sl.value) }, tgt);
        body.appendChild(sl);
        sheet._upd = x => { if (document.activeElement !== sl) sl.value = x.attributes.current_position ?? 0; };
      }
    } else if (d === 'lock') {
      const name = (s && s.attributes.friendly_name) || id;
      row(btn('Verrouiller', 'lock', () => H.callService('lock', 'lock', {}, tgt)),
        btn('Déverrouiller', 'lock-open-variant', () => H.confirm(`Déverrouiller ${name} ?`).then(ok => ok && H.callService('lock', 'unlock', {}, tgt)), 'warn'));
    } else if (d === 'climate' || d === 'water_heater') {
      const c = H.createCard({ type: 'thermostat', entity: id }); body.appendChild(c); out.push(c);
    } else if (d === 'camera') {
      const w = document.createElement('div'); w.className = 'cam';
      const img = document.createElement('img');
      const tok = s && s.attributes.access_token;
      if (H.native) {
        // dans l'app : images fixes rafraîchies (le flux MJPEG ne passe pas par le relais de l'app)
        const next = () => {
          if (!img.isConnected && img._started) return;
          img._started = true;
          const cur = H.states[id], pic = cur && cur.attributes.entity_picture;
          if (!pic) return setTimeout(next, 2000);
          const n = new Image();
          n.onload = () => { img.src = n.src; setTimeout(next, 1200); };
          n.onerror = () => setTimeout(next, 3000);
          n.src = pic + (pic.includes('?') ? '&' : '?') + '_t=' + Date.now();
        };
        next();
      } else {
        img.src = `/api/camera_proxy_stream/${id}?token=${encodeURIComponent(tok || '')}`;
        img.onerror = () => { if (s && s.attributes.entity_picture) img.src = s.attributes.entity_picture + '&_t=' + Date.now(); };
      }
      w.appendChild(img); body.appendChild(w);
    } else if (d === 'select' || d === 'input_select') {
      const box = document.createElement('div'); box.className = 'opts'; body.appendChild(box);
      sheet._upd = x => {
        const k = (x.attributes.options || []).join('|') + x.state;
        if (box.dataset.k === k) return; box.dataset.k = k;
        box.innerHTML = (x.attributes.options || []).map(o => `<button class="${o === x.state ? 'on' : ''}">${esc(o)}</button>`).join('');
        box.querySelectorAll('button').forEach(b => { b.onclick = () => H.callService(d, 'select_option', { option: b.textContent }, tgt); });
      };
    } else if (d === 'number' || d === 'input_number') {
      const a = (s && s.attributes) || {};
      const sl = document.createElement('input'); sl.type = 'range'; sl.min = a.min ?? 0; sl.max = a.max ?? 100; sl.step = a.step ?? 1; sl.className = 'sl';
      const v = document.createElement('div'); v.className = 'val';
      sl.oninput = () => { v.textContent = H.num(sl.value) + (a.unit_of_measurement ? ' ' + a.unit_of_measurement : ''); };
      sl.onchange = () => H.callService(d, 'set_value', { value: Number(sl.value) }, tgt);
      body.appendChild(v); body.appendChild(sl);
      sheet._upd = x => { if (document.activeElement !== sl) { sl.value = x.state; sl.oninput(); } };
    } else if (['button', 'input_button', 'script', 'scene'].includes(d)) {
      row(btn(d === 'scene' ? 'Activer' : 'Exécuter', 'play', () => H.toggle(H.states[id])));
    } else if (['vacuum', 'lawn_mower'].includes(d)) {
      row(btn('Démarrer', 'play', () => H.callService(d, d === 'vacuum' ? 'start' : 'start_mowing', {}, tgt)),
        btn('Pause', 'pause', () => H.callService(d, 'pause', {}, tgt)),
        btn('Base', 'home-import-outline', () => H.callService(d, d === 'vacuum' ? 'return_to_base' : 'dock', {}, tgt)));
    }
    if (d === 'sensor' || d === 'binary_sensor' || d === 'input_number' || d === 'number' || d === 'person' || d === 'device_tracker') {
      const g = H.createCard({ type: 'history-graph', hours_to_show: 24, entities: [id] }); g.classList.add('hist'); body.appendChild(g); out.push(g);
    }
    if (d === 'calendar' && s) {
      const a = s.attributes, p = document.createElement('div'); p.className = 'kv';
      p.innerHTML = a.message ? `<div><b>${esc(a.message)}</b></div><div class="se">${esc(a.start_time || '')}${a.end_time ? ' → ' + esc(a.end_time) : ''}</div>` : '<div class="se">Rien de prévu</div>';
      body.appendChild(p);
    }
    return out;
  }
  document.addEventListener('hass-more-info', e => { const id = e.detail && e.detail.entityId; if (id) H.moreInfo(id); else closeSheet(); });

  // ---------- Vues ----------
  const root = () => document.getElementById('happ-root');
  const mounted = new Map();                 // path -> {el, cells:[{wrap, card, vis}], cards:[]}
  H.cfg = LS.get('cfg', null);
  H.current = null;
  const viewByPath = p => H.cfg && (H.cfg.views.find(v => v.path === p) || null);
  H.tabs = () => {
    if (!H.cfg) return [];
    let order = null;
    try { const n = document.createElement('flo-nav3'); n.setConfig({ active: 'accueil', dashboard: DASH }); order = n.config && n.config.tabs; H.navBadges = n.config && n.config.badges; } catch (e) {}
    const vs = H.cfg.views.filter(v => !v.subview);
    const list = order ? order.map(([p, t]) => { const v = vs.find(x => x.path === p); return v ? { path: p, title: t || v.title, icon: v.icon || '' } : null; }).filter(Boolean)
      : vs.map(v => ({ path: v.path, title: v.title, icon: v.icon || '' }));
    return list;
  };
  function sendTabs() {
    // l'onglet Voiture du dashboard devient le passage au mode Voiture de l'app (même place dans la barre)
    const t = H.tabs().filter(x => !/^voiture./.test(x.path)).map(x => /^voiture$/.test(x.path) ? Object.assign(x, { mode: 'voiture' }) : x);
    H.post('tabs', { tabs: t });
    H.tabList = t;
  }
  // Pastilles des onglets (mêmes règles que la barre du dashboard)
  function badges(h) {
    const B = H.navBadges; if (!B || !h) return;
    const out = {};
    for (const [p, b] of Object.entries(B)) {
      const bad = (b.checks || []).some(k => {
        const s = h.states[k.entity]; if (!s) return false;
        if (k.states) return k.states.includes(s.state);
        const n = Number(s.state);
        if (k.above != null) return n > k.above;
        if (k.below != null) return n < k.below;
        if (k.max_age != null) return (Date.now() - Date.parse(s.last_updated)) / 60000 > k.max_age;
        return false;
      });
      if (bad) out[p] = b.color || '#ff6b6b';
    }
    const key = JSON.stringify(out);
    if (key !== H._badgeKey) { H._badgeKey = key; H.post('badges', { badges: out }); }
  }

  const span = (card) => {
    const g = card.grid_options || {};
    if (g.columns === 'full') return 12;
    if (typeof g.columns === 'number') return Math.max(1, Math.min(12, g.columns));
    if (card.type === 'tile' || card.type === 'button') return 6;
    return 12;
  };
  const FULL = /^custom:flo-(unavailable|batteries)$/;
  function mountView(v) {
    const el = document.createElement('div'); el.className = 'happ-view' + (v.subview ? ' sub' : '');
    el.dataset.path = v.path;
    if (v.subview) {
      const hd = document.createElement('div'); hd.className = 'happ-subhd';
      hd.innerHTML = `<button aria-label="Retour">${H.svgIcon('chevron-left', 26)}</button><span>${esc(v.title || '')}</span>`;
      hd.querySelector('button').onclick = () => H.back();
      el.appendChild(hd);
    }
    const cells = [];
    for (const sec of v.sections || [{ cards: v.cards || [] }]) {
      const s = document.createElement('div'); s.className = 'happ-section';
      if (sec.title) { const t = document.createElement('div'); t.className = 'happ-sectitle'; t.textContent = sec.title; s.appendChild(t); }
      for (const c of sec.cards || []) {
        if (HIDDEN.has(c.type)) continue;
        const wrap = document.createElement('div'); wrap.className = 'happ-cell';
        wrap.style.gridColumn = 'span ' + span(c);
        const rows = c.grid_options && c.grid_options.rows;
        if (typeof rows === 'number') wrap.style.height = (rows * 56 + (rows - 1) * 8) + 'px';
        const cell = { wrap, card: null, vis: c.visibility };
        if (FULL.test(c.type) && !H.fullReady) {
          // carte qui parcourt toutes les entités : créée quand elles sont toutes arrivées (sinon liste fausse)
          cell.card = document.createElement('div'); cell.card.className = 'happ-wait';
          H.on('full', () => { const n = H.createCard(c); cell.card.replaceWith(n); cell.card = n; const h = H.hass(); if (h) n.hass = h; });
        } else cell.card = H.createCard(c);
        wrap.appendChild(cell.card); s.appendChild(wrap);
        cells.push(cell);
      }
      el.appendChild(s);
    }
    const m = { el, cells, v };
    mounted.set(v.path, m);
    root().appendChild(el);
    return m;
  }
  function applyHass(m, h) {
    for (const x of m.cells) {
      if (x.vis) x.wrap.style.display = H.checkConditions(x.vis, h) ? '' : 'none';
      if (x.card.hass !== h) { try { x.card.hass = h; } catch (e) { H.log('error', e.stack || e); } }
    }
  }
  H.onHass(h => { for (const m of mounted.values()) applyHass(m, h); badges(h); });

  const stack = [];
  H.showView = (path, opts = {}) => {
    if (!H.cfg) { H.pendingView = path; return; }
    const v = viewByPath(path) || viewByPath('accueil') || H.cfg.views[0];
    if (!v) return;
    if (/^voiture/.test(v.path)) { H.post('mode', { mode: 'voiture' }); return; }
    if (v.subview) { if (H.current && H.current !== v.path) stack.push(H.current); }
    else { stack.length = 0; H.tab = v.path; H.post('tab', { path: v.path }); }
    let m = mounted.get(v.path);
    if (!m) { m = mountView(v); const h = H.hass(); if (h) applyHass(m, h); }
    for (const x of mounted.values()) x.el.classList.toggle('on', x === m);
    // la page pointe sur /dashboard-mobile/<vue> : les liens relatifs des cartes s'y résolvent
    if (location.pathname !== `/${DASH}/${v.path}`) history.replaceState(null, '', `/${DASH}/${v.path}`);
    document.body.style.background = v.background || '';
    if (H.current !== v.path) { window.scrollTo(0, 0); }
    H.current = v.path;
    if (/flo-(unavailable|batteries|health)/.test(JSON.stringify(v))) H.wantAll();
    if (v.subview) H.post('sub', { open: true }); else H.post('sub', { open: false });
  };
  H.back = () => { const p = stack.pop(); H.showView(p || H.tab || 'accueil'); };
  const route = () => {
    const m = location.pathname.match(/^\/dashboard-mobile\/([^/?#]+)/);
    if (m) { if (m[1] !== H.current) H.showView(m[1]); return; }
    // une carte a navigué ailleurs dans Home Assistant : l'app l'ouvre, la vue reste
    H.post('url', { url: location.pathname + location.search });
    history.replaceState(null, '', `/${DASH}/${H.current || 'accueil'}`);
  };
  window.addEventListener('location-changed', route);
  window.addEventListener('popstate', route);

  // ---------- Données de configuration (dashboard, cartes flo-*) ----------
  function remountAll() {
    for (const m of mounted.values()) m.el.remove();
    mounted.clear(); H.popups = {};
    if (H.current) { const c = H.current; H.current = null; H.showView(c); }
  }
  async function loadConfig() {
    try {
      const cfg = await H.conn.call({ type: 'lovelace/config', url_path: DASH });
      const changed = JSON.stringify(cfg) !== JSON.stringify(H.cfg);
      if (changed) {
        H.cfg = cfg; LS.set('cfg', cfg);
        H.want(H.scanIds(JSON.stringify(cfg)));
        sendTabs();
        remountAll();
        if (!H.current) H.showView(H.pendingView || 'accueil');
      }
    } catch (e) { H.log('error', 'lecture du dashboard : ' + e.message); }
  }
  async function loadResources() {
    try {
      const res = await H.conn.call({ type: 'lovelace/resources' });
      const flo = (res || []).map(r => r.url).find(u => /\/local\/flo\/flo-cards\.js/.test(u));
      if (flo && flo !== LS.get('floUrl')) {
        LS.set('floUrl', flo);
        H.log('info', 'nouvelles cartes flo : ' + flo);
        // l'app recharge la page elle-même (nouvelle connexion) ; sans l'app, rechargement direct
        if (H.floLoaded) { if (H.native || window.HAPP_DEV) H.post('reload', {}); else location.reload(); return; }
        loadFlo(flo);
      }
      if (flo) {
        // entités codées en dur dans les cartes
        const txt = await fetch(flo).then(r => r.text()).catch(() => '');
        H.want(H.scanIds(txt));
      }
    } catch (e) { H.log('error', 'lecture des ressources : ' + e.message); }
  }
  function loadFlo(url) {
    if (!url || H.floLoaded) return;
    H.floLoaded = url;
    const s = document.createElement('script'); s.type = 'module'; s.src = url;
    s.onerror = () => H.log('error', 'chargement des cartes flo impossible : ' + url);
    document.head.appendChild(s);
  }
  // Registre d'affichage des entités et appareils (hass.entities / hass.devices) et traductions des états :
  // rechargés au plus toutes les 12 h, et les traductions à chaque nouvelle version de HA.
  async function loadMeta() {
    const now = Date.now();
    if (now - LS.get('metaAt', 0) > 12 * 3600000 || !Object.keys(H.regDisplay).length) {
      try {
        const [r, d] = await Promise.all([
          H.conn.call({ type: 'config/entity_registry/list_for_display' }, 60000),
          H.conn.call({ type: 'config/device_registry/list' }, 60000),
        ]);
        H.regDisplay = H.expandEnts(r); LS.set('ents', r);
        const devs = {};
        for (const x of d || []) devs[x.id] = { id: x.id, name: x.name, name_by_user: x.name_by_user, area_id: x.area_id, manufacturer: x.manufacturer, model: x.model, disabled_by: x.disabled_by, entry_type: x.entry_type, via_device_id: x.via_device_id };
        H.devDisplay = devs; LS.set('devs', devs);
        LS.set('metaAt', now);
        H.changed();
      } catch (e) { H.log('warn', 'registre : ' + e.message); }
    }
    if (LS.get('trVer') !== H.statusInfo || !Object.keys(H.TR).length) {
      try {
        const [a, b] = await Promise.all(['entity_component', 'entity'].map(category =>
          H.conn.call({ type: 'frontend/get_translations', language: 'fr', category }, 60000)));
        // on ne garde que les libellés d'états, et pour les intégrations : ceux des clés de traduction utilisées
        const used = new Set(Object.values(H.regDisplay).filter(e => e.translation_key).map(e => `${e.platform}.entity.${e.entity_id.split('.')[0]}.${e.translation_key}.`));
        const tr = {};
        for (const [k, v] of Object.entries(a.resources || {})) if (k.includes('.state.')) tr[k] = v;
        for (const [k, v] of Object.entries(b.resources || {})) {
          const m = k.match(/^component\.(.+\.)state\.[^.]+$/);
          if (m && used.has(m[1])) tr[k] = v;
        }
        H.TR = tr; LS.set('tr', tr); LS.set('trVer', H.statusInfo);
        H.changed();
      } catch (e) { H.log('warn', 'traductions : ' + e.message); }
    }
  }
  let domSub = null;
  function watchDomains() {
    if (domSub) return;
    domSub = H.tpl("{{ (states.light | list + states.image | list) | map(attribute='entity_id') | list }}", v => { if (Array.isArray(v)) H.want(v); });
  }

  H.on('status', async s => {
    if (s !== 'connected') return;
    H.conn.subscribe({ type: 'subscribe_events', event_type: 'lovelace_updated' }, ev => { if (!ev.data || ev.data.url_path === DASH) loadConfig(); });
    watchDomains();
    H.conn.call({ type: 'auth/current_user' }).then(u => { if (u && JSON.stringify(u) !== JSON.stringify(H.user)) { H.user = u; LS.set('user', u); H.changed(); } }).catch(() => {});
    await loadConfig();
    loadResources();
    loadMeta();
  });

  // ---------- Démarrage ----------
  H.insets = (top, bottom) => {
    document.documentElement.style.setProperty('--happ-top', top + 'px');
    document.documentElement.style.setProperty('--happ-bottom', bottom + 'px');
  };
  H.boot = () => {
    const flo = LS.get('floUrl'); if (flo) loadFlo(flo);
    if (H.cfg) { H.want(H.scanIds(JSON.stringify(H.cfg))); sendTabs(); }
    customElements.whenDefined('flo-nav3').then(() => { if (H.cfg) sendTabs(); const h = H.hass(); if (h) badges(h); });
    const first = (location.pathname.match(/^\/[^/]+\/([^/?#]+)/) || [])[1] || 'accueil';
    H.showView(/^voiture/.test(first) ? 'accueil' : first);
    H.changed();
    H.post('ready', { cached: !!H.cfg });
  };
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', H.boot); else H.boot();
})();
