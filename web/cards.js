/* HA app — moteur Maison : cartes Lovelace de base (tile, chips, conditional, piles, heading, button, markdown,
   picture-entity, thermostat, graphiques…), actions, conditions de visibilité, fiche d'entité. */
(() => {
  'use strict';
  const H = window.HAPP;
  const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  H.esc = esc;

  // ---------- Couleurs nommées HA ----------
  const COL = {
    primary: '#03a9f4', accent: '#ff9800', red: '#f44336', pink: '#e91e63', purple: '#926bc7', 'deep-purple': '#6e41ab', indigo: '#3f51b5',
    blue: '#2196f3', 'light-blue': '#03a9f4', cyan: '#00bcd4', teal: '#009688', green: '#4caf50', 'light-green': '#8bc34a', lime: '#cddc39',
    yellow: '#ffeb3b', amber: '#ffc107', orange: '#ff9800', 'deep-orange': '#ff6f22', brown: '#795548', grey: '#9e9e9e', 'light-grey': '#bdbdbd',
    'dark-grey': '#606060', 'blue-grey': '#607d8b', black: '#000000', white: '#ffffff', disabled: '#6f6f6f', 'state-icon': '#8a9ba8',
  };
  H.color = c => (c && COL[c]) || c || null;
  const OFF = new Set(['off', 'closed', 'unavailable', 'unknown', 'idle', 'standby', 'docked', 'not_home', 'disarmed', 'paused', 'stopped', 'below_horizon']);
  H.isActive = s => !!s && !OFF.has(s.state);
  H.stateColor = (s, forced) => {
    if (forced && forced !== 'state') return H.color(forced);
    if (!s) return COL.disabled;
    const d = s.entity_id.split('.')[0], v = s.state, a = s.attributes || {};
    if (v === 'unavailable' || v === 'unknown') return COL.disabled;
    if (d === 'lock') return v === 'locked' ? COL.green : v === 'jammed' ? COL.red : v.endsWith('ing') ? COL.orange : COL.red;
    if (d === 'cover') return v === 'closed' ? null : COL.purple;
    if (d === 'climate') return { heat: COL['deep-orange'], cool: COL.blue, heat_cool: COL.amber, auto: COL.green, dry: COL.orange, fan_only: COL.cyan }[v] || null;
    if (d === 'person' || d === 'device_tracker') return v === 'home' ? COL.green : null;
    if (d === 'alarm_control_panel') return v === 'disarmed' ? COL.green : v === 'triggered' ? COL.red : COL.orange;
    if (d === 'binary_sensor') return v === 'on' ? (['problem', 'safety', 'smoke', 'gas', 'carbon_monoxide', 'tamper'].includes(a.device_class) ? COL.red : COL.amber) : null;
    if (['sensor', 'input_number', 'number', 'input_text', 'text', 'weather', 'sun', 'event', 'button', 'input_button', 'scene', 'select', 'input_select'].includes(d)) return COL['state-icon'];
    if (d === 'light' && v === 'on' && a.rgb_color) return `rgb(${a.rgb_color.join(',')})`;
    return H.isActive(s) ? COL.amber : null;
  };

  // ---------- Icônes ----------
  const DOMAIN_ICON = {
    light: s => s && s.state === 'on' ? 'lightbulb' : 'lightbulb-outline', switch: s => s && s.state === 'on' ? 'toggle-switch-variant' : 'toggle-switch-variant-off',
    cover: s => { const dc = s && s.attributes.device_class; const o = s && s.state !== 'closed'; if (dc === 'garage') return o ? 'garage-open' : 'garage'; if (dc === 'gate') return o ? 'gate-open' : 'gate'; if (dc === 'door') return o ? 'door-open' : 'door-closed'; return o ? 'window-shutter-open' : 'window-shutter'; },
    lock: s => !s ? 'lock' : s.state === 'unlocked' || s.state === 'open' ? 'lock-open-variant' : s.state === 'jammed' ? 'lock-alert' : 'lock',
    climate: () => 'thermostat', person: s => s && s.state === 'home' ? 'account' : 'account-arrow-right', device_tracker: () => 'map-marker',
    camera: () => 'video', binary_sensor: s => { const dc = s && s.attributes.device_class, on = s && s.state === 'on'; return ({ door: on ? 'door-open' : 'door-closed', window: on ? 'window-open' : 'window-closed', motion: on ? 'motion-sensor' : 'motion-sensor-off', occupancy: on ? 'home-account' : 'home-outline', presence: on ? 'home-account' : 'home-outline', connectivity: on ? 'check-network-outline' : 'close-network-outline', plug: on ? 'power-plug' : 'power-plug-off', problem: on ? 'alert-circle' : 'check-circle', battery: on ? 'battery-outline' : 'battery', smoke: on ? 'smoke-detector-variant-alert' : 'smoke-detector-variant', moisture: on ? 'water' : 'water-off', running: on ? 'play' : 'stop', lock: on ? 'lock-open-variant' : 'lock' }[dc]) || (on ? 'checkbox-marked-circle' : 'radiobox-blank'); },
    sensor: s => { const dc = s && s.attributes.device_class; return ({ temperature: 'thermometer', humidity: 'water-percent', power: 'flash', energy: 'lightning-bolt', battery: 'battery', illuminance: 'brightness-5', pressure: 'gauge', carbon_dioxide: 'molecule-co2', pm25: 'blur', voltage: 'sine-wave', current: 'current-ac', timestamp: 'clock-outline', monetary: 'cash', duration: 'timer-outline', distance: 'map-marker-distance', speed: 'speedometer', signal_strength: 'wifi' }[dc]) || 'eye'; },
    input_boolean: s => s && s.state === 'on' ? 'check-circle-outline' : 'close-circle-outline', input_number: () => 'ray-vertex', number: () => 'ray-vertex',
    input_select: () => 'format-list-bulleted', select: () => 'format-list-bulleted', button: () => 'gesture-tap-button', input_button: () => 'gesture-tap-button',
    script: () => 'script-text', automation: () => 'robot', scene: () => 'palette', fan: () => 'fan', media_player: () => 'cast', weather: () => 'weather-partly-cloudy',
    sun: s => s && s.state === 'above_horizon' ? 'white-balance-sunny' : 'weather-night', calendar: () => 'calendar', vacuum: () => 'robot-vacuum', lawn_mower: () => 'robot-mower',
    update: s => s && s.state === 'on' ? 'package-up' : 'package', alarm_control_panel: () => 'shield-home', water_heater: () => 'water-boiler', schedule: () => 'calendar-clock',
    timer: () => 'timer-outline', image: () => 'image', event: () => 'gesture-double-tap', siren: () => 'bullhorn', valve: () => 'valve', todo: () => 'clipboard-list',
  };
  H.stateIcon = (s, forced) => {
    if (forced) return forced;
    if (s && s.attributes && s.attributes.icon) return s.attributes.icon;
    const d = s ? s.entity_id.split('.')[0] : '';
    const f = DOMAIN_ICON[d];
    return 'mdi:' + (f ? f(s) : 'bookmark');
  };
  const svgPath = name => {
    if (!name) return null;
    const n = String(name).replace(/^mdi:/, '');
    return window.MDI && (window.MDI[n] || window.MDI[window.MDI_ALIAS && window.MDI_ALIAS[n]]);
  };
  H.svgIcon = (name, size) => {
    const p = svgPath(name);
    return `<svg viewBox="0 0 24 24" width="${size || 24}" height="${size || 24}" fill="currentColor" aria-hidden="true">${p ? `<path d="${p}"/>` : ''}</svg>`;
  };

  // ha-icon : utilisé par les cartes flo-* ; ha-card : boîte de carte au style HA
  if (!customElements.get('ha-icon')) customElements.define('ha-icon', class extends HTMLElement {
    static get observedAttributes() { return ['icon']; }
    constructor() { super(); this.attachShadow({ mode: 'open' }); }
    connectedCallback() { this.draw(); }
    attributeChangedCallback() { this.draw(); }
    set icon(v) { if (v == null) this.removeAttribute('icon'); else this.setAttribute('icon', v); }
    get icon() { return this.getAttribute('icon'); }
    draw() {
      const p = svgPath(this.getAttribute('icon'));
      this.shadowRoot.innerHTML = `<style>:host{display:inline-flex;align-items:center;justify-content:center;position:relative;vertical-align:middle;fill:currentcolor;width:var(--mdc-icon-size,24px);height:var(--mdc-icon-size,24px)}svg{width:100%;height:100%;pointer-events:none;display:block}</style><svg viewBox="0 0 24 24">${p ? `<path d="${p}"/>` : ''}</svg>`;
    }
  });
  if (!customElements.get('ha-svg-icon')) customElements.define('ha-svg-icon', class extends HTMLElement {
    set path(p) { this.innerHTML = `<svg viewBox="0 0 24 24" style="width:var(--mdc-icon-size,24px);height:var(--mdc-icon-size,24px);fill:currentColor;display:block"><path d="${p}"/></svg>`; }
  });
  if (!customElements.get('ha-card')) customElements.define('ha-card', class extends HTMLElement {
    constructor() { super(); const r = this.attachShadow({ mode: 'open' }); r.innerHTML = '<style>:host{display:block;background:var(--ha-card-background,var(--card-background-color,#1c1c1c));border-radius:var(--ha-card-border-radius,12px);border:var(--ha-card-border-width,1px) solid var(--ha-card-border-color,var(--divider-color,rgba(225,225,225,.12)));box-shadow:var(--ha-card-box-shadow,none);color:var(--primary-text-color);position:relative;box-sizing:border-box;transition:background .3s}.h{font-size:var(--ha-card-header-font-size,20px);padding:16px 16px 8px;color:var(--ha-card-header-color,var(--primary-text-color))}</style><div class="h" part="header" hidden></div><slot></slot>'; }
    set header(v) { const h = this.shadowRoot.querySelector('.h'); h.hidden = !v; h.textContent = v || ''; }
  });

  // ---------- Base des cartes ----------
  class Base extends HTMLElement {
    constructor() { super(); this.attachShadow({ mode: 'open' }); this._unsubs = []; }
    setConfig(c) { this.config = c; this._built = false; if (this.isConnected) { this.update(); this._cm(); } }
    set hass(h) { this._hass = h; this.update(); this._cm(); }
    get hass() { return this._hass; }
    connectedCallback() { this.update(); this._cm(); }
    // style card_mod de la carte (bloc « style » simple), placé en dernier pour l'emporter
    _cm() {
      const t = this.cardMod(); if (!t && !this._cmEl) return;
      if (!this._cmEl || !this._cmEl.isConnected) {
        this._cmEl = this.shadowRoot.querySelector('style.cm') || Object.assign(document.createElement('style'), { className: 'cm' });
        this.shadowRoot.appendChild(this._cmEl);
      }
      if (this._cmEl.textContent !== t) this._cmEl.textContent = t;
    }
    disconnectedCallback() { this._unsubs.forEach(f => f()); this._unsubs = []; this._tpl = {}; this._built = false; }
    st(id) { return this._hass && id ? this._hass.states[id] : undefined; }
    // Valeur qui peut être un modèle Jinja : rendue par HA, réaffichée à chaque changement
    tv(key, value) {
      if (!H.isTpl(value)) return value;
      this._tpl = this._tpl || {};
      if (!(key in this._tpl)) { this._tpl[key] = ''; this._unsubs.push(H.tpl(value, v => { this._tpl[key] = v; this.update(); })); }
      return this._tpl[key];
    }
    cardMod() {
      const cm = this.config && this.config.card_mod; if (!cm) return '';
      const s = typeof cm.style === 'string' ? cm.style : cm.style && typeof cm.style['.'] === 'string' ? cm.style['.'] : '';
      return s ? this.tv('card_mod', s) : '';
    }
    getCardSize() { return 1; }
    update() {}
  }
  H.Base = Base;

  // ---------- Actions (tap / hold) ----------
  const TOGGLE = new Set(['light', 'switch', 'input_boolean', 'fan', 'automation', 'siren', 'humidifier', 'group', 'cover', 'lock', 'script', 'scene', 'button', 'input_button']);
  H.toggle = s => {
    const [d] = s.entity_id.split('.'), v = s.state;
    if (d === 'cover') return H.callService('cover', v === 'closed' ? 'open_cover' : 'close_cover', {}, { entity_id: s.entity_id });
    if (d === 'lock') return H.confirm(`${v === 'locked' ? 'Déverrouiller' : 'Verrouiller'} ${s.attributes.friendly_name || s.entity_id} ?`).then(ok => ok && H.callService('lock', v === 'locked' ? 'unlock' : 'lock', {}, { entity_id: s.entity_id }));
    if (d === 'script') return H.callService('script', 'turn_on', {}, { entity_id: s.entity_id });
    if (d === 'scene') return H.callService('scene', 'turn_on', {}, { entity_id: s.entity_id });
    if (d === 'button' || d === 'input_button') return H.callService(d, 'press', {}, { entity_id: s.entity_id });
    return H.callService(['light', 'switch', 'fan', 'input_boolean', 'automation', 'siren', 'humidifier'].includes(d) ? d : 'homeassistant', v === 'on' ? 'turn_off' : 'turn_on', {}, { entity_id: s.entity_id });
  };
  H.canToggle = id => TOGGLE.has(String(id).split('.')[0]);
  H.navigate = path => {
    path = String(path || '');
    // autre page de Home Assistant (Énergie, add-on…) : ouverte par l'app (appli Home Assistant ou navigateur)
    if (/^\//.test(path) && !/^\/dashboard-mobile\//.test(path)) return H.post('url', { url: path });
    const p = path.replace(/^\/?dashboard-mobile\//, '').replace(/^\//, '').split('?')[0];
    if (/^voiture/.test(p)) return H.post('mode', { mode: 'voiture' });
    H.showView(p);
  };
  H.runAction = async (el, cfg, act, entity) => {
    const a = act || { action: 'more-info' };
    if (!a || a.action === 'none') return;
    if (a.confirmation) {
      const txt = a.confirmation.text || (typeof a.confirmation === 'string' ? a.confirmation : 'Confirmer ?');
      if (!(await H.confirm(txt))) return;
    }
    H.post('haptic', { style: 'light' });
    const ent = a.entity || entity || (cfg && cfg.entity);
    switch (a.action) {
      case 'more-info': if (ent) H.moreInfo(ent, el); return;
      case 'toggle': { const s = H.states[ent]; if (s) await H.toggle(s); return; }
      case 'navigate': return H.navigate(a.navigation_path);
      case 'url': return H.post('url', { url: a.url_path });
      case 'call-service': case 'perform-action': {
        const svc = a.perform_action || a.service; if (!svc) return;
        const [d, s] = svc.split('.');
        return H.callService(d, s, a.data || a.service_data || {}, a.target);
      }
      case 'fire-dom-event': el && el.dispatchEvent(new CustomEvent('ll-custom', { detail: a, bubbles: true, composed: true })); return;
      default: return;
    }
  };
  // tap, appui long (500 ms), double tap ignoré
  H.bindTap = (node, onTap, onHold) => {
    let t = null, held = false, sx = 0, sy = 0;
    node.addEventListener('pointerdown', e => { held = false; sx = e.clientX; sy = e.clientY; if (onHold) t = setTimeout(() => { held = true; onHold(e); }, 500); });
    const cancel = () => { clearTimeout(t); t = null; };
    node.addEventListener('pointermove', e => { if (Math.abs(e.clientX - sx) + Math.abs(e.clientY - sy) > 10) cancel(); });
    node.addEventListener('pointerleave', cancel);
    node.addEventListener('pointercancel', cancel);
    node.addEventListener('click', e => { cancel(); if (held) { held = false; return; } onTap(e); });
  };

  // ---------- Conditions (visibility, conditional) ----------
  H.checkConditions = (conds, hass) => (conds || []).every(c => H.checkCondition(c, hass));
  H.checkCondition = (c, hass) => {
    const kind = c.condition || (c.entity ? 'state' : 'and');
    const s = c.entity && hass.states[c.entity];
    const val = s ? (c.attribute ? s.attributes[c.attribute] : s.state) : undefined;
    const arr = x => Array.isArray(x) ? x.map(String) : x == null ? null : [String(x)];
    switch (kind) {
      case 'state': {
        const yes = arr(c.state), no = arr(c.state_not);
        if (yes && !yes.includes(String(val))) return false;
        if (no && no.includes(String(val))) return false;
        return true;
      }
      case 'numeric_state': {
        const n = Number(val); if (!Number.isFinite(n)) return false;
        const lim = x => typeof x === 'string' && hass.states[x] ? Number(hass.states[x].state) : Number(x);
        if (c.above != null && !(n > lim(c.above))) return false;
        if (c.below != null && !(n < lim(c.below))) return false;
        return true;
      }
      case 'screen': return !c.media_query || window.matchMedia(c.media_query).matches;
      case 'user': return true;
      case 'and': return H.checkConditions(c.conditions, hass);
      case 'or': return (c.conditions || []).some(x => H.checkCondition(x, hass));
      case 'not': return !(c.conditions || []).some(x => H.checkCondition(x, hass));
      default: return true;
    }
  };

  // ---------- Création des cartes ----------
  const BUILTIN = {};
  H.defineCard = (type, cls) => { const tag = 'happ-' + type; if (!customElements.get(tag)) customElements.define(tag, cls); BUILTIN[type] = tag; };
  H.createCard = (cfg) => {
    let el;
    const type = String(cfg.type || 'entity');
    if (BUILTIN[type]) el = document.createElement(BUILTIN[type]);
    else if (type.startsWith('custom:')) {
      const tag = type.slice(7);
      if (customElements.get(tag)) el = document.createElement(tag);
      else {
        el = document.createElement('happ-pending');
        el.wanted = tag;
        customElements.whenDefined(tag).then(() => { const real = H.createCard(cfg); if (el._hass) real.hass = el._hass; el.replaceWith(real); });
        setTimeout(() => { if (el.isConnected) el.innerHTML = `<div class="happ-missing">Carte ${esc(tag)} indisponible</div>`; }, 8000);
        return el;
      }
    } else { el = document.createElement('happ-unknown'); el.innerHTML = `<div class="happ-missing">Carte « ${esc(type)} » pas encore prise en charge</div>`; return el; }
    try { el.setConfig(cfg); } catch (e) { H.log('error', 'carte ' + type + ' : ' + (e.message || e)); }
    const h = H.hass(); if (h) el.hass = h;
    return el;
  };
  if (!customElements.get('happ-pending')) customElements.define('happ-pending', class extends HTMLElement { set hass(h) { this._hass = h; } });
  if (!customElements.get('happ-unknown')) customElements.define('happ-unknown', class extends HTMLElement { set hass(h) {} });

  const BASE_CSS = `:host{display:block}*{box-sizing:border-box}ha-card{height:100%;overflow:hidden}.pr{color:var(--primary-text-color)}.se{color:var(--secondary-text-color)}`;

  // ---------- tile ----------
  H.defineCard('tile', class extends Base {
    update() {
      const c = this.config, h = this._hass; if (!c || !h) return;
      const s = this.st(c.entity);
      const name = c.name || (s && s.attributes.friendly_name) || c.entity;
      const col = H.stateColor(s, c.color) || 'var(--disabled-color,#6f6f6f)';
      const on = H.isActive(s);
      const icon = c.icon || H.stateIcon(s);
      // comme la tuile HA : un horodatage s'affiche en temps relatif
      const ts = s && (s.attributes.device_class === 'timestamp' || H.TS_DOMAINS.has(s.entity_id.split('.')[0])) && !['unavailable', 'unknown', ''].includes(s.state) && !isNaN(new Date(s.state));
      let state = !s ? 'Introuvable' : ts ? H.relTime(new Date(s.state)).replace(/^./, x => x.toUpperCase()) : H.formatEntityState(s);
      if (c.state_content) {
        const parts = [].concat(c.state_content).map(k => k === 'state' ? state : k === 'last_changed' ? H.relTime(new Date(s.last_changed)) : k === 'last_updated' ? H.relTime(new Date(s.last_updated)) : s && s.attributes[k] != null ? H.num(s.attributes[k]) : '').filter(Boolean);
        state = parts.join(' · ');
      }
      if (!this._built) {
        this._built = true;
        this.shadowRoot.innerHTML = `<style>${BASE_CSS}
          ha-card{padding:10px;display:flex;flex-direction:column;justify-content:center;gap:10px;cursor:pointer;-webkit-tap-highlight-color:transparent}
          .row{display:flex;align-items:center;gap:10px;min-width:0}
          .ic{flex:none;width:36px;height:36px;border-radius:50%;display:flex;align-items:center;justify-content:center;transition:background .25s,color .25s}
          .tx{min-width:0;display:flex;flex-direction:column}
          .n{font-size:14px;font-weight:500;line-height:20px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;color:var(--primary-text-color)}
          .s{font-size:12px;line-height:16px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;color:var(--secondary-text-color)}
          .ft{display:flex;gap:8px}.ft button{flex:1;height:42px;border:0;border-radius:12px;background:rgba(255,255,255,.07);color:var(--primary-text-color);display:flex;align-items:center;justify-content:center}
          .ft button:disabled{opacity:.35}.ft select{flex:1;height:42px;border-radius:12px;border:0;background:rgba(255,255,255,.07);color:var(--primary-text-color);padding:0 12px;font:inherit}
          ha-card.vert .row{flex-direction:column;text-align:center}.vert .tx{align-items:center}</style>
          <ha-card><div class="row"><div class="ic"><ha-icon></ha-icon></div><div class="tx"><span class="n"></span><span class="s"></span></div></div><div class="ft"></div></ha-card>`;
        const card = this.shadowRoot.querySelector('ha-card');
        card.classList.toggle('vert', !!c.vertical);
        H.bindTap(this.shadowRoot.querySelector('.row'), e => {
          const onIcon = e.composedPath().some(n => n.classList && n.classList.contains('ic'));
          const act = onIcon ? (c.icon_tap_action || (H.canToggle(c.entity) && !['lock', 'cover'].includes(c.entity.split('.')[0]) ? { action: 'toggle' } : { action: 'more-info' })) : (c.tap_action || { action: 'more-info' });
          H.runAction(this, c, act, c.entity);
        }, () => H.runAction(this, c, c.hold_action || { action: 'more-info' }, c.entity));
        this.drawFeatures();
      }
      const r = this.shadowRoot;
      const ic = r.querySelector('.ic');
      ic.style.color = on || s && ['sensor', 'lock'].includes(s.entity_id.split('.')[0]) ? col : 'var(--state-inactive-color,#8a8f95)';
      ic.style.background = on || s && s.entity_id.startsWith('lock.') ? `color-mix(in srgb, ${col} 20%, transparent)` : 'rgba(255,255,255,.06)';
      r.querySelector('ha-icon').setAttribute('icon', icon);
      r.querySelector('.n').textContent = c.hide_name ? '' : name;
      r.querySelector('.s').textContent = c.hide_state ? '' : state;
      this.updateFeatures(s);
    }
    drawFeatures() {
      const c = this.config, ft = this.shadowRoot.querySelector('.ft');
      ft.innerHTML = ''; ft.hidden = !(c.features && c.features.length);
      for (const f of c.features || []) {
        if (f.type === 'cover-open-close') {
          for (const [svc, ic, cls] of [['open_cover', 'arrow-up', 'o'], ['stop_cover', 'stop', 'p'], ['close_cover', 'arrow-down', 'c']]) {
            const b = document.createElement('button'); b.className = cls; b.innerHTML = H.svgIcon(ic, 22);
            b.onclick = ev => { ev.stopPropagation(); H.post('haptic', { style: 'medium' }); H.callService('cover', svc, {}, { entity_id: c.entity }); };
            ft.appendChild(b);
          }
        } else if (f.type === 'select-options') {
          const sel = document.createElement('select');
          sel.onchange = () => { const d = c.entity.split('.')[0]; H.callService(d === 'input_select' ? 'input_select' : 'select', 'select_option', { option: sel.value }, { entity_id: c.entity }); };
          sel.onclick = ev => ev.stopPropagation();
          ft.appendChild(sel);
        }
      }
    }
    updateFeatures(s) {
      const ft = this.shadowRoot.querySelector('.ft'); if (!ft || !s) return;
      const v = s.state;
      const o = ft.querySelector('.o'), c = ft.querySelector('.c');
      if (o) o.disabled = v === 'open' && !(s.attributes.current_position < 100);
      if (c) c.disabled = v === 'closed';
      const sel = ft.querySelector('select');
      if (sel) {
        const opts = s.attributes.options || [];
        if (sel.dataset.k !== opts.join('|')) { sel.innerHTML = opts.map(x => `<option>${esc(x)}</option>`).join(''); sel.dataset.k = opts.join('|'); }
        sel.value = v;
      }
    }
  });

  // ---------- Pastilles mushroom (chips) ----------
  const MCOL = { red: '244,67,54', pink: '233,30,99', purple: '146,107,199', 'deep-purple': '110,65,171', indigo: '63,81,181', blue: '33,150,243', 'light-blue': '3,169,244', cyan: '0,188,212', teal: '0,150,136', green: '76,175,80', 'light-green': '139,195,74', lime: '205,220,57', yellow: '255,235,59', amber: '255,193,7', orange: '255,152,0', 'deep-orange': '255,111,34', brown: '121,85,72', grey: '158,158,158', 'blue-grey': '96,125,139', black: '0,0,0', white: '255,255,255', disabled: '111,111,111' };
  const mcol = c => !c ? null : MCOL[c] ? `rgb(${MCOL[c]})` : c;
  H.defineCard('custom:mushroom-chips-card', class extends Base {
    update() {
      const c = this.config, h = this._hass; if (!c || !h) return;
      if (!this._built) {
        this._built = true;
        this.shadowRoot.innerHTML = `<style>${BASE_CSS}
          ha-card{background:none;border:0;box-shadow:none;overflow:visible}
          .chips{display:flex;flex-wrap:wrap;gap:var(--chip-spacing,8px);justify-content:${c.alignment === 'center' ? 'center' : c.alignment === 'end' ? 'flex-end' : c.alignment === 'justify' ? 'space-between' : 'flex-start'}}
          .chip{display:inline-flex;align-items:center;gap:calc(var(--chip-height,36px)*.15);height:var(--chip-height,36px);padding:0 calc(var(--chip-height,36px)*.28);border-radius:var(--chip-border-radius,19px);
            background:var(--chip-background,var(--ha-card-background,var(--card-background-color,#1c1c1c)));border:var(--chip-border-width,1px) solid var(--chip-border-color,rgba(255,255,255,.12));
            box-shadow:var(--chip-box-shadow,none);color:var(--primary-text-color);font-size:var(--chip-font-size,calc(var(--chip-height,36px)*.3));font-weight:var(--chip-font-weight,bold);cursor:pointer;white-space:nowrap;-webkit-tap-highlight-color:transparent}
          .chip ha-icon{--mdc-icon-size:var(--chip-icon-size,calc(var(--chip-height,36px)*.5))}.chip[hidden]{display:none}</style>
          <ha-card><div class="chips"></div></ha-card><style class="cm"></style>`;
        this._chips = [];
        const box = this.shadowRoot.querySelector('.chips');
        (c.chips || []).forEach((ch, i) => {
          const n = document.createElement('div'); n.className = 'chip';
          n.innerHTML = '<ha-icon></ha-icon><span></span>';
          H.bindTap(n, () => { const inner = ch.type === 'conditional' ? ch.chip : ch; H.runAction(this, inner, inner.tap_action || { action: 'more-info' }, inner.entity); },
            () => { const inner = ch.type === 'conditional' ? ch.chip : ch; if (inner.hold_action) H.runAction(this, inner, inner.hold_action, inner.entity); });
          box.appendChild(n); this._chips.push(n);
        });
      }
      this.shadowRoot.querySelector('.cm').textContent = this.cardMod();
      (c.chips || []).forEach((ch, i) => {
        const n = this._chips[i];
        let x = ch;
        if (ch.type === 'conditional') { if (!H.checkConditions(ch.conditions, h)) { n.hidden = true; return; } x = ch.chip || {}; }
        n.hidden = false;
        const s = x.entity ? this.st(x.entity) : null;
        let icon, color, text;
        if (x.type === 'template') {
          icon = this.tv(i + 'i', x.icon); color = mcol(this.tv(i + 'c', x.icon_color)); text = this.tv(i + 't', x.content);
        } else if (x.type === 'entity') {
          icon = x.icon || H.stateIcon(s); color = x.icon_color ? mcol(x.icon_color) : H.stateColor(s); text = x.content_info === 'name' ? (x.name || s && s.attributes.friendly_name) : x.content_info === 'none' ? '' : s ? H.formatEntityState(s) : '';
        } else if (x.type === 'weather') {
          icon = 'mdi:weather-' + (s ? s.state : 'cloudy').replace('partlycloudy', 'partly-cloudy').replace('clear-night', 'night'); text = s ? H.num(s.attributes.temperature) + ' °C' : '';
        } else if (x.type === 'action' || x.type === 'menu' || x.type === 'back') {
          icon = x.icon || (x.type === 'back' ? 'mdi:arrow-left' : 'mdi:flash'); color = mcol(x.icon_color); text = '';
        } else { icon = x.icon; text = x.content || ''; }
        const hi = n.querySelector('ha-icon');
        hi.setAttribute('icon', icon || ''); hi.style.display = icon ? '' : 'none'; hi.style.color = color || '';
        n.querySelector('span').textContent = text == null ? '' : String(text);
        n.querySelector('span').style.display = text ? '' : 'none';
      });
    }
  });

  // ---------- conditional, piles, grille ----------
  class Holder extends Base {
    kids() { return this._kids || []; }
    build(cfgs, css) {
      this._kids = cfgs.map(k => H.createCard(k));
      this.shadowRoot.innerHTML = `<style>${BASE_CSS}${css}</style><div class="box"></div>`;
      const box = this.shadowRoot.querySelector('.box');
      this._kids.forEach(k => box.appendChild(k));
    }
    set hass(h) { this._hass = h; this.kids().forEach(k => { k.hass = h; }); this.update(); }
  }
  H.defineCard('conditional', class extends Holder {
    update() {
      const c = this.config, h = this._hass; if (!c) return;
      if (!this._built) { this._built = true; this.build([c.card], '.box{display:contents}'); if (h) this._kids[0].hass = h; }
      if (h) { const ok = H.checkConditions(c.conditions, h); this.style.display = ok ? '' : 'none'; this.toggleAttribute('hidden-card', !ok); }
    }
  });
  H.defineCard('vertical-stack', class extends Holder {
    update() { const c = this.config; if (c && !this._built) { this._built = true; this.build(c.cards || [], `.box{display:flex;flex-direction:column;gap:8px}${c.title ? '' : ''}`); if (this._hass) this.kids().forEach(k => { k.hass = this._hass; }); } }
  });
  H.defineCard('horizontal-stack', class extends Holder {
    update() { const c = this.config; if (c && !this._built) { this._built = true; this.build(c.cards || [], '.box{display:flex;gap:8px}.box>*{flex:1 1 0;min-width:0}'); if (this._hass) this.kids().forEach(k => { k.hass = this._hass; }); } }
  });
  H.defineCard('grid', class extends Holder {
    update() {
      const c = this.config; if (!c || this._built) return; this._built = true;
      const n = c.columns || 2;
      this.build(c.cards || [], `.box{display:grid;grid-template-columns:repeat(${n},minmax(0,1fr));gap:8px}${c.square !== false ? '.box>*{aspect-ratio:1}' : ''}`);
      if (c.title) this.shadowRoot.prepend(Object.assign(document.createElement('div'), { className: 'gt', textContent: c.title }));
      if (this._hass) this.kids().forEach(k => { k.hass = this._hass; });
    }
  });

  // ---------- heading ----------
  H.defineCard('heading', class extends Base {
    update() {
      const c = this.config, h = this._hass; if (!c) return;
      const sub = c.heading_style === 'subtitle';
      this.shadowRoot.innerHTML = `<style>${BASE_CSS}.h{display:flex;align-items:center;gap:8px;padding:${sub ? '4px 4px 0' : '8px 4px 0'};min-height:${sub ? 28 : 40}px;color:${sub ? 'var(--secondary-text-color)' : 'var(--primary-text-color)'};font-size:${sub ? 14 : 16}px;font-weight:${sub ? 500 : 600}}.h ha-icon{--mdc-icon-size:${sub ? 16 : 18}px;color:var(--secondary-text-color)}.b{margin-left:auto;display:flex;gap:10px;font-size:13px;font-weight:500;color:var(--secondary-text-color)}.b span{display:inline-flex;align-items:center;gap:4px}.b ha-icon{--mdc-icon-size:16px}</style>
        <div class="h">${c.icon ? `<ha-icon icon="${esc(c.icon)}"></ha-icon>` : ''}<span>${esc(this.tv('t', c.heading) || '')}</span><div class="b">${(c.badges || c.entities || []).map(b => { const e = typeof b === 'string' ? b : b.entity; const s = h && h.states[e]; return s ? `<span><ha-icon icon="${esc((b.icon) || H.stateIcon(s))}" style="color:${H.stateColor(s, b.color) || ''}"></ha-icon>${esc(H.formatEntityState(s))}</span>` : ''; }).join('')}</div></div>`;
      if (c.tap_action && c.tap_action.action !== 'none') H.bindTap(this.shadowRoot.querySelector('.h'), () => H.runAction(this, c, c.tap_action));
    }
  });

  // ---------- button ----------
  H.defineCard('button', class extends Base {
    update() {
      const c = this.config, h = this._hass; if (!c || !h) return;
      const s = this.st(c.entity);
      const name = c.name ?? (s && s.attributes.friendly_name) ?? '';
      const col = c.entity ? H.stateColor(s, c.color) : null;
      if (!this._built) {
        this._built = true;
        this.shadowRoot.innerHTML = `<style>${BASE_CSS}ha-card{display:flex;flex-direction:column;align-items:center;justify-content:center;gap:6px;padding:12px 8px;cursor:pointer;min-height:90px;text-align:center;-webkit-tap-highlight-color:transparent}ha-icon{--mdc-icon-size:${c.icon_height || '40px'}}.n{font-size:14px;font-weight:500}.s{font-size:12px;color:var(--secondary-text-color)}</style><ha-card><ha-icon></ha-icon><span class="n"></span><span class="s"></span></ha-card>`;
        const def = c.entity && H.canToggle(c.entity) ? { action: 'toggle' } : c.entity ? { action: 'more-info' } : { action: 'none' };
        H.bindTap(this.shadowRoot.querySelector('ha-card'), () => H.runAction(this, c, c.tap_action || def, c.entity), () => c.hold_action && H.runAction(this, c, c.hold_action, c.entity));
      }
      const r = this.shadowRoot, hi = r.querySelector('ha-icon');
      hi.setAttribute('icon', c.icon || (s ? H.stateIcon(s) : 'mdi:gesture-tap-button'));
      hi.style.display = c.show_icon === false ? 'none' : '';
      hi.style.color = H.isActive(s) && col ? col : 'var(--state-icon-color,#8a9ba8)';
      r.querySelector('.n').textContent = c.show_name === false ? '' : name;
      r.querySelector('.s').textContent = c.show_state && s ? H.formatEntityState(s) : '';
    }
  });

  // ---------- markdown ----------
  const md = src => {
    const lines = String(src ?? '').split('\n'); let out = '', list = false;
    const inl = t => t.replace(/\*\*(.+?)\*\*/g, '<b>$1</b>').replace(/(^|[^*])\*(?!\s)(.+?)\*/g, '$1<i>$2</i>').replace(/`(.+?)`/g, '<code>$1</code>').replace(/\[([^\]]+)\]\(([^)]+)\)/g, '<a href="$2">$1</a>');
    for (const raw of lines) {
      const l = raw.trimEnd();
      const li = l.match(/^\s*[-*]\s+(.*)$/);
      if (li) { if (!list) { out += '<ul>'; list = true; } out += `<li>${inl(li[1])}</li>`; continue; }
      if (list) { out += '</ul>'; list = false; }
      const hd = l.match(/^(#{1,6})\s+(.*)$/);
      if (hd) out += `<h${hd[1].length}>${inl(hd[2])}</h${hd[1].length}>`;
      else if (/^(---|\*\*\*)$/.test(l.trim())) out += '<hr>';
      else if (l.trim() === '') out += '<div class="sp"></div>';
      else out += `<p>${inl(l)}</p>`;
    }
    return out + (list ? '</ul>' : '');
  };
  H.defineCard('markdown', class extends Base {
    update() {
      const c = this.config; if (!c) return;
      const txt = this.tv('c', c.content);
      if (!this._built) { this._built = true; this.shadowRoot.innerHTML = `<style>${BASE_CSS}ha-card{padding:16px;font-size:14px;line-height:1.5}${c.text_only ? 'ha-card{background:none;border:0;padding:0 4px}' : ''}h1,h2,h3,h4{margin:.2em 0 .4em;font-weight:600}h1{font-size:22px}h2{font-size:18px}h3{font-size:16px}p{margin:0 0 .3em}ul{margin:.2em 0;padding-left:20px}hr{border:0;border-top:1px solid var(--divider-color,rgba(225,225,225,.12));margin:12px 0}.sp{height:6px}a{color:var(--primary-color)}ha-icon{--mdc-icon-size:18px}table{border-collapse:collapse;width:100%}td,th{padding:4px 6px;text-align:left}</style><style class="cm"></style><ha-card><div class="t"></div></ha-card>`; }
      this.shadowRoot.querySelector('.cm').textContent = this.cardMod();
      this.shadowRoot.querySelector('ha-card').header = c.title || '';
      this.shadowRoot.querySelector('.t').innerHTML = md(txt);
    }
  });

  // ---------- picture-entity (caméras) ----------
  H.defineCard('picture-entity', class extends Base {
    connectedCallback() { super.connectedCallback(); this._tick = setInterval(() => this.refresh(), 10000); }
    disconnectedCallback() { super.disconnectedCallback(); clearInterval(this._tick); }
    refresh() { this._stamp = Date.now(); this.update(); }
    update() {
      const c = this.config, h = this._hass; if (!c || !h) return;
      const s = this.st(c.entity);
      if (!this._built) {
        this._built = true;
        const ar = String(c.aspect_ratio || '16:9').split(/[:x]/).map(Number);
        const pct = ar.length === 2 ? (ar[1] / ar[0]) * 100 : parseFloat(c.aspect_ratio) || 56.25;
        this.shadowRoot.innerHTML = `<style>${BASE_CSS}ha-card{overflow:hidden;cursor:pointer}.w{position:relative;padding-top:${pct}%;background:#111}img{position:absolute;inset:0;width:100%;height:100%;object-fit:cover;opacity:0;transition:opacity .3s}img.ok{opacity:1}.f{position:absolute;left:0;right:0;bottom:0;display:flex;justify-content:space-between;padding:10px 14px;background:rgba(0,0,0,.45);font-size:14px;font-weight:500;color:#fff}</style><style class="cm"></style><ha-card><div class="w"><img alt=""><div class="f"><span class="n"></span><span class="s"></span></div></div></ha-card>`;
        const img = this.shadowRoot.querySelector('img');
        img.onload = () => img.classList.add('ok');
        H.bindTap(this.shadowRoot.querySelector('ha-card'), () => H.runAction(this, c, c.tap_action || { action: 'more-info' }, c.entity));
      }
      this.shadowRoot.querySelector('.cm').textContent = this.cardMod();
      const img = this.shadowRoot.querySelector('img');
      let src = c.image || (s && s.attributes.entity_picture) || '';
      if (src && s && s.entity_id.startsWith('camera.')) src += (src.includes('?') ? '&' : '?') + '_t=' + Math.floor((this._stamp || Date.now()) / 10000);
      if (src && img.getAttribute('src') !== src) img.src = src;
      const f = this.shadowRoot.querySelector('.f');
      f.style.display = c.show_name === false && c.show_state === false ? 'none' : '';
      f.style.justifyContent = c.show_name === false || c.show_state === false ? 'center' : '';
      f.querySelector('.n').textContent = c.show_name === false ? '' : (c.name || (s && s.attributes.friendly_name) || '');
      f.querySelector('.s').textContent = c.show_state === false || !s ? '' : H.formatEntityState(s);
    }
  });

  // ---------- thermostat (cadran circulaire comme la carte HA) ----------
  const ACT = { heating: 'Chauffe', cooling: 'Refroidit', idle: 'Au repos', off: 'Arrêt', drying: 'Déshumidifie', fan: 'Ventile', preheating: 'Préchauffe', defrosting: 'Dégivrage' };
  const MODE_COL = { heat: '#ff8100', cool: '#2b9af9', heat_cool: '#008000', auto: '#008000', dry: '#efbd07', fan_only: '#8a8a8a' };
  const A0 = 135, SPAN = 270, R = 98, CX = 120;
  const pt = (a, r) => [CX + r * Math.cos(a * Math.PI / 180), CX + r * Math.sin(a * Math.PI / 180)];
  const arcD = (a0, a1, r = R) => { if (a1 - a0 < 0.5) a1 = a0 + 0.5; const [x0, y0] = pt(a0, r), [x1, y1] = pt(a1, r); return `M${x0.toFixed(2)} ${y0.toFixed(2)}A${r} ${r} 0 ${a1 - a0 > 180 ? 1 : 0} 1 ${x1.toFixed(2)} ${y1.toFixed(2)}`; };
  H.defineCard('thermostat', class extends Base {
    update() {
      const c = this.config, h = this._hass; if (!c || !h) return;
      const s = this.st(c.entity); if (!s) { this.shadowRoot.innerHTML = '<ha-card style="padding:16px">Thermostat introuvable</ha-card>'; return; }
      const a = s.attributes, step = a.target_temp_step || (a.temperature % 1 ? 0.5 : 0.5), lo = a.min_temp ?? 7, hi = a.max_temp ?? 35;
      const r = this.shadowRoot;
      const ang = v => A0 + SPAN * Math.min(1, Math.max(0, (v - lo) / (hi - lo)));
      if (!this._built) {
        this._built = true;
        const modesFeat = (c.features || []).some(f => f.type === 'climate-hvac-modes');
        r.innerHTML = `<style>${BASE_CSS}ha-card{padding:12px 12px 16px;position:relative}
.n{text-align:center;font-size:16px;font-weight:500;padding:4px 36px 0;line-height:24px}
.mi{position:absolute;top:8px;right:6px;width:36px;height:36px;border:0;background:none;color:var(--secondary-text-color);display:flex;align-items:center;justify-content:center}
.dial{position:relative;width:100%;max-width:300px;margin:4px auto 0;aspect-ratio:1}
.dial>svg{position:absolute;inset:0;width:100%;height:100%;overflow:visible}
.hit{pointer-events:stroke;cursor:pointer;touch-action:none}
.in{position:absolute;inset:0;display:flex;flex-direction:column;align-items:center;justify-content:center;pointer-events:none;padding-bottom:8%}
.act{font-size:16px;font-weight:500;margin-bottom:2px}
.t{display:flex;align-items:flex-start;font-weight:400;line-height:1;font-variant-numeric:tabular-nums}
.t b{font-size:64px;font-weight:400;letter-spacing:-1px}.t span{display:flex;flex-direction:column;justify-content:space-between;height:52px;margin:6px 0 0 2px;font-size:22px}.t span i{font-style:normal;font-size:16px}
.cur{display:flex;align-items:center;gap:4px;font-size:15px;margin-top:6px;color:var(--primary-text-color)}
.ctl{position:absolute;left:0;right:0;bottom:4%;display:flex;justify-content:center;gap:24px}
.ctl button{width:42px;height:42px;border-radius:50%;border:1px solid rgba(255,255,255,.35);background:none;color:var(--primary-text-color);display:flex;align-items:center;justify-content:center}
.m{display:flex;justify-content:center;gap:10px;flex-wrap:wrap;margin-top:10px}.m button{height:36px;border-radius:18px;padding:0 14px;border:0;background:rgba(255,255,255,.08);color:var(--primary-text-color);font:inherit;font-size:13px}.m button.on{background:color-mix(in srgb,var(--c) 30%,transparent);color:var(--c)}</style>
<ha-card><div class="n"></div><button class="mi" aria-label="Plus d'infos">${H.svgIcon('dots-vertical', 22)}</button>
<div class="dial"><svg viewBox="0 0 240 240"><path class="bg" fill="none" stroke-width="22" stroke-linecap="round"/><path class="fill" fill="none" stroke-width="22" stroke-linecap="round"/><path class="hot" fill="none" stroke-width="22" stroke-linecap="round"/><circle class="curdot" r="3.5" fill="#fff"/><circle class="knob" r="9" fill="#fff" stroke-width="4"/><path class="hit" fill="none" stroke="transparent" stroke-width="48"/></svg>
<div class="in"><div class="act"></div><div class="t"></div><div class="cur"></div></div>
<div class="ctl"><button class="dn" aria-label="Moins">${H.svgIcon('minus', 22)}</button><button class="up" aria-label="Plus">${H.svgIcon('plus', 22)}</button></div></div>
${modesFeat ? '<div class="m"></div>' : ''}</ha-card>`;
        r.querySelector('.bg').setAttribute('d', arcD(A0, A0 + SPAN));
        r.querySelector('.hit').setAttribute('d', arcD(A0, A0 + SPAN));
        const send = () => { clearTimeout(this._deb); this._deb = setTimeout(() => { const v = this._target; H.callService('climate', 'set_temperature', { temperature: v }, { entity_id: c.entity }).finally(() => { if (this._target === v) this._target = null; }); }, 900); };
        const setTo = v => { const cur = this.st(c.entity).attributes; const st2 = cur.target_temp_step || 0.5; this._target = Math.min(cur.max_temp ?? 35, Math.max(cur.min_temp ?? 7, Math.round(v / st2) * st2)); this.update(); };
        const bump = d => { const cur = this.st(c.entity); setTo((this._target ?? cur.attributes.temperature ?? 20) + d); H.post('haptic', { style: 'light' }); send(); };
        r.querySelector('.dn').onclick = () => bump(-(this.st(c.entity).attributes.target_temp_step || 0.5));
        r.querySelector('.up').onclick = () => bump(this.st(c.entity).attributes.target_temp_step || 0.5);
        r.querySelector('.mi').onclick = () => this.dispatchEvent(new CustomEvent('hass-more-info', { bubbles: true, composed: true, detail: { entityId: c.entity } }));
        // glisser le long de l'arc
        const svg = r.querySelector('svg'), hit = r.querySelector('.hit');
        const fromEvent = e => {
          const b = svg.getBoundingClientRect(), x = (e.clientX - b.left) / b.width * 240 - CX, y = (e.clientY - b.top) / b.height * 240 - CX;
          let d = Math.atan2(y, x) * 180 / Math.PI; if (d < A0 - 45) d += 360;
          const cur = this.st(c.entity).attributes, l = cur.min_temp ?? 7, u = cur.max_temp ?? 35;
          return l + (u - l) * Math.min(1, Math.max(0, (d - A0) / SPAN));
        };
        hit.addEventListener('pointerdown', e => { this._drag = true; hit.setPointerCapture(e.pointerId); setTo(fromEvent(e)); e.preventDefault(); });
        hit.addEventListener('pointermove', e => { if (this._drag) { const o = this._target; setTo(fromEvent(e)); if (o !== this._target) H.post('haptic', { style: 'selection' }); } });
        const end = () => { if (this._drag) { this._drag = false; send(); } };
        hit.addEventListener('pointerup', end); hit.addEventListener('pointercancel', end);
        hit.addEventListener('touchmove', e => { if (this._drag) e.preventDefault(); }, { passive: false });
      }
      const mode = s.state, off = mode === 'off' || mode === 'unavailable', col = MODE_COL[mode] || '#8a8a8a';
      const tg = this._target ?? a.temperature, cur = a.current_temperature;
      r.querySelector('.n').textContent = c.name || a.friendly_name || c.entity;
      r.querySelector('.bg').setAttribute('stroke', off ? 'rgba(255,255,255,.12)' : `color-mix(in srgb, ${col} 22%, #1c1c1c)`);
      const fill = r.querySelector('.fill'), hot = r.querySelector('.hot'), knob = r.querySelector('.knob'), dot = r.querySelector('.curdot');
      if (tg != null && !off) {
        const at = ang(tg);
        fill.setAttribute('d', arcD(A0, at)); fill.setAttribute('stroke', `color-mix(in srgb, ${col} 45%, #1c1c1c)`); fill.style.display = '';
        const busy = a.hvac_action && a.hvac_action !== 'idle' && a.hvac_action !== 'off' && cur != null;
        if (busy && ((mode === 'heat' && cur < tg) || (mode === 'cool' && cur > tg))) { hot.setAttribute('d', arcD(Math.min(ang(cur), at), Math.max(ang(cur), at))); hot.setAttribute('stroke', col); hot.style.display = ''; } else hot.style.display = 'none';
        const [kx, ky] = pt(at, R); knob.setAttribute('cx', kx); knob.setAttribute('cy', ky); knob.setAttribute('stroke', col); knob.style.display = '';
      } else { fill.style.display = hot.style.display = knob.style.display = 'none'; }
      if (cur != null && !off) { const [dx, dy] = pt(ang(cur), R); dot.setAttribute('cx', dx); dot.setAttribute('cy', dy); dot.style.display = ''; } else dot.style.display = 'none';
      const act = r.querySelector('.act');
      act.textContent = a.hvac_action ? (H.TR[`component.climate.entity_component._.state_attributes.hvac_action.state.${a.hvac_action}`] || ACT[a.hvac_action] || a.hvac_action) : H.formatEntityState(s);
      act.style.color = off ? 'var(--secondary-text-color)' : col;
      const T = r.querySelector('.t');
      if (tg != null && !off) { const f = H.num(tg, 1).split(','); T.innerHTML = `<b>${f[0]}</b><span>°C<i>,${f[1] || 0}</i></span>`; T.style.opacity = ''; }
      else T.innerHTML = `<b style="font-size:44px">${esc(H.formatEntityState(s))}</b>`;
      r.querySelector('.cur').innerHTML = cur != null ? `${H.svgIcon('thermometer', 18)}<span>${H.num(cur, 1)} °C</span>` : '';
      r.querySelector('.cur svg') && (r.querySelector('.cur svg').style.color = off ? '' : col);
      const m = r.querySelector('.m');
      if (m) {
        const modes = a.hvac_modes || [];
        if (m.dataset.k !== modes.join() + s.state) {
          m.dataset.k = modes.join() + s.state;
          m.innerHTML = modes.map(x => `<button data-m="${esc(x)}" class="${x === s.state ? 'on' : ''}" style="--c:${MODE_COL[x] || '#9e9e9e'}">${esc(H.formatEntityState(s, x))}</button>`).join('');
          m.querySelectorAll('button').forEach(b => { b.onclick = () => H.callService('climate', 'set_hvac_mode', { hvac_mode: b.dataset.m }, { entity_id: c.entity }); });
        }
      }
    }
  });

  // ---------- iframe ----------
  H.defineCard('iframe', class extends Base {
    update() {
      const c = this.config; if (!c || this._built) return; this._built = true;
      const ar = c.aspect_ratio ? String(c.aspect_ratio) : '50%';
      const pct = ar.includes('%') ? ar : (() => { const [w, hh] = ar.split(/[:x]/).map(Number); return (hh / w * 100) + '%'; })();
      this.shadowRoot.innerHTML = `<style>${BASE_CSS}.w{position:relative;padding-top:${pct};overflow:hidden;border-radius:12px}iframe{position:absolute;inset:0;width:100%;height:100%;border:0}</style><ha-card><div class="w"><iframe src="${esc(c.url)}" loading="lazy"></iframe></div></ha-card>`;
    }
  });

  // ---------- Graphiques (historique, statistiques) ----------
  const PALETTE = ['#44b9e9', '#ffa600', '#8bc34a', '#e75480', '#a78bfa', '#26c6da', '#ff7043', '#9ccc65'];
  H.chartSVG = (series, { w = 360, h = 160, kind = 'line', unit = '', from, to } = {}) => {
    const pts = series.flatMap(s => s.pts);
    if (!pts.length) return '<div class="empty">Pas de données</div>';
    const x0 = from ?? Math.min(...pts.map(p => p[0])), x1 = to ?? Math.max(...pts.map(p => p[0]));
    let y0 = Math.min(...pts.map(p => p[1])), y1 = Math.max(...pts.map(p => p[1]));
    if (kind === 'bar') y0 = Math.min(0, y0);
    if (y0 === y1) { y0 -= 1; y1 += 1; }
    const pad = (y1 - y0) * 0.08; if (kind !== 'bar') { y0 -= pad; } y1 += pad;
    const L = 34, B = 18, X = t => L + (t - x0) / Math.max(1, x1 - x0) * (w - L - 4), Y = v => (h - B) - (v - y0) / (y1 - y0) * (h - B - 6);
    const ticks = [y0 + (y1 - y0) * 0.1, (y0 + y1) / 2, y1 - (y1 - y0) * 0.1];
    let g = ticks.map(v => `<line x1="${L}" x2="${w - 4}" y1="${Y(v)}" y2="${Y(v)}" stroke="rgba(255,255,255,.08)"/><text x="${L - 4}" y="${Y(v) + 3}" text-anchor="end">${H.num(v, Math.abs(y1 - y0) < 10 ? 1 : 0)}</text>`).join('');
    const span = x1 - x0, fmt = t => { const d = new Date(t); return span > 3 * 86400000 ? d.toLocaleDateString('fr-FR', { day: 'numeric', month: 'short' }) : d.toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit' }); };
    for (let i = 0; i <= 3; i++) { const t = x0 + span * i / 3; g += `<text x="${X(t)}" y="${h - 4}" text-anchor="${i === 0 ? 'start' : i === 3 ? 'end' : 'middle'}">${fmt(t)}</text>`; }
    const n = series.length;
    series.forEach((s, i) => {
      const col = s.color || PALETTE[i % PALETTE.length];
      if (kind === 'bar') {
        const bw = Math.max(2, (w - L - 4) / Math.max(1, s.pts.length) / n * 0.8);
        g += s.pts.map(p => `<rect x="${X(p[0]) + i * bw}" y="${Math.min(Y(p[1]), Y(0))}" width="${bw}" height="${Math.abs(Y(0) - Y(p[1]))}" rx="1.5" fill="${col}"/>`).join('');
      } else {
        const d = s.pts.map((p, k) => (k ? 'L' : 'M') + X(p[0]).toFixed(1) + ' ' + Y(p[1]).toFixed(1)).join('');
        g += `<path d="${d}" fill="none" stroke="${col}" stroke-width="1.8" stroke-linejoin="round"/>`;
        if (n === 1) g += `<path d="${d}L${X(s.pts[s.pts.length - 1][0])} ${h - B}L${X(s.pts[0][0])} ${h - B}Z" fill="${col}" opacity=".12"/>`;
      }
    });
    return `<svg viewBox="0 0 ${w} ${h}" width="100%" preserveAspectRatio="none" style="font-size:9px;fill:var(--secondary-text-color)">${g}</svg>`;
  };
  const legend = series => `<div class="lg">${series.map((s, i) => `<span><i style="background:${s.color || PALETTE[i % PALETTE.length]}"></i>${esc(s.name)}</span>`).join('')}</div>`;
  const GRAPH_CSS = `${BASE_CSS}ha-card{padding:14px 12px 10px}.ti{font-size:16px;font-weight:600;padding:0 4px 8px}.lg{display:flex;flex-wrap:wrap;gap:4px 12px;font-size:12px;color:var(--secondary-text-color);padding:0 4px 6px}.lg i{display:inline-block;width:10px;height:10px;border-radius:3px;margin-right:5px;vertical-align:-1px}.empty{padding:30px;text-align:center;color:var(--secondary-text-color);font-size:13px}.tl{display:flex;flex-direction:column;gap:6px;padding:4px}.tl .r{display:flex;align-items:center;gap:8px;font-size:12px}.tl .bar{flex:1;height:14px;border-radius:4px;overflow:hidden;display:flex;background:rgba(255,255,255,.06)}`;
  H.defineCard('history-graph', class extends Base {
    connectedCallback() { super.connectedCallback(); this.load(); this._tick = setInterval(() => this.load(), 5 * 60000); }
    disconnectedCallback() { super.disconnectedCallback(); clearInterval(this._tick); }
    ents() { return (this.config.entities || []).map(e => typeof e === 'string' ? { entity: e } : e); }
    async load() {
      const c = this.config; if (!c) return;
      const hrs = c.hours_to_show || 24, end = new Date(), start = new Date(end - hrs * 3600000);
      try {
        const r = await H.conn.call({ type: 'history/history_during_period', start_time: start.toISOString(), end_time: end.toISOString(), entity_ids: this.ents().map(e => e.entity), minimal_response: true, no_attributes: true, significant_changes_only: false });
        this._data = r; this._range = [start.getTime(), end.getTime()]; this.draw();
      } catch (e) { this._err = e.message; this.draw(); }
    }
    update() { if (!this._built && this.config) { this._built = true; this.shadowRoot.innerHTML = `<style>${GRAPH_CSS}</style><ha-card><div class="ti"></div><div class="g"><div class="empty">Chargement…</div></div></ha-card>`; this.shadowRoot.querySelector('.ti').textContent = this.config.title || ''; } }
    draw() {
      const g = this.shadowRoot.querySelector('.g'); if (!g) return;
      if (this._err) { g.innerHTML = `<div class="empty">${esc(this._err)}</div>`; return; }
      const d = this._data || {}, [from, to] = this._range;
      const num = [], bin = [];
      this.ents().forEach(e => {
        const rows = d[e.entity] || []; if (!rows.length) return;
        const vals = rows.map(r => [Math.round((r.lu || r.lc) * 1000) || Date.parse(r.last_changed), r.s ?? r.state]);
        const s = H.states[e.entity];
        const name = e.name || (s && s.attributes.friendly_name) || e.entity;
        if (vals.some(v => Number.isFinite(parseFloat(v[1])))) num.push({ name, pts: vals.filter(v => Number.isFinite(parseFloat(v[1]))).map(v => [v[0], parseFloat(v[1])]) });
        else bin.push({ name, vals });
      });
      let html = '';
      if (num.length) html += legend(num) + H.chartSVG(num, { from, to });
      if (bin.length) html += '<div class="tl">' + bin.map(b => {
        const segs = b.vals.map((v, i) => { const t0 = Math.max(v[0], from), t1 = i + 1 < b.vals.length ? b.vals[i + 1][0] : to; return `<span style="flex:${Math.max(0, t1 - t0)};background:${H.isActive({ state: v[1] }) ? '#ffc107' : 'transparent'}" title="${esc(v[1])}"></span>`; }).join('');
        return `<div class="r"><span style="width:90px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap">${esc(b.name)}</span><div class="bar">${segs}</div></div>`;
      }).join('') + '</div>';
      g.innerHTML = html || '<div class="empty">Pas de données</div>';
    }
  });
  H.defineCard('statistics-graph', class extends Base {
    connectedCallback() { super.connectedCallback(); this.load(); this._tick = setInterval(() => this.load(), 15 * 60000); }
    disconnectedCallback() { super.disconnectedCallback(); clearInterval(this._tick); }
    ents() { return (this.config.entities || []).map(e => typeof e === 'string' ? { entity: e } : e); }
    async load() {
      const c = this.config; if (!c) return;
      const days = c.days_to_show || 30, end = new Date(), start = new Date(end - days * 86400000);
      const types = c.stat_types ? [].concat(c.stat_types) : ['mean', 'min', 'max', 'sum', 'state', 'change'];
      try {
        const r = await H.conn.call({ type: 'recorder/statistics_during_period', start_time: start.toISOString(), end_time: end.toISOString(), statistic_ids: this.ents().map(e => e.entity), period: c.period || 'hour', types, units: c.unit ? undefined : undefined });
        this._data = r; this._types = types; this.draw();
      } catch (e) { this._err = e.message; this.draw(); }
    }
    update() { if (!this._built && this.config) { this._built = true; this.shadowRoot.innerHTML = `<style>${GRAPH_CSS}</style><ha-card><div class="ti"></div><div class="g"><div class="empty">Chargement…</div></div></ha-card>`; this.shadowRoot.querySelector('.ti').textContent = this.config.title || ''; } }
    draw() {
      const g = this.shadowRoot.querySelector('.g'); if (!g) return;
      if (this._err) { g.innerHTML = `<div class="empty">${esc(this._err)}</div>`; return; }
      const c = this.config, d = this._data || {};
      const kind = c.chart_type === 'bar' ? 'bar' : 'line';
      const series = [];
      this.ents().forEach(e => {
        const rows = d[e.entity] || []; if (!rows.length) return;
        const s = H.states[e.entity], name = e.name || (s && s.attributes.friendly_name) || e.entity;
        const pick = ['change', 'mean', 'state', 'sum', 'max', 'min'].find(t => this._types.includes(t) && rows[0][t] != null);
        if (!pick) return;
        series.push({ name, pts: rows.map(r => [typeof r.start === 'number' ? r.start : Date.parse(r.start), Number(r[pick])]).filter(p => Number.isFinite(p[1])) });
      });
      g.innerHTML = series.length ? legend(series) + H.chartSVG(series, { kind }) : '<div class="empty">Pas de données</div>';
    }
  });

  // popup-card (browser_mod) : remplace la fiche d'une entité ; enregistrée par la vue, pas affichée
  H.popups = {};
  H.defineCard('custom:popup-card', class extends HTMLElement { setConfig(c) { this.config = c; if (c.entity) H.popups[c.entity] = c; this.style.display = 'none'; } set hass(h) {} });

  // entities (liste simple)
  H.defineCard('entities', class extends Base {
    update() {
      const c = this.config, h = this._hass; if (!c || !h) return;
      const rows = (c.entities || []).map(e => typeof e === 'string' ? { entity: e } : e);
      this.shadowRoot.innerHTML = `<style>${BASE_CSS}ha-card{padding:8px 0}.r{display:flex;align-items:center;gap:14px;padding:8px 16px;cursor:pointer}.r ha-icon{color:var(--state-icon-color,#8a9ba8)}.n{flex:1;font-size:14px}.v{font-size:14px;color:var(--secondary-text-color)}</style><ha-card>${rows.map((r, i) => { const s = h.states[r.entity]; return `<div class="r" data-i="${i}"><ha-icon icon="${esc(r.icon || H.stateIcon(s))}" style="color:${H.isActive(s) ? H.stateColor(s) || '' : ''}"></ha-icon><span class="n">${esc(r.name || (s && s.attributes.friendly_name) || r.entity)}</span><span class="v">${esc(s ? H.formatEntityState(s) : '—')}</span></div>`; }).join('')}</ha-card>`;
      this.shadowRoot.querySelector('ha-card').header = c.title || '';
      this.shadowRoot.querySelectorAll('.r').forEach(n => H.bindTap(n, () => H.moreInfo(rows[n.dataset.i].entity, this)));
    }
  });
})();
