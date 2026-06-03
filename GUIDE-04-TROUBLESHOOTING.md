# Guide 04 — Troubleshooting général Wazuh agent sur AIX 7.2

> Catalogue complet des erreurs rencontrées, classées par phase et symptôme.

## Sommaire

1. [Phase build — Préparation environnement](#1-phase-build--préparation-environnement)
2. [Phase build — Toolchain](#2-phase-build--toolchain)
3. [Phase build — make deps](#3-phase-build--make-deps)
4. [Phase build — Compilation](#4-phase-build--compilation)
5. [Phase install — install.sh](#5-phase-install--installsh)
6. [Phase runtime — Démarrage agent](#6-phase-runtime--démarrage-agent)
7. [Phase runtime — Fonctionnement agent](#7-phase-runtime--fonctionnement-agent)
8. [Diagnostic général](#8-diagnostic-général)

---

## 1. Phase build — Préparation environnement

### 1.1 `chfs: 0506-916 Cannot increase the size of the filesystem`

**Symptôme :**
```
chfs -a size=+1G /tmp
chfs: 0506-916 The new size of the FS exceeds available PPs in VG.
```

**Diagnostic :**
```sh
lsvg rootvg | grep FREE
# FREE PPs:       13 (416 megabytes)
```

**Cause :** Pas assez d'espace libre dans le VG.

**Solutions :**
1. **Réduire d'autres FS** (ex: rep00 si non utilisé) :
   ```sh
   umount /usr/sys/inst.images
   chfs -a size=-2G /usr/sys/inst.images   # Réduire de 2 GB
   ```
2. **Ajouter un disque au VG** (depuis PowerVS UI) puis `extendvg rootvg hdiskN`
3. **Rééquilibrer en supprimant un LV temporaire** (ex: si tu avais créé /wazuh trop grand)

### 1.2 `mklv: 0516-822 Unable to satisfy logical partition requirements`

**Symptôme :** mklv échoue.

**Cause :** Plus de PPs disponibles dans le VG.

**Fix :** Comme 1.1.

### 1.3 Le mount d'un FS auto au boot ne fonctionne pas

**Symptôme :** Après reboot, `/wazuh` ou `/tools` n'est pas monté.

**Diagnostic :**
```sh
lsfs /wazuh
# Mount Point: /wazuh
# Auto Mount: false   ← problème
```

**Fix :**
```sh
chfs -A yes /wazuh    # active auto-mount
chfs -A yes /tools
```

---

## 2. Phase build — Toolchain

### 2.1 `Please make sure /tmp has around 1024MB of free space`

**Symptôme :** `dnf_aixtoolbox.sh` refuse de continuer.

**Cause :** /tmp < 1 GiB.

**Fix :**
```sh
chfs -a size=+1G /tmp
df -g /tmp
```

### 2.2 `Total free space required for /opt filesystem to install rpms from dnf_bundle is around 1024MB`

**Cause :** /opt < 1 GiB libre.

**Fix :**
```sh
chfs -a size=+1G /opt
df -g /opt
```

### 2.3 `Please install openssl 3.0.15 and higher version`

**Cause :** OpenSSL natif AIX trop ancien (souvent 1.x).

**Diagnostic :**
```sh
openssl version
lslpp -l | grep -i openssl
```

**Fix :** télécharger filesets IBM AIX Web Download (gratuit avec compte IBM) :
- URL : https://www.ibm.com/marketing/iwm/platform/mrs/assets?source=aixbp
- Package : `openssl.base 3.0.15.x` ou plus récent
- Install : `installp -a -X -d /chemin/vers/openssl.base.fileset all`

### 2.4 dnf bootstrap : `error: Failed dependencies: python3.12 = 3.12.11-0`

**Symptôme :**
```
error: Failed dependencies:
    python3.12 = 3.12.11-0 is needed by python3-3.12.11-0.ppc
```

**Cause :** Mix de RPMs déjà installés (anciens) et nouveaux.

**Fix :** dnf est probablement déjà installé. Vérifier :
```sh
ls /opt/freeware/bin/dnf
/opt/freeware/bin/dnf --version
```

Si dnf fonctionne, ignorer le warning du bootstrap et continuer.

### 2.5 `Failed writing received data to disk` pendant dnf install

**Symptôme :**
```
[FAILED] gcc13-cpp-13.3.0-1.aix7.2.ppc.rpm: Curl error (23): Failed writing received data to disk/application
```

**Cause :** /var rempli par le cache dnf default.

**Fix :** rediriger cache :
```sh
mkdir -p /wazuh/dnfcache
dnf --setopt=cachedir=/wazuh/dnfcache clean all
dnf --setopt=cachedir=/wazuh/dnfcache install -y <packages>
```

Ou étendre /var :
```sh
chfs -a size=+1G /var
```

### 2.6 `which gcc` retourne "not found" malgré dnf install

**Cause :** gcc est dans /opt/freeware/bin mais ce path n'est pas dans PATH.

**Fix :**
```sh
export PATH=/opt/freeware/bin:$PATH

# Pour permanent (root) :
echo 'export PATH=/opt/freeware/bin:$PATH' >> ~/.profile
echo 'export PATH=/opt/freeware/bin:$PATH' >> /etc/environment
```

---

## 3. Phase build — make deps

### 3.1 `find: cannot execute :: No such file or directory`

**Symptôme :** Apparaît à la fin de `make deps`, après le download de toutes les libs.

**Cause :** AIX `find` ne supporte pas `-exec ... {} +` (GNU extension). Le Makefile l'utilise pour
vérifier si `shared_modules/http-request` est vide.

**Conséquence :** Le téléchargement de `shared_modules/http-request` est skippé !

**Fix immédiat :**
```sh
cd /wazuh/wazuh-src/src
rm -rf shared_modules/http-request
mkdir -p shared_modules/http-request

curl -fsSL -o /tmp/http-request.tar.gz \
  https://github.com/wazuh/wazuh-http-request/tarball/cd50797cfe03c27f3759bdc243fecca6f7535d35

/opt/freeware/bin/tar -xzf /tmp/http-request.tar.gz \
  --strip-components=1 \
  -C shared_modules/http-request

rm /tmp/http-request.tar.gz
```

**Fix permanent :** installer GNU find et l'ajouter en début de PATH :
```sh
dnf install findutils
export PATH=/opt/freeware/bin:$PATH
```

### 3.2 `tar: illegal option -- z`

**Symptôme :**
```
tar -xzf foo.tar.gz
tar: illegal option -- z
```

**Cause :** AIX `tar` ne supporte pas `-z` (gzip).

**Fix :** utiliser GNU tar (`/opt/freeware/bin/tar`) ou décompresser en 2 étapes :
```sh
gunzip foo.tar.gz
tar -xf foo.tar
```

Installation GNU tar :
```sh
dnf install tar
which tar
# Doit retourner /opt/freeware/bin/tar
```

### 3.3 `curl: (60) SSL certificate problem`

**Symptôme :** Erreur SSL pendant download depuis `packages.wazuh.com`.

**Cause :** Bundle CA AIX obsolète.

**Fix :**
```sh
dnf install ca-certificates

# Si ça ne fix pas, fallback (NON RECOMMANDÉ en prod) :
curl -k -fsSL ...
```

### 3.4 Download trop lent (< 100 KB/s)

**Cause :** Bande passante VM limitée, ou serveur Wazuh lent.

**Fix :**
- Patience (ça finit toujours)
- Utiliser une machine intermédiaire à bonne bande passante pour fabriquer le build-kit
- Mirror local : copier `packages.wazuh.com/deps/50/libraries/aix/powerpc/*` sur un serveur interne

### 3.5 `make deps` réussit mais sqlite/zlib pas fonctionnels

**Diagnostic :**
```sh
ls /wazuh/wazuh-src/src/external/sqlite/
# Doit contenir: libsqlite3.a, sqlite3.h, sqlite3.c (au moins)
```

**Cause :** Tarball corrompu en download.

**Fix :** retélécharger l'archive :
```sh
cd /wazuh/wazuh-src/src/external
rm -rf sqlite
curl -fsSL -o sqlite.tar.gz https://packages.wazuh.com/deps/50/libraries/aix/powerpc/sqlite.tar.gz
gunzip sqlite.tar.gz && tar -xf sqlite.tar && rm sqlite.tar
```

---

## 4. Phase build — Compilation

### 4.1 `cmake: not found`

**Symptôme :**
```
cd data_provider/ && mkdir -p build && cd build && cmake -DINSTALL_PREFIX=...
/bin/sh: cmake:  not found
make[1]: *** [Makefile:1865: build_sysinfo] Error 127
```

**Cause :** cmake pas dans PATH ou pas installé.

**Fix :**
```sh
which cmake
# Si "not found":
dnf install cmake

export PATH=/opt/freeware/bin:$PATH
```

Relancer make (skip les .o déjà compilés) :
```sh
cd /wazuh/wazuh-src/src
make TARGET=agent INSTALLDIR=/tools/list/wazuh/agent USE_SELINUX=no USE_AUDIT=no DISABLE_CISCAT=yes
```

### 4.2 `LOGALL` redefined

**Symptôme :**
```
config/config.h:57:5: error: expected identifier before numeric constant
   57 |     LOGALL,
      |     ^~~~~~
```

**Cause :** Conflit avec `#define LOGALL 1` dans `/usr/include/sys/priv.h`.

**Fix :**
```sh
cd /wazuh/wazuh-src/src/config
cp config.h config.h.bak
/opt/freeware/bin/sed -i \
  "s/^typedef enum needed_tags {/#ifdef LOGALL\n#undef LOGALL\n#endif\ntypedef enum needed_tags {/" \
  config.h
```

### 4.3 `ld: 0706-006 Cannot find or open library file: -l wazuhext`

**Symptôme :** ld ne trouve pas libwazuhext quand il link sysinfo (ou autre module).

**Cause :** AIX `ld` cherche `libwazuhext.a` (archive AIX) mais le build crée `libwazuhext.so`.

**Fix :**
```sh
cd /wazuh/wazuh-src/src
ln -sf libwazuhext.so libwazuhext.a

# Et pour les autres libs Wazuh:
find /wazuh/wazuh-src/src -name "*.so" -not -path "*/external/*" | while read so; do
    dir=$(dirname "$so")
    base=$(basename "$so" .so)
    ln -sf "$(basename "$so")" "$dir/${base}.a"
done
```

**Fix automatisé :** lancer le watcher (cf. GUIDE-01 section 7).

### 4.4 `gcc: command not found` mid-build

**Cause :** PATH perdu dans le sous-make.

**Fix :** toujours exporter PATH dans la commande make :
```sh
PATH=/opt/freeware/bin:$PATH make TARGET=agent ...
```

### 4.5 Out Of Memory pendant compile C++

**Symptôme :**
```
gcc: internal compiler error: Killed signal terminated program cc1plus
make[4]: *** [...] Error 1
```

**Cause :** Compilation C++ (sysinfo, syscollector) gourmande, 2 GiB pas suffisant.

**Diagnostic :**
```sh
svmon -G | head -3   # Voir memory free
errpt -j | head -20  # Erreurs système (OOM killer)
```

**Fix :**
1. **Augmenter RAM** (DLPAR PowerVS ou capacité VM)
2. **Augmenter paging space** :
   ```sh
   lsps -a
   chps -s 8 hd6    # +8 PPs = +256 MB
   ```
3. **Compiler en série** (pas -j N) — par défaut c'est le cas

### 4.6 `make: *** [Makefile:866: agent] Error 2`

**Cause :** Erreur générique, le vrai problème est plus haut.

**Diagnostic :**
```sh
# Trouver la dernière vraie erreur
grep -B 5 "Error 2" /wazuh/build-agent.log | tail -50
grep -E "error:|Error [0-9]" /wazuh/build-agent.log | head -10
```

### 4.7 `wazuh-syscheckd` pas généré

**Diagnostic :**
```sh
find /wazuh/wazuh-src/src -name "wazuh-syscheckd"
```

**Cause :** wazuh-syscheckd est buildé via cmake dans `syscheckd/build/bin/`, pas dans `src/`.

**C'est normal**, install.sh sait où le trouver.

### 4.8 Compile finit en `2 hours+`

**Cause :** 0.25 cores POWER9 c'est très lent.

**Stratégie :**
- Compiler une fois sur machine puissante, packager → distribution kit niveau 1
- Ou augmenter cores VM (DLPAR shutdown requis sur PowerVS)

---

## 5. Phase install — install.sh

### 5.1 install.sh demande des inputs malgré USER_NO_STOP

**Cause :** Certaines questions ne sont pas couvertes par USER_NO_STOP.

**Fix :** définir toutes les vars d'env (cf. GUIDE-01 section 8.1) ou piper `yes` :
```sh
yes | USER_NO_STOP=y ... sh install.sh
```

### 5.2 `mkuser: 3004-694 User "wazuh" already exists`

**Cause :** Install précédente.

**Pas un problème** — install.sh continue.

Pour propre :
```sh
rmuser wazuh
rmgroup wazuh
```

### 5.3 `install: cannot stat 'wazuh-syscheckd'`

**Symptôme :** install.sh ne trouve pas wazuh-syscheckd.

**Cause :** Build incomplet — syscheckd pas compilé dans `syscheckd/build/bin/`.

**Fix :** relancer le build :
```sh
cd /wazuh/wazuh-src/src
make TARGET=agent ... # voir si erreur sur syscheckd
```

### 5.4 install.sh corrompt /etc/inittab

**Cause :** Bug install.sh sur AIX si entrée pré-existante.

**Fix :**
```sh
# Backup avant install
cp /etc/inittab /etc/inittab.bak

# Si corrompu, restaurer puis ajouter manuellement
cp /etc/inittab.bak /etc/inittab
mkitab "wazuh:23456789:respawn:/tools/list/wazuh/agent/bin/wazuh-control start"
```

### 5.5 `cp: option preserves not recognized`

**Cause :** cp AIX natif au lieu de GNU cp.

**Fix :** utiliser `/opt/freeware/bin/cp` ou la commande AIX correspondante :
```sh
# AIX natif
cp -hpPR src/ dst/
# GNU (préféré)
/opt/freeware/bin/cp -a src/ dst/
```

---

## 6. Phase runtime — Démarrage agent

### 6.1 `Could not load module libwazuhext.a. System error: No such file or directory`

**Symptôme :**
```
Could not load program /tools/list/wazuh/agent/bin/wazuh-syscheckd:
    Dependent module libwazuhext.a could not be loaded.
```

**Cause :** Symlinks `.so → .a` manquants dans `/tools/list/wazuh/agent/lib/`.

**Fix :**
```sh
cd /tools/list/wazuh/agent/lib
for so in libwazuhext libdbsync librsync libsysinfo libsyscollector libfimdb libwazuhshared; do
    [ -e "${so}.so" ] && ln -sf "${so}.so" "${so}.a"
done
ls -la *.a *.so
```

### 6.2 `wazuh-control: line N: python3: not found`

**Cause :** wazuh-control script utilise python3, pas dans PATH ou pas installé.

**Fix :**
```sh
dnf install python3
which python3
# Vérifier que c'est dans /opt/freeware/bin/python3
```

Ou patcher le shebang du wazuh-control :
```sh
sed -i 's|^#!/usr/bin/env python3|#!/opt/freeware/bin/python3|' \
    /tools/list/wazuh/agent/bin/wazuh-control
```

### 6.3 `wazuh-modulesd: ERROR: Unknown module 'cis-cat'`

**Cause :** Build avec `DISABLE_CISCAT=yes` mais ossec.conf a `<cis-cat>` activé.

**Conséquence :** Cosmétique, l'agent fonctionne malgré le warning.

**Fix :**
```sh
# Désactiver dans ossec.conf
/opt/freeware/bin/sed -i \
    '/<cis-cat>/,/<\/cis-cat>/s/<disabled>no/<disabled>yes/' \
    /tools/list/wazuh/agent/etc/ossec.conf

# Restart
/tools/list/wazuh/agent/bin/wazuh-control restart
```

### 6.4 Daemons démarrent puis crashent immédiatement

**Diagnostic :**
```sh
tail -100 /tools/list/wazuh/agent/logs/ossec.log
ls -la /tools/list/wazuh/agent/var/run/
# Doit contenir les .pid files
```

Causes possibles :
- Symlinks .a manquants (cf. 6.1)
- ossec.conf invalide (cf. `wazuh-agentd -t`)
- queue/ permissions incorrectes

**Fix permissions :**
```sh
chown -R wazuh:wazuh /tools/list/wazuh/agent/queue/
chown -R wazuh:wazuh /tools/list/wazuh/agent/logs/
chown -R wazuh:wazuh /tools/list/wazuh/agent/var/
```

### 6.5 `wazuh-agentd` ne se connecte pas au manager

**Diagnostic :**
```sh
# Test réseau
nc -zv MANAGER_IP 1514
# ou
telnet MANAGER_IP 1514

# Vérifier ossec.conf
grep -E "<server>|<address>|<port>" /tools/list/wazuh/agent/etc/ossec.conf

# Vérifier client.keys
cat /tools/list/wazuh/agent/etc/client.keys
# Vide = agent pas enregistré

# Logs agent
tail -50 /tools/list/wazuh/agent/logs/ossec.log | grep -i agentd
```

**Fix :**
- Si firewall AIX bloque : `genfilt -v 4 -a P -s 0.0.0.0 -m 0.0.0.0 -d MANAGER_IP -M 255.255.255.255 -P tcp -O eq -P 1514 -W f -i all`
- Si pas de clé : `/tools/list/wazuh/agent/bin/agent-auth -m MANAGER_IP`

---

## 7. Phase runtime — Fonctionnement agent

### 7.1 FIM scan ne génère pas d'événements

**Diagnostic :**
```sh
grep "syscheckd" /tools/list/wazuh/agent/logs/ossec.log | tail -20
# Doit montrer: "scan started", "scan ended"
```

**Causes possibles :**
- `<disabled>yes</disabled>` dans `<syscheck>`
- `<frequency>` trop élevé (12h par défaut, donc rien pendant 12h)
- Dirs surveillés vides ou inaccessibles
- Permissions wazuh user ne peut pas lire les dirs

**Fix :** forcer un scan immédiat :
```sh
kill -USR1 $(cat /tools/list/wazuh/agent/var/run/wazuh-syscheckd-*.pid)
```

### 7.2 Logs flooded de `wazuh-modulesd:rootcheck: Some files are unaccessible`

**Cause :** rootcheck essaie de scanner des fichiers AIX-specific qui ont des permissions strictes.

**Fix :**
```xml
<rootcheck>
  <ignore>/etc/security</ignore>
  <ignore>/proc</ignore>
  <ignore>/usr/sbin/aclset</ignore>
</rootcheck>
```

### 7.3 SCA scans skipped tous

**Symptôme :**
```
sca: INFO: Skipping policy '/tools/list/wazuh/agent/ruleset/sca/sca_distro_independent_linux.yml':
'Check Linux version.'
```

**Cause :** Les policies SCA fournies sont pour Linux, le check de version fail sur AIX.

**Solutions :**
1. Désactiver SCA :
   ```xml
   <sca><enabled>no</enabled></sca>
   ```
2. Créer une policy AIX-specific (avancé) — voir [Wazuh SCA docs](https://documentation.wazuh.com/current/user-manual/capabilities/sec-config-assessment/sca-policy.html)

### 7.4 Agent consomme trop de CPU

**Diagnostic :**
```sh
topas
# Voir quel daemon Wazuh consomme le plus
```

**Causes courantes :**
- FIM scan en cours (acceptable, c'est cyclique)
- Syscollector trop fréquent
- Logcollector lit des fichiers énormes

**Fix :**
```xml
<!-- Réduire fréquence syscollector -->
<syscollector>
  <interval>3600</interval>   <!-- 1h au lieu de 5 min -->
</syscollector>

<!-- Limiter taille de scan FIM -->
<syscheck>
  <max_files_per_second>50</max_files_per_second>
</syscheck>
```

### 7.5 Disk space remplit dans `/tools/list/wazuh/agent/queue/`

**Cause :** Agent déconnecté du manager, queue d'événements grossit.

**Diagnostic :**
```sh
du -sh /tools/list/wazuh/agent/queue/*
```

**Fix :**
1. Reconnecter au manager
2. Si urgence : purger la queue (perte d'événements) :
   ```sh
   /tools/list/wazuh/agent/bin/wazuh-control stop
   rm /tools/list/wazuh/agent/queue/rids/*
   rm /tools/list/wazuh/agent/queue/diff/*
   /tools/list/wazuh/agent/bin/wazuh-control start
   ```

---

## 8. Diagnostic général

### 8.1 Vérifier la santé globale

```sh
# Status processus
/tools/list/wazuh/agent/bin/wazuh-control status

# Version
/tools/list/wazuh/agent/bin/wazuh-control info

# Logs récents (toutes erreurs)
grep -i "error\|fail\|cannot" /tools/list/wazuh/agent/logs/ossec.log | tail -20

# Espace disque
df -g /tools /var

# Permissions
ls -la /tools/list/wazuh/agent/ | head

# Connectivité manager
nc -zv MANAGER_IP 1514
```

### 8.2 Tester la config

```sh
# Valide la syntaxe ossec.conf
/tools/list/wazuh/agent/bin/wazuh-agentd -t

# Voir la config interne (debug)
/tools/list/wazuh/agent/bin/wazuh-agentd -f -d -d 2>&1 | head -100
```

### 8.3 Activer logs verbeux

Dans `ossec.conf` :

```xml
<logging>
  <log_format>plain</log_format>
  <debug>2</debug>   <!-- 0=quiet, 1=normal, 2=debug -->
</logging>
```

Ou globalement via `internal_options.conf` :
```sh
echo "wazuh_modules.debug=2" >> /tools/list/wazuh/agent/etc/internal_options.conf
echo "syscheck.debug=2" >> /tools/list/wazuh/agent/etc/internal_options.conf
```

### 8.4 Collecte d'infos pour ticket support

Script de bundle infos :

```sh
#!/bin/sh
OUT=/tmp/wazuh-debug-$(date +%Y%m%d-%H%M%S)
mkdir -p $OUT

# Info système
oslevel -s > $OUT/aix-version.txt
uname -a > $OUT/uname.txt
prtconf -c > $OUT/arch.txt
svmon -G > $OUT/memory.txt
df -g > $OUT/disk.txt
lslpp -l | grep -i openssl > $OUT/openssl.txt

# Config Wazuh
cp /tools/list/wazuh/agent/etc/ossec.conf $OUT/
cp /tools/list/wazuh/agent/etc/internal_options.conf $OUT/ 2>/dev/null
cp /tools/list/wazuh/agent/etc/client.keys $OUT/ 2>/dev/null

# Logs
cp /tools/list/wazuh/agent/logs/ossec.log $OUT/
tail -1000 /tools/list/wazuh/agent/logs/ossec.log > $OUT/ossec-tail.log

# Status
/tools/list/wazuh/agent/bin/wazuh-control info > $OUT/info.txt
/tools/list/wazuh/agent/bin/wazuh-control status > $OUT/status.txt
ps -ef | grep wazuh > $OUT/processes.txt

# Permissions/structure
ls -laR /tools/list/wazuh/agent/bin > $OUT/bin-ls.txt
ls -laR /tools/list/wazuh/agent/lib > $OUT/lib-ls.txt

# Errpt AIX
errpt > $OUT/errpt.txt 2>&1

# Tarball
cd /tmp
tar -czf "${OUT}.tar.gz" "$(basename $OUT)"
echo "Bundle: ${OUT}.tar.gz"
```

### 8.5 Reset complet (si tout échoue)

```sh
# 1. Stop tout
/tools/list/wazuh/agent/bin/wazuh-control stop

# 2. Backup config
cp -r /tools/list/wazuh/agent/etc /tmp/wazuh-etc-backup-$(date +%s)

# 3. Uninstall
sh /chemin/vers/airgap-bundle/uninstall.sh
# ou
rm -rf /tools/list/wazuh/agent
rmuser wazuh
rmgroup wazuh

# 4. Re-install propre
sh /chemin/vers/airgap-bundle/install.sh

# 5. Restaurer ossec.conf perso
cp /tmp/wazuh-etc-backup-*/ossec.conf /tools/list/wazuh/agent/etc/

# 6. Restart
/tools/list/wazuh/agent/bin/wazuh-control start
```

---

## Annexe : Matrice patches AIX appliqués

| # | Problème | Composant | Fix |
|---|---|---|---|
| 1 | `find -exec {} +` | shared_modules/http-request download | Installer GNU findutils |
| 2 | `tar -z` | Extraction tarballs | Installer GNU tar |
| 3 | `sed -i` | Patches in-place | Installer GNU sed |
| 4 | `cp -a` | Copy preservant attrs | Installer GNU coreutils |
| 5 | `LOGALL` macro | config/config.h:57 | `#undef LOGALL` patch |
| 6 | AIX ld cherche .a | Linking shared libs | Symlinks `.so → .a` |
| 7 | LIBPATH baked | Runtime loading | Mêmes symlinks dans install/lib |
| 8 | Wazuh build pas de install target | Manual install | Utiliser `install.sh USER_BINARYINSTALL=y` |
| 9 | cis-cat module | wazuh-modulesd | Build `DISABLE_CISCAT=yes` |
| 10 | SCA Linux policies | Policy files | Désactiver ou créer policies AIX |

## Annexe : Versions testées

Ce setup a été validé avec :

| Composant | Version |
|---|---|
| AIX | 7200-05-11-2546 (TL5 SP11) |
| Architecture | POWER9 (s922) |
| OpenSSL | 3.0.16 |
| GCC | 13.3.0 (AIX Toolbox) |
| CMake | 4.2.0 |
| Python | 3.12.13 |
| GNU Make | 4.4.1 |
| GNU tar | 1.35 |
| GNU sed | 4.9 |
| GNU find | 4.9.0 |
| Git | 2.51.2 |
| Wazuh | 4.14.4 (rc2) |
| dnf | 4.2.17 |

D'autres versions devraient fonctionner mais ne sont pas garanties.

## Pour aller plus loin

- [GUIDE-01 — Build from source](./GUIDE-01-BUILD-FROM-SOURCE.md)
- [GUIDE-02 — Créer les kits](./GUIDE-02-CREATE-KITS.md)
- [GUIDE-03 — Déployer sur cible air-gap](./GUIDE-03-DEPLOY-AIRGAP.md)

## Ressources externes

- [Wazuh Documentation](https://documentation.wazuh.com/)
- [Wazuh GitHub](https://github.com/wazuh/wazuh)
- [AIX Toolbox for Open Source](https://www.ibm.com/support/pages/aix-toolbox-open-source-software)
- [IBM AIX Web Download Programs](https://www.ibm.com/marketing/iwm/platform/mrs/assets?source=aixbp)
