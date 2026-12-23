// Relais BLE vers l'app iPhone "Kona Relay" — NimBLE-Arduino 2.x (h2zero)
// v6 (ws-2.9) : sécurité. Un nouveau téléphone ne peut s'associer que pendant une fenêtre ouverte exprès (bouton HA
//               « Associer un téléphone », voiture au WiFi maison, ou depuis l'app d'un téléphone déjà associé) :
//               5 min, 5 essais au plus. Hors fenêtre, le code donné à la pile BLE est tiré au hasard à chaque essai.
//               Données envoyées seulement à un téléphone associé, accusés pris de lui seul ; association sans code refusée ;
//               un inconnu connecté est coupé au bout d'1 min et ne bloque plus la connexion de l'iPhone.
// v5 (ws-2.5) : files d'attente (4 messages) pour les commandes et les accusés : une commande arrivée pendant qu'une
//               autre attend n'est plus perdue ; seule la déconnexion de l'iPhone abonné coupe l'envoi des données
// v4 : caractéristique OTA (firmware envoyé par l'iPhone, écriture chiffrée)
// v3 : accusés de réception de la synchro des trajets (caractéristique ACK)
// v2 : caractéristique de commande (écriture chiffrée, appairage par code à 6 chiffres)
// Le JSON est envoyé en morceaux (taille selon le MTU) et se termine par un saut de ligne.
#pragma once
#include <NimBLEDevice.h>
#include <esp_task_wdt.h>
#include <esp_random.h>
#include <nvs.h>

#define KR_SVC  "6E4B0001-9A3C-4F2B-8C11-4B4F4E415343"
#define KR_DATA "6E4B0002-9A3C-4F2B-8C11-4B4F4E415343"
#define KR_CMD  "6E4B0003-9A3C-4F2B-8C11-4B4F4E415343"
#define KR_ACK  "6E4B0004-9A3C-4F2B-8C11-4B4F4E415343"
#define KR_OTA  "6E4B0005-9A3C-4F2B-8C11-4B4F4E415343"
#ifndef KR_PASSKEY
#error "KR_PASSKEY absent : code d'association a 6 chiffres (secrets.h)"
#endif

