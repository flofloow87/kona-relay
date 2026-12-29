#!/usr/bin/env python3
"""Ouvre chaque écran de l'app sur un simulateur et vérifie qu'elle ne se ferme pas.
   ouvrir.py <KonaRelay.app> <version d'iOS> <dossier de sortie> [écrans…]
   Lit les rapports de plantage de macOS : exception, message et pile du fil fautif."""
import glob, json, os, subprocess, sys, time

ECRANS = ["12v", "trajet", "soh", "pneus", "temperature", "bilans", "vitesse", "bornes", "recharge", "maison", "encours", "sante", "widget"]
app, ios, sortie = sys.argv[1:4]
ecrans = sys.argv[4:] or ECRANS
os.makedirs(sortie, exist_ok=True)
RAPPORTS = os.path.expanduser("~/Library/Logs/DiagnosticReports")

def simctl(*a, **k):
    return subprocess.run(["xcrun", "simctl", *a], capture_output=True, text=True, timeout=k.pop("timeout", 300), **k)

def appareil():
    d = json.loads(simctl("list", "devices", "available", "-j").stdout)["devices"]
    for cle in sorted(d, reverse=True):
        if ("iOS-" + ios.replace(".", "-")) in cle:
            l = [x for x in d[cle] if x["name"].startswith("iPhone") and x["name"] != "iPhone Duo"]
            if l: return cle.rsplit(".", 1)[-1], l[0]
    sys.exit(f"pas d'iPhone sous iOS {ios} : {list(d)}")

def resume(f):
    """Partie utile d'un rapport .ips : une ligne JSON d'en-tête, puis le rapport en JSON"""
    r = json.loads(open(f).read().split("\n", 1)[1])
    l = ["exception : " + json.dumps(r.get("exception", {})), "fin : " + json.dumps(r.get("termination", {})), "messages : " + json.dumps(r.get("asi", {}), ensure_ascii=False)]
    if "lastExceptionBacktrace" in r: l.append("exception Objective-C présente")
    im = r.get("usedImages", [])
    for t in r.get("threads", []):
        if t.get("triggered"):
            l.append(f"fil fautif : {t.get('queue') or t.get('name')}")
            for x in t["frames"][:45]:
                nom = im[x["imageIndex"]].get("name", "?") if x.get("imageIndex", -1) < len(im) else "?"
                l.append(f"   {nom:24} {x.get('symbol', hex(x.get('imageOffset', 0)))[:230]}" + (f"  {x['sourceFile']}:{x.get('sourceLine')}" if x.get("sourceFile") else ""))
    return "\n".join(l)

systeme, tel = appareil()
print(f"{systeme}, {tel['name']}", flush=True)
simctl("boot", tel["udid"]); simctl("bootstatus", tel["udid"], "-b", timeout=600)
i = simctl("install", tel["udid"], app)
if i.returncode: sys.exit("installation : " + i.stderr)
fermes = []
for e in ecrans:
    avant = set(glob.glob(RAPPORTS + "/*.ips"))
    err = os.path.abspath(f"{sortie}/{e}.txt")
    r = simctl("launch", "--terminate-running-process", f"--stderr={err}", tel["udid"], "fr.flo.konarelay", "-essai", e, "-AppleLanguages", "(fr)", "-AppleLocale", "fr_FR")
    pid = r.stdout.strip().rsplit(" ", 1)[-1]
    if not pid.isdigit(): print(f"ÉCHEC   {e} : lancement impossible {r.stderr[:300]}"); fermes.append(e); continue
    vivant = True
    for _ in range(10):                                  # le premier affichage peut prendre plusieurs secondes
        time.sleep(1)
        vivant = subprocess.run(["ps", "-p", pid], capture_output=True).returncode == 0
        if not vivant: break
    simctl("io", tel["udid"], "screenshot", f"{sortie}/{e}.png")
    print(("ouvert " if vivant else "FERMÉE ") + e, flush=True)
    if vivant: continue
    fermes.append(e)
    for _ in range(15):                                  # macOS écrit le rapport après coup
        neufs = [f for f in set(glob.glob(RAPPORTS + "/*.ips")) - avant if "KonaRelay" in f]
        if neufs: break
        time.sleep(1)
    for f in neufs:
        t = resume(f); open(f"{sortie}/{e}-plantage.txt", "w").write(t); print(t, flush=True)
    if os.path.exists(err): print(open(err, errors="replace").read()[-1500:], flush=True)
print("écrans qui se ferment :", ", ".join(fermes) or "aucun")
sys.exit(1 if fermes else 0)
