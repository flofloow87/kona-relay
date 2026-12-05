/* HA app — moteur Maison : liaison avec Home Assistant (via l'app native), états, modèles Jinja, objet hass.
   Aucune donnée propre à une installation ici : tout vient de Home Assistant et reste en cache sur le téléphone. */
(() => {
  'use strict';
  const H = (window.HAPP = window.HAPP || {});

  // ---------- Stockage local (cache entre deux ouvertures) ----------
  // Dans l'app, le cache vit dans des fichiers de l'app : elle les injecte au chargement (window.HAPP_STORE)
  // et les réécrit sur demande (op « store »). Sans l'app (banc de test) : localStorage.
  const NS = window.HAPP_STORE;
  const LS = {
    get(k, d) {
      try { const v = NS ? NS[k] : localStorage.getItem('happ:' + k); return v == null ? d : JSON.parse(v); } catch (e) { return d; }
    },
    set(k, v) {
      const s = JSON.stringify(v);
      if (NS) { NS[k] = s; H.post('store', { k, v: s }); return; }
      try { localStorage.setItem('happ:' + k, s); } catch (e) { H.log('warn', 'cache plein : ' + k); }
    },
  };
  H.LS = LS;

  // ---------- Pont avec l'app native (ou le banc de test) ----------
  const native = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.happ;
  H.native = !!native;
  H.post = (op, data) => {
    try {
      if (native) native.postMessage(Object.assign({ op }, data || {}));
      else if (window.HAPP_DEV) window.HAPP_DEV.post(op, data || {});
    } catch (e) { console.error(e); }
  };
  H.log = (level, text) => {
    const t = String(text);
    (level === 'error' ? console.error : console.log)('[happ] ' + t);
    if (native) H.post('log', { level, text: t.slice(0, 2000) });
  };
  // Erreurs des cartes (chaque module flo-* attrape les siennes et les écrit en console) : remontées à l'app
  if (native) {
    const ce = console.error.bind(console);
    console.error = (...a) => { ce(...a); try { native.postMessage({ op: 'log', level: 'error', text: a.map(x => (x && x.stack) || String(x)).join(' ').slice(0, 2000) }); } catch (e) {} };
    window.addEventListener('error', e => H.post('log', { level: 'error', text: (e.message || 'erreur') + ' @' + (e.filename || '') + ':' + (e.lineno || '') }));
    window.addEventListener('unhandledrejection', e => H.post('log', { level: 'error', text: 'promesse : ' + ((e.reason && e.reason.message) || e.reason) }));
  }

  // ---------- Connexion WebSocket (ouverte et authentifiée par l'app native) ----------
  const C = {
    up: false, id: 0, pend: new Map(), subs: new Map(), defs: new Set(), waiters: [],
    raw(m) { const s = JSON.stringify(m); if (native) native.postMessage({ op: 'send', msg: s }); else if (window.HAPP_DEV) window.HAPP_DEV.send(s); },
    ready() { return this.up ? Promise.resolve() : new Promise(r => this.waiters.push(r)); },
    async call(m, timeout = 20000) {
      await this.ready();
      return new Promise((res, rej) => {
        const id = ++this.id; m = Object.assign({}, m, { id });
        const t = setTimeout(() => { this.pend.delete(id); rej(new Error('délai dépassé : ' + m.type)); }, timeout);
        this.pend.set(id, { res: v => { clearTimeout(t); res(v); }, rej: e => { clearTimeout(t); rej(e); } });
        this.raw(m);
      });
    },
    subscribe(m, cb) {
      const def = { m, cb, id: null };
      this.defs.add(def);
      if (this.up) this.start(def);
      return () => {
        this.defs.delete(def);
        if (def.id != null) { this.subs.delete(def.id); if (this.up) this.call({ type: 'unsubscribe_events', subscription: def.id }).catch(() => {}); def.id = null; }
      };
    },
    start(def) {
      const id = ++this.id; def.id = id;
      this.subs.set(id, def);
      this.pend.set(id, { res: () => {}, rej: e => H.log('error', 'abonnement ' + def.m.type + ' refusé : ' + (e.message || e)) });
      this.raw(Object.assign({}, def.m, { id }));
    },
    onStatus(up) {
      this.up = up;
      if (up) {
        this.id = 0; this.subs.clear();
        this.raw({ id: ++this.id, type: 'supported_features', features: { coalesce_messages: 1 } });
        for (const d of this.defs) this.start(d);
        const w = this.waiters; this.waiters = []; w.forEach(f => f());
      } else {
        for (const [, p] of this.pend) p.rej(new Error('connexion perdue'));
        this.pend.clear(); this.subs.clear();
        for (const d of this.defs) d.id = null;
      }
    },
    onMessage(m) {
      if (m.type === 'result') {
        const p = this.pend.get(m.id); if (!p) return;
        this.pend.delete(m.id);
        m.success ? p.res(m.result) : p.rej(Object.assign(new Error((m.error && m.error.message) || 'erreur'), { code: m.error && m.error.code }));
      } else if (m.type === 'event') {
        const d = this.subs.get(m.id); if (d) { try { d.cb(m.event); } catch (e) { H.log('error', e.stack || e); } }
      }
    },
  };
  H.conn = C;
  // Appelés par l'app native
  H.recv = text => { let m; try { m = JSON.parse(text); } catch (e) { return; } (Array.isArray(m) ? m : [m]).forEach(x => C.onMessage(x)); };
  H.status = (s, info) => {
    const up = s === 'connected';
    H.online = up; H.statusInfo = info || '';
    C.onStatus(up);
    document.documentElement.classList.toggle('happ-offline', !up);
    H.emit('status', s);
  };

  // ---------- Petits événements internes ----------
  const L = {};
  H.on = (k, f) => { (L[k] = L[k] || []).push(f); return () => { L[k] = L[k].filter(x => x !== f); }; };
  H.emit = (k, v) => (L[k] || []).forEach(f => { try { f(v); } catch (e) { H.log('error', e.stack || e); } });

  // ---------- États des entités ----------
  const ENT = /^[a-z_]+\.[a-z0-9_]+$/;
  const st = LS.get('states', {});           // format complet HA, gardé en cache
  const missed = new Set();
  const wanted = new Set(LS.get('wanted', []));
  let full = false;                          // abonnement à toutes les entités (vues qui listent tout)
  const iso = t => new Date(t * 1000).toISOString();
  function applyEntities(ev) {
    if (ev.a) for (const [id, v] of Object.entries(ev.a)) {
      st[id] = { entity_id: id, state: v.s, attributes: v.a || {}, context: typeof v.c === 'string' ? { id: v.c } : (v.c || {}), last_changed: iso(v.lc), last_updated: iso(v.lu || v.lc) };
    }
    if (ev.c) for (const [id, d] of Object.entries(ev.c)) {
      const o = st[id]; if (!o) continue;
      const n = { ...o, attributes: { ...o.attributes } };
      const p = d['+'];
      if (p) {
        if ('s' in p) n.state = p.s;
        if (p.a) Object.assign(n.attributes, p.a);
        if (p.c) n.context = typeof p.c === 'string' ? { id: p.c } : p.c;
        if (p.lc) n.last_changed = n.last_updated = iso(p.lc);
        else if (p.lu) n.last_updated = iso(p.lu);
      }
      if (d['-'] && d['-'].a) d['-'].a.forEach(k => delete n.attributes[k]);
      st[id] = n;
    }
    if (ev.r) ev.r.forEach(id => delete st[id]);
    changed();
  }
  let saveT = null;
  const save = () => {
    clearTimeout(saveT); saveT = null;
    // abonnement complet : on ne garde en cache que les entités utilisées par les vues
    const keep = full ? Object.fromEntries([...wanted].filter(i => st[i]).map(i => [i, st[i]])) : st;
    LS.set('states', keep); LS.set('wanted', [...wanted]);
  };
  H.flush = save;                            // appelé par l'app avant la mise en arrière-plan
  document.addEventListener('visibilitychange', () => { if (document.hidden) save(); });

  let entSub = null, resubT = null;
  function resubscribe() {
    clearTimeout(resubT);
    resubT = setTimeout(() => {
      if (entSub) entSub();
      const m = full ? { type: 'subscribe_entities' } : { type: 'subscribe_entities', entity_ids: [...wanted] };
      // H.fullReady : toutes les entités sont arrivées (cartes qui parcourent tout hass.states)
      entSub = C.subscribe(m, full ? ev => { applyEntities(ev); if (ev.a && !H.fullReady) { H.fullReady = true; H.emit('full'); } } : applyEntities);
    }, 150);
  }
  H.want = ids => { let n = 0; for (const i of ids) if (ENT.test(i) && !wanted.has(i)) { wanted.add(i); n++; } if (n) resubscribe(); };
  H.wantAll = () => { if (!full) { full = true; resubscribe(); } };
  H.scanIds = text => {
    const out = new Set();
    for (const m of String(text).matchAll(/\b([a-z_]{3,})\.([a-z0-9_]+[a-z0-9])\b/g)) if (DOMAINS.has(m[1])) out.add(m[0]);
    return out;
  };
  const DOMAINS = new Set(('sensor binary_sensor switch light cover lock climate input_boolean input_number input_select input_text input_datetime input_button ' +
    'select number camera button script automation person device_tracker weather calendar media_player fan water_heater scene sun zone ' +
    'alarm_control_panel vacuum lawn_mower update todo schedule timer counter image event text valve siren humidifier remote group').split(' '));
  H.DOMAINS = DOMAINS;

  // ---------- Objet hass passé aux cartes ----------
  const statesProxy = new Proxy(st, {
    get(t, k) {
      const v = t[k];
      if (v === undefined && typeof k === 'string' && ENT.test(k) && DOMAINS.has(k.split('.')[0]) && !missed.has(k)) { missed.add(k); H.want([k]); }
      return v;
    },
  });
  H.user = LS.get('user', null);              // utilisateur du jeton (auth/current_user), pour les conditions « user »
  // Registre d'affichage (hass.entities / hass.devices) et traductions des états : chargés par ui.js, gardés en cache
  H.regDisplay = LS.get('ents', null) ? expandEnts(LS.get('ents')) : {};
  H.devDisplay = LS.get('devs', {});
  H.TR = LS.get('tr', {});
  function expandEnts(r) {
    const cats = r.entity_categories || {}, out = {};
    for (const e of r.entities || []) out[e.ei] = {
      entity_id: e.ei, device_id: e.di, area_id: e.ai, labels: e.lb || [], platform: e.pl, translation_key: e.tk,
      display_precision: e.dp, entity_category: e.ec != null ? cats[e.ec] : undefined, hidden: !!e.hb, name: e.en, icon: e.ic, has_entity_name: !!e.hn,
    };
    return out;
  }
  H.expandEnts = expandEnts;
  const num = (v, d) => {
    const n = Number(v);
    if (!Number.isFinite(n)) return String(v);
    const opts = d == null ? { maximumFractionDigits: 2 } : { minimumFractionDigits: d, maximumFractionDigits: d };
    return n.toLocaleString('fr-FR', opts);
  };
  H.num = num;
  // comme le front HA : précision d'affichage du registre, sinon autant de décimales que l'état reçu
  const numState = (v, e, a) => {
    if (e && e.display_precision != null) return num(v, e.display_precision);
    if (Number.isInteger(Number(a && a.step)) && Number.isInteger(Number(v))) return num(v, 0);
    const d = String(v).includes('.') ? String(v).split('.')[1].length : 0;
    return Number(v).toLocaleString('fr-FR', { minimumFractionDigits: d, maximumFractionDigits: d });
  };
  const DT = new Intl.DateTimeFormat('fr-FR', { year: 'numeric', month: 'long', day: 'numeric', hour: '2-digit', minute: '2-digit' });
  H.formatDateTime = d => DT.format(d);
  H.TS_DOMAINS = new Set(['button', 'input_button', 'scene', 'event', 'image', 'notify', 'conversation', 'stt', 'tts', 'ai_task']);  // état = horodatage
  function trState(id, a, v) {
    const dom = id.split('.')[0], e = H.regDisplay[id], T = H.TR;
    if (e && e.translation_key && e.platform) { const t = T[`component.${e.platform}.entity.${dom}.${e.translation_key}.state.${v}`]; if (t) return t; }
    return (a.device_class && T[`component.${dom}.entity_component.${a.device_class}.state.${v}`]) || T[`component.${dom}.entity_component._.state.${v}`];
  }
  function formatEntityState(s, state) {
    if (!s) return '';
    const v = state != null ? state : s.state;
    const dom = s.entity_id.split('.')[0], a = s.attributes || {}, e = H.regDisplay[s.entity_id];
    if (v === 'unavailable') return 'Indisponible';
    if (v === 'unknown') return 'Inconnu';
    if (a.unit_of_measurement !== undefined && Number.isFinite(Number(v)) && v !== '') {
      const u = a.unit_of_measurement; return numState(v, e, a) + (u ? (u === '%' ? ' %' : ' ' + u) : '');
    }
    if ((dom === 'sensor' && a.device_class === 'timestamp' || H.TS_DOMAINS.has(dom) || dom === 'input_datetime' && a.has_date && a.has_time) && v) { const d = new Date(v); if (!isNaN(d)) return DT.format(d); }
    if ((dom === 'sensor' || dom === 'input_number' || dom === 'number') && Number.isFinite(Number(v)) && v !== '') return numState(v, e, a);
    const t = trState(s.entity_id, a, v) || H.STATE_FR(dom, a.device_class, v);
    return t != null ? t : v;
  }
  H.formatEntityState = formatEntityState;

  let hass = null, raf = 0;
  const listeners = new Set();
  H.onHass = f => { listeners.add(f); if (hass) f(hass); return () => listeners.delete(f); };
  function build() {
    raf = 0;
    hass = {
      states: statesProxy,
      entities: H.regDisplay || {}, devices: H.devDisplay || {}, areas: {}, floors: {},
      services: {}, panels: {},
      user: H.user || { id: '', name: '', is_admin: false, is_owner: false },
      language: 'fr', selectedLanguage: 'fr',
      locale: { language: 'fr', number_format: 'language', time_format: '24', date_format: 'language', first_weekday: 'monday', time_zone: 'local' },
      config: { unit_system: { temperature: '°C', length: 'km', mass: 'kg', volume: 'L', pressure: 'hPa', wind_speed: 'km/h' }, time_zone: 'Europe/Paris', language: 'fr', currency: 'EUR', version: H.statusInfo || '' },
      themes: { darkMode: true, theme: 'default', default_theme: 'default', themes: {} },
      selectedTheme: { theme: 'default', dark: true }, dockedSidebar: 'always_hidden', kioskMode: true,
      connected: !!H.online, panelUrl: 'dashboard-mobile', enableShortcuts: false,
      hassUrl: p => p || '',
      localize: k => H.TR[k] || '',
      formatEntityState, formatEntityAttributeValue: (s, k) => { const v = s && s.attributes ? s.attributes[k] : ''; return typeof v === 'number' ? num(v) : String(v ?? ''); },
      formatEntityAttributeName: (s, k) => k,
      formatEntityName: s => (s && s.attributes && s.attributes.friendly_name) || (s && s.entity_id) || '',
      callService: H.callService, callWS: m => C.call(m), callApi: H.callApi,
      fetchWithAuth: (p, o) => fetch(p, o),
      connection: H.connectionShim,
    };
    for (const f of listeners) { try { f(hass); } catch (e) { H.log('error', e.stack || e); } }
  }
  function changed() {
    if (!raf) raf = requestAnimationFrame(build);
    if (!saveT) saveT = setTimeout(save, 30000);   // et à chaque passage en arrière-plan (flush)
  }
  H.changed = changed;
  H.hass = () => hass;
  H.states = st;

  // ---------- Services, API REST, abonnements génériques ----------
  H.callService = async (domain, service, data, target, notify = true, returnResponse = false) => {
    const m = { type: 'call_service', domain, service, service_data: data || {} };
    if (target) m.target = target;
    if (returnResponse) m.return_response = true;
    try { return await C.call(m); }
    catch (e) { if (notify) H.toast('Échec : ' + domain + '.' + service + ' (' + (e.message || e) + ')'); throw e; }
  };
  H.callApi = async (method, path, body) => {
    const r = await fetch('/api/' + path, { method, headers: body ? { 'content-type': 'application/json' } : {}, body: body ? JSON.stringify(body) : undefined });
    if (!r.ok) throw new Error('HTTP ' + r.status);
    const ct = r.headers.get('content-type') || '';
    return ct.includes('json') ? r.json() : r.text();
  };
  H.connectionShim = {
    subscribeMessage: (cb, m) => Promise.resolve(C.subscribe(m, cb)),
    subscribeEvents: (cb, event_type) => Promise.resolve(C.subscribe(event_type ? { type: 'subscribe_events', event_type } : { type: 'subscribe_events' }, cb)),
    sendMessagePromise: m => C.call(m),
    sendMessage: m => { C.call(m).catch(() => {}); },
    addEventListener: () => {}, removeEventListener: () => {},
    get connected() { return !!H.online; },
  };

  // ---------- Modèles Jinja (rendus par Home Assistant, résultat gardé en cache) ----------
  const tplCache = LS.get('tpl', {});
  const tplSubs = new Map();                 // modèle -> {unsub, cbs:Set}
  let tplSave = null;
  H.tpl = (template, cb) => {
    const key = template;
    if (key in tplCache) cb(tplCache[key]);
    let e = tplSubs.get(key);
    if (!e) {
      e = { cbs: new Set(), unsub: null };
      tplSubs.set(key, e);
      e.unsub = C.subscribe({ type: 'render_template', template, strict: false, report_errors: false }, ev => {
        if (!('result' in ev)) return;
        const v = ev.result;
        tplCache[key] = v;
        clearTimeout(tplSave); tplSave = setTimeout(() => LS.set('tpl', tplCache), 3000);
        e.cbs.forEach(f => f(v));
      });
    }
    e.cbs.add(cb);
    return () => { e.cbs.delete(cb); if (!e.cbs.size) { e.unsub(); tplSubs.delete(key); } };
  };
  H.isTpl = s => typeof s === 'string' && /\{\{|\{%/.test(s);

  H.relTime = d => {
    const s = (d.getTime() - Date.now()) / 1000, a = Math.abs(s);
    const rtf = new Intl.RelativeTimeFormat('fr', { numeric: 'auto' });
    if (a < 45) return 'à l’instant';
    if (a < 3600) return rtf.format(Math.round(s / 60), 'minute');
    if (a < 86400) return rtf.format(Math.round(s / 3600), 'hour');
    return rtf.format(Math.round(s / 86400), 'day');
  };

  // ---------- Traductions des états les plus courants ----------
  const ON_OFF = { on: 'Allumé', off: 'Éteint' };
  const BS = {
    door: ['Ouverte', 'Fermée'], window: ['Ouverte', 'Fermée'], opening: ['Ouvert', 'Fermé'], garage_door: ['Ouverte', 'Fermée'],
    motion: ['Détecté', 'Non détecté'], occupancy: ['Détecté', 'Non détecté'], presence: ['Présent', 'Absent'], moving: ['En mouvement', 'Immobile'],
    connectivity: ['Connecté', 'Déconnecté'], plug: ['Branché', 'Débranché'], power: ['Sous tension', 'Hors tension'],
    battery: ['Faible', 'Normale'], battery_charging: ['En charge', 'Pas en charge'], problem: ['Problème', 'OK'], safety: ['Danger', 'Sûr'],
    smoke: ['Détectée', 'Non détectée'], moisture: ['Humide', 'Sec'], running: ['En marche', 'Arrêté'], light: ['Lumière', 'Pas de lumière'],
    lock: ['Déverrouillé', 'Verrouillé'], update: ['Mise à jour disponible', 'À jour'], vibration: ['Détectée', 'Calme'], sound: ['Détecté', 'Calme'],
    heat: ['Chaud', 'Normal'], cold: ['Froid', 'Normal'], gas: ['Gaz', 'Normal'], carbon_monoxide: ['Détecté', 'Non détecté'], tamper: ['Sabotage', 'OK'],
  };
  const DOM = {
    cover: { open: 'Ouvert', closed: 'Fermé', opening: 'Ouverture…', closing: 'Fermeture…', stopped: 'Arrêté' },
    lock: { locked: 'Verrouillé', unlocked: 'Déverrouillé', locking: 'Verrouillage', unlocking: 'Déverrouillage', jammed: 'Bloqué', open: 'Ouvert', opening: 'Ouverture' },
    climate: { off: 'Arrêt', heat: 'Chauffage', cool: 'Froid', heat_cool: 'Chaud/froid', auto: 'Auto', dry: 'Déshumidification', fan_only: 'Ventilation' },
    person: { home: 'Maison', not_home: 'Absent' }, device_tracker: { home: 'Maison', not_home: 'Absent' },
    sun: { above_horizon: 'Levé', below_horizon: 'Couché' },
    vacuum: { cleaning: 'Nettoyage', docked: 'À la base', returning: 'Retour à la base', idle: 'Inactif', paused: 'En pause', error: 'Erreur' },
    lawn_mower: { mowing: 'Tonte', docked: 'À la base', returning: 'Retour à la base', paused: 'En pause', error: 'Erreur' },
    alarm_control_panel: { disarmed: 'Désactivée', armed_home: 'Armée (présence)', armed_away: 'Armée (absence)', armed_night: 'Armée (nuit)', triggered: 'Déclenchée', arming: 'Armement…', pending: 'En attente' },
    media_player: { playing: 'Lecture', paused: 'En pause', idle: 'Inactif', standby: 'Veille', on: 'Allumé', off: 'Éteint' },
    water_heater: { off: 'Arrêt', eco: 'Éco', electric: 'Électrique', performance: 'Performance', heat_pump: 'Pompe à chaleur' },
    weather: { 'clear-night': 'Nuit dégagée', cloudy: 'Nuageux', fog: 'Brouillard', hail: 'Grêle', lightning: 'Orages', 'lightning-rainy': 'Orages pluvieux', partlycloudy: 'Éclaircies', pouring: 'Averses', rainy: 'Pluie', snowy: 'Neige', 'snowy-rainy': 'Neige fondue', sunny: 'Ensoleillé', windy: 'Venteux', 'windy-variant': 'Venteux', exceptional: 'Exceptionnel' },
    timer: { active: 'Actif', idle: 'Inactif', paused: 'En pause' },
    update: { on: 'Mise à jour disponible', off: 'À jour' },
    calendar: { on: 'En cours', off: 'Rien en cours' },
    schedule: { on: 'Actif', off: 'Inactif' },
  };
  H.STATE_FR = (dom, dc, v) => {
    if (dom === 'binary_sensor') { const p = BS[dc]; if (p) return v === 'on' ? p[0] : v === 'off' ? p[1] : null; return v === 'on' ? 'Activé' : v === 'off' ? 'Désactivé' : null; }
    if (DOM[dom] && DOM[dom][v] != null) return DOM[dom][v];
    if (['light', 'switch', 'input_boolean', 'fan', 'automation', 'script', 'siren', 'humidifier', 'remote', 'group'].includes(dom)) return ON_OFF[v] ?? null;
    return null;
  };
})();