namespace kr {
static NimBLEServer* srv = nullptr;
static NimBLECharacteristic* data = nullptr;
static volatile bool active = false, ready = false;       // ready : téléphone associé (lien authentifié) ET abonné
static volatile uint16_t conn = 0xFFFF;                   // ce téléphone
static volatile int bonds = -1;                           // téléphones associés en mémoire (-1 = pas encore lu)
static const uint8_t NQ = 4;                              // files : écrites par la tâche NimBLE, lues par loop()
static char pend[NQ][256];
static volatile uint8_t pendW = 0, pendR = 0;
static char ackBuf[NQ][32];
static volatile uint8_t ackW = 0, ackR = 0;
static void (*otaSink)(const uint8_t*, size_t) = nullptr;   // fourni par le .ino

// ---- fenêtre d'association ----
static const uint32_t FENETRE = 300000;                   // ms
static const uint8_t ESSAIS_MAX = 5;
static volatile bool fenetre = false;
static volatile uint32_t fenetreDeb = 0;
static volatile uint8_t essais = 0;
static volatile bool codeDonne = false, nouveau = false;  // nouveau : un téléphone vient de s'associer (lu par loop)
static volatile uint32_t associeMs = 0;                   // dernière association réussie

inline bool appairage() { return fenetre && millis() - fenetreDeb < FENETRE && essais < ESSAIS_MAX; }
inline bool fenetreEnCours() { return fenetre && millis() - fenetreDeb < FENETRE; }   // le dernier essai peut encore aboutir
inline bool resterActif() { return fenetreEnCours() || (associeMs && millis() - associeMs < 30000); }   // BLE au WiFi maison
inline void appairer() { essais = 0; codeDonne = false; fenetreDeb = millis(); fenetre = true; }

// ---- liens ouverts (3 au plus) ----
// Selon la vitesse du téléphone, NimBLE annonce le chiffrement et l'abonnement AVANT la connexion : chaque événement peut
// donc créer le lien (prendre), et onConnect ne remet rien à zéro.
struct Lien {
  volatile uint16_t h = 0xFFFF;
  volatile bool auth = false, sub = false, avis = false, oublier = false, demande = false, ancien = false;
  volatile uint32_t t0 = 0;
  NimBLEAddress adr;                                      // identité, pour effacer une association refusée
  int64_t heure = 0; uint32_t heureRecu = 0;              // "time:" arrivé avant le chiffrement
};
static Lien liens[CONFIG_BT_NIMBLE_MAX_CONNECTIONS];
static Lien* lien(uint16_t h) { for (Lien& l : liens) if (l.h == h) return &l; return nullptr; }

template <size_t N>
static void qPush(char (&q)[NQ][N], volatile uint8_t& w, volatile uint8_t& r, const uint8_t* d, size_t len) {
  uint8_t i = w, nx = (i + 1) % NQ;
  if (nx == r) return;                                    // file pleine : message ignoré
  size_t n = len < N - 1 ? len : N - 1;
  memcpy(q[i], d, n); q[i][n] = 0;
  __sync_synchronize();
  w = nx;
}
template <size_t N>
static bool qTake(char (&q)[NQ][N], volatile uint8_t& w, volatile uint8_t& r, String& out) {
  uint8_t i = r;
  if (i == w) return false;
  __sync_synchronize();
  out = String(q[i]);
  __sync_synchronize();
  r = (i + 1) % NQ;
  return true;
}

static bool connu(const NimBLEAddress& a) {               // déjà associé ? (valeur seule : le type varie selon la résolution)
  for (int k = 0, n = NimBLEDevice::getNumBonds(); k < n; k++) {
    NimBLEAddress b = NimBLEDevice::getBondedAddress(k);
    if (memcmp(b.getVal(), a.getVal(), 6) == 0) return true;
  }
  return false;
}
static void servir(uint16_t h) {                          // ce téléphone reçoit les données
  conn = h; ready = true;
}
static void oublierAssociation(const NimBLEAddress& a) {  // refusé par NimBLE (EBUSY) tant que l'annonce est active
  NimBLEDevice::stopAdvertising();
  NimBLEDevice::deleteBond(a);
}
static Lien* prendre(NimBLEConnInfo& i) {
  Lien* l = lien(i.getConnHandle());
  if (l) return l;
  l = lien(0xFFFF);
  if (!l) return nullptr;
  l->auth = false; l->sub = false; l->avis = false; l->oublier = false; l->demande = false;
  l->heure = 0; l->t0 = millis(); l->adr = i.getIdAddress(); l->ancien = connu(l->adr);
  l->h = i.getConnHandle();
  return l;
}
static void authentifier(Lien* l) {                       // lien chiffré, associé avec le code
  l->auth = true;
  if (l->heure) {
    char t[32]; int n = snprintf(t, sizeof(t), "time:%lld", (long long)(l->heure + (millis() - l->heureRecu)));
    qPush(ackBuf, ackW, ackR, (const uint8_t*)t, n);
    l->heure = 0;
  }
  if (l->sub) servir(l->h);
}
static bool visible() { return !ready || appairage(); }   // annonce : tant qu'aucun téléphone n'est servi, ou pendant l'association

class SCb : public NimBLEServerCallbacks {
  void onConnect(NimBLEServer*, NimBLEConnInfo& i) override {
    Lien* l = prendre(i);
    if (!l) { srv->disconnect(i.getConnHandle()); return; }
    // téléphone connu : chiffrement tout de suite ; inconnu : demande de code seulement si la fenêtre est ouverte
    if (i.isEncrypted() && i.isAuthenticated()) { if (!l->auth) authentifier(l); return finConnexion(); }
    // ws-2.10 : numéro de connexion repris d'un téléphone parti sans onDisconnect -> le lien prend l'identité du nouveau
    NimBLEAddress id = i.getIdAddress();
    if (l->oublier && memcmp(l->adr.getVal(), id.getVal(), 6) != 0) { oublierAssociation(l->adr); l->oublier = false; }
    l->auth = false; l->adr = id; l->ancien = connu(id);
    if (l->ancien || appairage()) { l->demande = true; NimBLEDevice::startSecurity(i.getConnHandle()); }
    finConnexion();
  }
  static void finConnexion() {                            // un inconnu connecté ne doit pas masquer l'ESP32 à l'iPhone
    if (visible() && lien(0xFFFF)) NimBLEDevice::startAdvertising();
  }
  void onDisconnect(NimBLEServer*, NimBLEConnInfo& i, int) override {
    Lien* l = lien(i.getConnHandle());
    if (l) {
      if (l->oublier) oublierAssociation(l->adr);
      l->h = 0xFFFF; l->auth = false; l->sub = false; l->oublier = false;
    }
    if (i.getConnHandle() == conn) {
      ready = false; conn = 0xFFFF;
      for (Lien& o : liens) if (o.h != 0xFFFF && o.auth && o.sub) { servir(o.h); break; }
    }
    if (active) { bonds = NimBLEDevice::getNumBonds(); if (visible()) NimBLEDevice::startAdvertising(); }
  }
  uint32_t onPassKeyDisplay() override {
    if (!appairage()) return esp_random() % 1000000;      // hors fenêtre : code au hasard, jamais le vrai
    essais = essais + 1; codeDonne = true;
    // iPhone qui avait « oublié » l'ESP32 : NimBLE vient d'effacer l'ancienne association, c'est un nouveau téléphone
    for (Lien& l : liens) if (l.h != 0xFFFF && !l.auth) l.ancien = connu(l.adr);
    return KR_PASSKEY;
  }
  void onAuthenticationComplete(NimBLEConnInfo& i) override {
    Lien* l = prendre(i);
    if (!l) { srv->disconnect(i.getConnHandle()); return; }
    if (i.isEncrypted() && i.isAuthenticated()) {
      if (codeDonne && !l->ancien) { codeDonne = false; fenetre = false; associeMs = millis() | 1; nouveau = true; }   // associé : la fenêtre se referme
      bonds = NimBLEDevice::getNumBonds();
      authentifier(l);
      return;
    }
    if (i.isEncrypted()) { l->adr = i.getIdAddress(); l->oublier = true; }   // associé sans code : refusé et effacé
    codeDonne = false;
    srv->disconnect(i.getConnHandle());
  }
};
class WCb : public NimBLECharacteristicCallbacks {        // commande reçue (lien chiffré et authentifié)
  void onWrite(NimBLECharacteristic* ch, NimBLEConnInfo& i) override {
    if (!i.isAuthenticated()) return;
    NimBLEAttValue v = ch->getValue();
    qPush(pend, pendW, pendR, v.data(), v.size());
  }
};
class ACb : public NimBLECharacteristicCallbacks {        // accusé de l'app après envoi réussi à Home Assistant
  void onWrite(NimBLECharacteristic* ch, NimBLEConnInfo& i) override {
    NimBLEAttValue v = ch->getValue();
    if (i.isAuthenticated()) { qPush(ackBuf, ackW, ackR, v.data(), v.size()); return; }
    // l'app envoie l'heure dès la connexion, souvent avant le chiffrement : gardée jusqu'à ce que le téléphone soit reconnu
    if (v.size() < 10 || v.size() > 24 || memcmp(v.data(), "time:", 5) != 0) return;
    char t[32]; memcpy(t, v.data(), v.size()); t[v.size()] = 0;
    Lien* l = prendre(i);
    if (l) { l->heure = atoll(t + 5); l->heureRecu = millis(); }
  }
};
class OCb : public NimBLECharacteristicCallbacks {        // morceaux du firmware
  void onWrite(NimBLECharacteristic* ch, NimBLEConnInfo& i) override {
    if (!otaSink || !i.isAuthenticated()) return;
    NimBLEAttValue v = ch->getValue();
    otaSink(v.data(), v.size());
  }
};
class CCb : public NimBLECharacteristicCallbacks {
  void onSubscribe(NimBLECharacteristic*, NimBLEConnInfo& i, uint16_t v) override {
    Lien* l = (v & 1) ? prendre(i) : lien(i.getConnHandle());
    if (!l) return;
    l->sub = v & 1;
    if (!l->sub) { if (l->h == conn) ready = false; return; }
    if (i.isEncrypted() && i.isAuthenticated()) authentifier(l);   // l'état du lien fait foi, pas l->auth
  }
};

inline void reset() {
  pendW = 0; pendR = 0; ackW = 0; ackR = 0; conn = 0xFFFF; ready = false; codeDonne = false;
  for (Lien& l : liens) l = Lien();
}

// Nombre de téléphones associés, lu dans la flash sans démarrer le Bluetooth (publié au WiFi maison)
inline void bondsLire() {
  int n = 0;
  nvs_iterator_t it = nullptr;
  esp_err_t e = nvs_entry_find("nvs", "nimble_bond", NVS_TYPE_ANY, &it);
  while (e == ESP_OK && it) {
    nvs_entry_info_t inf;
    nvs_entry_info(it, &inf);
    if (strncmp(inf.key, "peer_sec", 8) == 0) n++;
    e = nvs_entry_next(&it);
  }
  nvs_release_iterator(it);
  bonds = n;
}

inline void begin() {
  if (active) return;
  reset();
  NimBLEDevice::init("KonaRelay");
  NimBLEDevice::setMTU(247);
  NimBLEDevice::setSecurityAuth(true, true, true);         // appairage, MITM, Secure Connections
  NimBLEDevice::setSecurityIOCap(BLE_HS_IO_DISPLAY_ONLY);  // l'iPhone demande le code à 6 chiffres
  bonds = NimBLEDevice::getNumBonds();
  srv = NimBLEDevice::createServer();
  srv->setCallbacks(new SCb());
  srv->advertiseOnDisconnect(false);                       // géré dans onDisconnect
  NimBLEService* svc = srv->createService(KR_SVC);
  data = svc->createCharacteristic(KR_DATA, NIMBLE_PROPERTY::NOTIFY);   // envoyé au seul téléphone associé (send)
  data->setCallbacks(new CCb());
  NimBLECharacteristic* cmd = svc->createCharacteristic(KR_CMD,
      NIMBLE_PROPERTY::WRITE | NIMBLE_PROPERTY::WRITE_ENC | NIMBLE_PROPERTY::WRITE_AUTHEN);
  cmd->setCallbacks(new WCb());
  NimBLECharacteristic* ack = svc->createCharacteristic(KR_ACK,
      NIMBLE_PROPERTY::WRITE | NIMBLE_PROPERTY::WRITE_NR);  // pas de WRITE_ENC : l'heure serait perdue ; filtré dans ACb
  ack->setCallbacks(new ACb());
  NimBLECharacteristic* ota = svc->createCharacteristic(KR_OTA,
      NIMBLE_PROPERTY::WRITE | NIMBLE_PROPERTY::WRITE_NR | NIMBLE_PROPERTY::WRITE_ENC | NIMBLE_PROPERTY::WRITE_AUTHEN);
  ota->setCallbacks(new OCb());
  svc->start();
  NimBLEAdvertising* adv = NimBLEDevice::getAdvertising();
  adv->addServiceUUID(KR_SVC);
  adv->start();
  active = true;
}

inline void end() {
  if (!active) return;
  active = false;
  NimBLEDevice::deinit(true);
  srv = nullptr; data = nullptr;
  reset();                                                 // pas de commande périmée au prochain démarrage du BLE
}

// À appeler dans loop() : prévient un téléphone non associé, puis le coupe
inline void tick() {
  if (fenetre && millis() - fenetreDeb >= FENETRE) fenetre = false;
  if (!active || !srv || !data) return;
  static uint32_t vu = 0;
  if (millis() - vu > 1000) {                              // annonce remise en accord avec l'état (fenêtre ouverte ou refermée)
    vu = millis();
    bool on = NimBLEDevice::getAdvertising()->isAdvertising();
    if (visible() && !on && lien(0xFFFF)) NimBLEDevice::startAdvertising();
    else if (!visible() && on) NimBLEDevice::stopAdvertising();
  }
  for (Lien& l : liens) {
    uint16_t h = l.h;
    if (h == 0xFFFF) continue;
    uint32_t age = millis() - l.t0;
    ble_gap_conn_desc d;
    if (age > 3000 && ble_gap_conn_find(h, &d) != 0) {     // coupé avant que NimBLE n'annonce la connexion : pas d'onDisconnect
      if (l.oublier) oublierAssociation(l.adr);
      if (h == conn) { ready = false; conn = 0xFFFF; }
      l.auth = false; l.sub = false; l.oublier = false; l.h = 0xFFFF;
      continue;
    }
    if (l.auth) continue;
    if (!l.demande && appairage()) { l.demande = true; NimBLEDevice::startSecurity(h); }   // fenêtre ouverte après sa connexion
    if (l.sub && !l.avis && age > 4000 && !fenetreEnCours()) {
      l.avis = true;
      static const char m[] = "{\"ack\":\"assoc\",\"ok\":false}\n";   // rien de confidentiel
      size_t len = sizeof(m) - 1;
      for (size_t o = 0; o < len; o += 20) { data->notify((const uint8_t*)m + o, min<size_t>(20, len - o), h); delay(5); }
    }
    if (age > (fenetreEnCours() ? 120000UL : 60000UL)) { l.t0 = millis(); srv->disconnect(h); }
  }
}

// Commande en attente reçue de l'iPhone (texte), à traiter dans loop()
inline bool take(String& out) { return qTake(pend, pendW, pendR, out); }

inline bool takeAck(String& out) { return qTake(ackBuf, ackW, ackR, out); }

// Envoie un JSON complet au téléphone associé, découpé selon le MTU négocié. Renvoie false s'il n'y en a pas.
inline bool send(const String& j) {
  if (!active || !ready || !data) return false;
  uint16_t h = conn;
  if (h == 0xFFFF) return false;
  uint16_t mtu = srv->getPeerMTU(h);
  size_t room = (mtu > 26 ? mtu : 23) - 3;                 // 3 octets d'en-tête ATT
  if (room > 244) room = 244;
  String m = j + "\n";
  const uint8_t* p = (const uint8_t*)m.c_str();
  size_t len = m.length(), off = 0;
  while (off < len && ready && conn == h) {
    size_t n = min(room, len - off);
    bool ok = false;
    for (int t = 0; t < 20 && ready && conn == h && !ok; t++) { ok = data->notify(p + off, n, h); if (!ok) delay(20); }
    if (!ok) return false;
    off += n;
    delay(12);
    esp_task_wdt_reset();
  }
  return off >= len;
}
}  // namespace kr
