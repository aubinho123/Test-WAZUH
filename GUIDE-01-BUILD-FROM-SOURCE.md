# Guide 01 — Build Wazuh Agent 4.14.4 from Source sur AIX 7.2 TL5 POWER9

> Ce guide détaille **chaque étape** pour compiler Wazuh agent depuis le source GitHub
> sur une AIX 7.2 TL5 vanilla. Il inclut tous les patches AIX-spécifiques découverts
> et les erreurs à éviter.

## Sommaire

1. [Pré-requis](#1-pré-requis)
2. [Préparation des filesystems](#2-préparation-des-filesystems)
3. [Installation de la toolchain](#3-installation-de-la-toolchain)
4. [Clonage du source Wazuh](#4-clonage-du-source-wazuh)
5. [Téléchargement des dépendances](#5-téléchargement-des-dépendances)
6. [Patches AIX critiques](#6-patches-aix-critiques)
7. [Compilation](#7-compilation)
8. [Installation](#8-installation)
9. [Test fonctionnel](#9-test-fonctionnel)
10. [Erreurs fréquentes](#10-erreurs-fréquentes)

---

## 1. Pré-requis

### Système

| Composant | Version requise | Comment vérifier |
|---|---|---|
| AIX | 7.2 TL5 (7200-05-xx) | `oslevel -s` |
| Architecture | POWER9 | `prtconf -c` |
| OpenSSL | ≥ 3.0.15 | `openssl version` |
| RAM | ≥ 2 GiB (8 GiB recommandé) | `svmon -G \| head -3` |
| Disque | ≥ 8 GiB free dans rootvg | `lsvg rootvg \| grep FREE` |
| Accès root | Oui | `id -u` doit retourner 0 |
| Internet | Pour ce guide (sinon utiliser le build-kit niveau 2) | `curl -I https://github.com` |

### Filesystem requis (recommandé)

| Mount | Taille | Usage |
|---|---|---|
| `/tmp` | ≥ 1.25 GiB | Cache dnf, fichiers temp build |
| `/opt` | ≥ 2.5 GiB | Toolchain (gcc, cmake, etc.) |
| `/wazuh` | 2-4 GiB | Source + build artifacts |
| `/tools` | 1 GiB | Install final (`/tools/list/wazuh/agent`) |
| `/var` | ≥ 200 MiB | Logs RPM |

> ⚠️ La VM PowerVS livrée par défaut a /tmp à 250 MiB et /opt à 1.4 GiB — **insuffisant**.
> Voir section 2 pour les étendre.

### Pré-flight check

```sh
oslevel -s                # doit commencer par 7200-05
openssl version           # doit être >= 3.0.15
df -g                     # vérifier espace dispo
svmon -G | head -3        # vérifier RAM
```

---

## 2. Préparation des filesystems

### Vérifier l'espace disponible dans rootvg

```sh
lsvg rootvg | grep -E "FREE|TOTAL"
```

Exemple sortie sur VM neuve :

```
TOTAL PPs:      639 (20448 megabytes)
FREE PPs:       173 (5536 megabytes)
```

PPs (Physical Partitions) = unité de 32 MB. 173 PPs ≈ 5.4 GiB libres.

### Étendre /tmp et /opt

```sh
chfs -a size=+1G /tmp
chfs -a size=+1G /opt
df -g /tmp /opt
```

Vérification après :

```
/dev/hd3           1.25      1.25    1%       38     1% /tmp
/dev/hd10opt       2.44      1.09   56%    16601     7% /opt
```

### Créer un FS dédié /wazuh (pour le build)

```sh
mklv -y wazuh_lv -t jfs2 rootvg 64        # 64 PPs * 32 MB = 2 GiB
crfs -v jfs2 -d wazuh_lv -m /wazuh -A yes # -A yes = mount automatique au boot
mount /wazuh
df -g /wazuh
```

### Créer un FS dédié /tools (pour l'install runtime)

```sh
mklv -y tools_lv -t jfs2 rootvg 32        # 1 GiB
crfs -v jfs2 -d tools_lv -m /tools -A yes
mount /tools
mkdir -p /tools/list/wazuh/agent
df -g /tools
```

### Vérification finale

```sh
lsvg rootvg | grep FREE
# devrait montrer encore quelques PPs libres
```

---

## 3. Installation de la toolchain

### Bootstrap dnf (AIX Toolbox)

Sur une AIX neuve, `dnf` n'est pas installé. Le script IBM `dnf_aixtoolbox.sh`
l'installe avec ses dépendances.

```sh
# Télécharger via perl LWP (curl/wget pas forcément dispo)
cd /wazuh
perl -MLWP::Simple -e 'die unless getstore(
  "https://public.dhe.ibm.com/aix/freeSoftware/aixtoolbox/ezinstall/ppc/dnf_aixtoolbox.sh",
  "dnf_aixtoolbox.sh"
) == 200'
chmod +x dnf_aixtoolbox.sh
./dnf_aixtoolbox.sh -y
```

Si dnf est déjà installé (vérifie `ls /opt/freeware/bin/dnf`), tu peux skip cette étape.

> 💡 **Erreur fréquente** : `Please make sure /tmp has around 1024MB of free space`
> → /tmp est trop petit. Retour à section 2.

### Configurer le cache dnf hors de /var

Le `/var` par défaut a peu d'espace. Rediriger le cache dnf vers /wazuh :

```sh
mkdir -p /wazuh/dnfcache
```

Plus tard, ajouter `--setopt=cachedir=/wazuh/dnfcache` à chaque commande dnf.

### Installer les outils de build

```sh
export PATH=/opt/freeware/bin:$PATH

dnf --setopt=cachedir=/wazuh/dnfcache install -y \
    gcc gcc-c++ make cmake git \
    autoconf automake libtool pkg-config \
    python3 tar findutils coreutils
```

Packages installés (44 RPMs avec dépendances) ≈ 232 MB téléchargés.

### Vérifier la toolchain

```sh
export PATH=/opt/freeware/bin:$PATH
gcc --version | head -1      # gcc (GCC) 13.3.0
g++ --version | head -1      # g++ (GCC) 13.3.0
make --version | head -1     # GNU Make 4.4.1
cmake --version | head -1    # cmake version 4.2.0
git --version                # git version 2.51.2
python3 --version            # Python 3.12.13
autoconf --version | head -1 # autoconf (GNU Autoconf) 2.72
/opt/freeware/bin/tar --version | head -1 # tar (GNU tar) 1.35
/opt/freeware/bin/find --version | head -1 # find (GNU findutils) 4.9.0
```

> ⚠️ **Important** : il faut toujours utiliser **GNU find** (`/opt/freeware/bin/find`)
> et **GNU tar** (`/opt/freeware/bin/tar`), pas les versions AIX natives.

---

## 4. Clonage du source Wazuh

```sh
export PATH=/opt/freeware/bin:$PATH
cd /wazuh
git clone --depth 1 --branch v4.14.4 https://github.com/wazuh/wazuh.git wazuh-src
```

Le `--depth 1` réduit le clone à ~200 MB (vs ~500 MB en full clone).
Sur 0.25 core, ce clone prend 2-3 min.

Vérifier la version :

```sh
cat /wazuh/wazuh-src/VERSION.json
# {"version": "4.14.4", "stage": "rc2"}
```

---

## 5. Téléchargement des dépendances

Wazuh héberge des **dépendances pré-compilées pour AIX powerpc** sur :
```
https://packages.wazuh.com/deps/50/libraries/aix/powerpc/<lib>.tar.gz
```

Pour les libs sans build AIX, fallback sur `/sources/<lib>.tar.gz`.

### Lancer make deps

```sh
cd /wazuh/wazuh-src/src
export PATH=/opt/freeware/bin:$PATH
make deps TARGET=agent V=yes 2>&1 | tee /wazuh/build-deps.log
```

Le make deps télécharge ~25 libs externes :
audit-userspace, benchmark, bzip2, cJSON, cpp-httplib, curl, googletest,
libarchive, libdb, libffi, libpcre2, libplist, libyaml, lua, lzma, msgpack,
nlohmann, openssl, pacman, popt, procps, rocksdb, rpm, sqlite, zlib

Plus `shared_modules/http-request` depuis GitHub.

Durée : 5-15 min selon bande passante.

### Bug AIX find dans make deps

À la fin du make deps, tu verras :

```
find: cannot execute :: No such file or directory
```

C'est un bug AIX find. Le download de `shared_modules/http-request` n'est pas fait.

**Workaround** : télécharger manuellement après make deps :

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
ls shared_modules/http-request | head
# devrait afficher: include, src, CMakeLists.txt, etc.
```

> ⚠️ Le commit hash `cd50797cfe03c27f3759bdc243fecca6f7535d35` est figé dans le
> Makefile pour la version v4.14.4. Si tu compiles une autre version, regarder
> dans `src/Makefile` la ligne `shared_modules/http-request.tar.gz` pour le bon hash.

---

## 6. Patches AIX critiques

### Patch 1 : LOGALL macro conflict

Le header AIX `<sys/priv.h>` définit `#define LOGALL 1`. Or Wazuh utilise `LOGALL`
comme membre d'enum dans `config.h:57`.

Sans patch, on obtient :

```
config/config.h:57:5: error: expected identifier before numeric constant
   57 |     LOGALL,
      |     ^~~~~~
```

**Fix** : `#undef LOGALL` avant l'enum.

```sh
cd /wazuh/wazuh-src/src/config
cp config.h config.h.bak

/opt/freeware/bin/sed -i \
  "s/^typedef enum needed_tags {/#ifdef LOGALL\n#undef LOGALL\n#endif\ntypedef enum needed_tags {/" \
  config.h

sed -n '50,65p' config.h
```

Vérification : tu dois voir maintenant :

```c
#ifdef LOGALL
#undef LOGALL
#endif
typedef enum needed_tags {
    JSONOUT_OUTPUT = 0,
    ALERTS_LOG,
    LOGALL,
    LOGALL_JSON
} NeededTags;
```

> ⚠️ `sed -i` n'existe pas en AIX natif. Utilise toujours `/opt/freeware/bin/sed`.

### Patch 2 : Symlinks .so → .a (préparé pour la suite)

Sur AIX, `ld -lname` cherche `libname.a` (archive AIX). Or les .so de Wazuh sont
créés sans archive wrapper. Tu vas créer les symlinks dynamiquement pendant le build
via un watcher (section 7).

---

## 7. Compilation

### Lancer le build

```sh
cd /wazuh/wazuh-src/src
export PATH=/opt/freeware/bin:$PATH

# Lance un watcher en background qui crée les symlinks .so → .a
cat > /wazuh/so-a-watcher.sh << 'EOF'
#!/bin/sh
while true; do
    /opt/freeware/bin/find /wazuh/wazuh-src/src -name "*.so" -not -path "*/external/*" 2>/dev/null | while read so; do
        dir=$(dirname "$so")
        base=$(basename "$so" .so)
        if [ ! -e "$dir/${base}.a" ]; then
            ln -sf $(basename "$so") "$dir/${base}.a"
            echo "[$(date)] Created $dir/${base}.a"
        fi
    done
    sleep 15
done
EOF
chmod +x /wazuh/so-a-watcher.sh
nohup /wazuh/so-a-watcher.sh > /wazuh/so-a-watcher.log 2>&1 &
echo "Watcher PID=$!"

# Lance la compilation (peut prendre 30-60 min sur 0.25 core)
make TARGET=agent \
     INSTALLDIR=/tools/list/wazuh/agent \
     USE_SELINUX=no \
     USE_AUDIT=no \
     DISABLE_CISCAT=yes \
     2>&1 | tee /wazuh/build-agent.log
```

### Options de build

| Option | Effet | Recommandé pour AIX |
|---|---|---|
| `TARGET=agent` | Build agent (vs server/local/hybrid) | **Obligatoire** |
| `INSTALLDIR=path` | Path d'install baked dans les binaires | **Obligatoire** |
| `USE_SELINUX=no` | Désactive SELinux (n'existe pas sur AIX) | **Obligatoire** |
| `USE_AUDIT=no` | Désactive Linux audit subsystem | **Obligatoire** |
| `DISABLE_CISCAT=yes` | Désactive CIS-CAT (needs Java JRE) | **Recommandé** |
| `V=yes` | Output verbeux (debugging) | Optionnel |
| `DEBUG=yes` | Compile avec symboles debug | Pour debug |

### Phases du build

1. **External libs linking** (~5 min) : sqlite, msgpack, etc.
2. **libwazuhext.so** (~3 min) : lib partagée principale
3. **data_provider (sysinfo)** (~5 min) : via cmake
4. **shared_modules** (~5 min) : rsync, dbsync via cmake
5. **wazuh_modules (syscollector)** (~5 min) : via cmake
6. **syscheckd** (~5 min) : FIM via cmake
7. **Agent binaries C** (~10-20 min) : wazuh-agentd, agent-auth, etc.

Total : ~30-60 min sur 0.25 core POWER9, ~15-30 min sur 1 core.

### Vérifier les binaires compilés

```sh
ls -la /wazuh/wazuh-src/src/wazuh-agentd \
       /wazuh/wazuh-src/src/wazuh-execd \
       /wazuh/wazuh-src/src/wazuh-modulesd \
       /wazuh/wazuh-src/src/wazuh-logcollector \
       /wazuh/wazuh-src/src/agent-auth \
       /wazuh/wazuh-src/src/manage_agents

# wazuh-syscheckd est dans un subdir
ls -la /wazuh/wazuh-src/src/syscheckd/build/bin/wazuh-syscheckd

# Vérifier format
file /wazuh/wazuh-src/src/wazuh-agentd
# wazuh-agentd: executable (RISC System/6000) or object module not stripped
```

### Build success indicator

Le log doit se terminer par :

```
[32;1mDone building agent
```

(en couleur verte sur terminal). Si tu vois `Error 2` à la place, c'est un bug.

---

## 8. Installation

### Installation unattended via install.sh

Wazuh fournit un `install.sh` interactif. Pour le rendre unattended, définir
les variables d'environnement :

```sh
cd /wazuh/wazuh-src

USER_LANGUAGE=en \
USER_NO_STOP=y \
USER_INSTALL_TYPE=agent \
USER_DIR=/tools/list/wazuh/agent \
USER_DELETE_DIR=y \
USER_CLEANINSTALL=y \
USER_AGENT_SERVER_IP=10.0.0.1 \
USER_ENABLE_SYSCHECK=y \
USER_ENABLE_ROOTCHECK=y \
USER_ENABLE_SYSCOLLECTOR=y \
USER_ENABLE_SCA=y \
USER_ENABLE_ACTIVE_RESPONSE=n \
USER_CA_STORE=n \
USER_AUTO_START=n \
USER_UPDATE=n \
USER_BINARYINSTALL=y \
PATH=/opt/freeware/bin:$PATH \
sh install.sh
```

> 💡 `USER_BINARYINSTALL=y` est crucial : indique que les binaires sont déjà
> compilés et qu'il ne faut PAS relancer make.

### Variables d'environnement install.sh

| Variable | Valeur | Effet |
|---|---|---|
| `USER_LANGUAGE` | `en`, `fr`, ... | Langue de l'install |
| `USER_NO_STOP` | `y` | Skip les "Press ENTER" |
| `USER_INSTALL_TYPE` | `agent`, `server`, `local`, `hybrid` | Type d'install |
| `USER_DIR` | path | Install directory |
| `USER_DELETE_DIR` | `y`, `n` | Supprimer ancien install ? |
| `USER_CLEANINSTALL` | `y`, `n` | Install propre |
| `USER_AGENT_SERVER_IP` | IP | IP du manager (placeholder OK) |
| `USER_ENABLE_SYSCHECK` | `y`, `n` | Activer FIM |
| `USER_ENABLE_ROOTCHECK` | `y`, `n` | Activer rootcheck |
| `USER_ENABLE_SYSCOLLECTOR` | `y`, `n` | Activer inventaire |
| `USER_ENABLE_SCA` | `y`, `n` | Security Config Assessment |
| `USER_ENABLE_ACTIVE_RESPONSE` | `y`, `n` | Active response |
| `USER_AUTO_START` | `y`, `n` | Démarrer au boot |
| `USER_BINARYINSTALL` | `y` | **Skip compilation** (déjà fait) |

### Création des symlinks runtime .so → .a

**ÉTAPE CRITIQUE** — sans ça, les daemons ne démarrent pas.

```sh
cd /tools/list/wazuh/agent/lib
for so in libwazuhext libdbsync librsync libsysinfo libsyscollector libfimdb libwazuhshared; do
    [ -e "${so}.so" ] && ln -sf "${so}.so" "${so}.a"
done

ls -la *.a *.so | head -20
```

Tu dois voir des paires comme :
```
libwazuhext.a -> libwazuhext.so
libwazuhext.so
```

> ⚠️ Si tu skip cette étape, tu obtiens au démarrage :
> `Could not load module libwazuhext.a. System error: No such file or directory`

### Vérifier l'install

```sh
ls /tools/list/wazuh/agent/
# Attendu: bin/ etc/ lib/ logs/ queue/ ruleset/ tmp/ var/ wodles/ ...

/tools/list/wazuh/agent/bin/wazuh-control info
# WAZUH_VERSION="v4.14.4"
# WAZUH_REVISION="rc2"
# WAZUH_TYPE="agent"

du -sm /tools/list/wazuh/agent
# ~109 MB
```

---

## 9. Test fonctionnel

### Démarrer l'agent

```sh
/tools/list/wazuh/agent/bin/wazuh-control start
```

Sortie attendue :

```
Starting Wazuh v4.14.4...
Started wazuh-execd...
Started wazuh-agentd...
Started wazuh-syscheckd...
Started wazuh-logcollector...
Started wazuh-modulesd...
Completed.
```

Le warning `Unknown module 'cis-cat'` est normal (on a build avec DISABLE_CISCAT).

### Vérifier les processus

```sh
ps -ef | grep wazuh- | grep -v grep
# Attendu: 5 processus
#   wazuh-execd
#   wazuh-agentd
#   wazuh-syscheckd
#   wazuh-logcollector
#   wazuh-modulesd
```

### Status global

```sh
/tools/list/wazuh/agent/bin/wazuh-control status
# wazuh-modulesd is running...
# wazuh-logcollector is running...
# wazuh-syscheckd is running...
# wazuh-agentd is running...
# wazuh-execd is running...
```

### Inspecter les logs

```sh
tail -30 /tools/list/wazuh/agent/logs/ossec.log
```

Logs typiques d'un agent sain :
- `wazuh-syscheckd: (6000): Starting daemon...`
- `wazuh-syscheckd: (6008): File integrity monitoring scan started.`
- `wazuh-modulesd:syscollector: Module started.`
- `sca: Module started. Loaded policy '...'`
- `wazuh-logcollector: Monitoring full output of command(360): df -P`

### Arrêt gracieux

```sh
/tools/list/wazuh/agent/bin/wazuh-control stop
```

Sortie attendue :

```
Killing wazuh-modulesd...
Killing wazuh-logcollector...
Killing wazuh-syscheckd...
Killing wazuh-agentd...
Killing wazuh-execd...
Wazuh v4.14.4 Stopped
```

---

## 10. Erreurs fréquentes

### A. "Please make sure /tmp has around 1024MB of free space"

**Cause** : /tmp trop petit pour le dnf bootstrap.

**Fix** :
```sh
chfs -a size=+1G /tmp
df -g /tmp   # vérifier
```

### B. "Please install openssl 3.0.15 and higher version"

**Cause** : OpenSSL trop ancien.

**Fix** : télécharger depuis IBM AIX Web Download Programs :
https://www.ibm.com/marketing/iwm/platform/mrs/assets?source=aixbp
Choisir "openssl.base 3.0.15+" pour AIX 7.2.

### C. `find: cannot execute :: No such file or directory`

**Cause** : AIX find ne supporte pas `-exec ... {} +`.

**Fix** : installer GNU find (`dnf install findutils`) et toujours utiliser `/opt/freeware/bin/find`.

### D. `tar: illegal option -- z`

**Cause** : AIX tar ne supporte pas `-z` (gzip).

**Fix** : installer GNU tar (`dnf install tar`) et utiliser `/opt/freeware/bin/tar`.
Ou décompresser en 2 étapes :
```sh
gunzip foo.tar.gz && tar -xf foo.tar
```

### E. `sed: illegal option -- i`

**Cause** : AIX sed ne supporte pas `-i` (in-place).

**Fix** : utiliser GNU sed (`/opt/freeware/bin/sed`). Toujours installé avec coreutils.

### F. `LOGALL` redefined / "expected identifier before numeric constant"

**Cause** : Conflit avec `#define LOGALL 1` dans `<sys/priv.h>`.

**Fix** : appliquer le patch de section 6.

### G. `ld: 0706-006 Cannot find or open library file: -l wazuhext`

**Cause** : AIX ld cherche `.a`, pas `.so`.

**Fix** : créer les symlinks `.so → .a`. Le watcher de section 7 le fait automatiquement.
Pour les libs déjà créées, lancer manuellement :
```sh
find /wazuh/wazuh-src/src -name "*.so" -not -path "*/external/*" | while read so; do
    dir=$(dirname "$so")
    base=$(basename "$so" .so)
    ln -sf $(basename "$so") "$dir/${base}.a"
done
```

### H. `Could not load module libwazuhext.a` au démarrage de l'agent

**Cause** : Mêmes symlinks manquants mais cette fois en runtime dans `/tools/list/wazuh/agent/lib/`.

**Fix** : créer les symlinks après l'install (section 8) :
```sh
cd /tools/list/wazuh/agent/lib
for so in libwazuhext libdbsync librsync libsysinfo libsyscollector libfimdb libwazuhshared; do
    ln -sf "${so}.so" "${so}.a"
done
```

### I. `cmake: not found` pendant le build

**Cause** : cmake manquant, requis pour data_provider et shared_modules.

**Fix** : `dnf install cmake`

### J. `make: *** [Makefile:866: agent] Error 2`

**Cause** : Erreur générique. Lire ce qui a failed avant, généralement un sous-make.

**Diagnostic** :
```sh
grep -E "Error 2|Error 1" /wazuh/build-agent.log | head -5
grep -B5 "Error 2" /wazuh/build-agent.log | tail -30
```

### K. Build OOM (Out Of Memory)

**Cause** : 2 GiB RAM trop juste pour compiler les fichiers C++ lourds (sysinfo).

**Symptôme** : `gcc` killed, ou messages "virtual memory exhausted".

**Fix** :
- Augmenter mémoire à 4 GiB (DLPAR live sur PowerVS — bouton Edit capacity)
- Ou augmenter paging space :
```sh
chps -s 4 hd6   # +4 PPs au paging space
lsps -a
```

### L. AIX install.sh demande input malgré USER_NO_STOP

**Cause** : Certaines questions ne sont pas couvertes par les env vars.

**Fix** : piper `yes` ou des réponses dans stdin :
```sh
yes | USER_NO_STOP=y ... sh install.sh
```

### M. `agent-auth` connection refused

**Cause** : Pas de manager Wazuh configuré ou injoignable.

**Fix** : Vérifier `<server><address>` dans `ossec.conf`. C'est normal en POC si tu n'as pas
de manager. L'agent local fonctionne quand même (FIM, logs collected localement).

---

## Annexe : Récap des chemins importants

| Chemin | Contenu |
|---|---|
| `/wazuh/wazuh-src/` | Source code cloné |
| `/wazuh/wazuh-src/src/external/` | Deps externes extraits |
| `/wazuh/wazuh-src/src/wazuh-*` | Binaires compilés (avant install) |
| `/wazuh/build-agent.log` | Log compilation |
| `/wazuh/build-deps.log` | Log download deps |
| `/wazuh/so-a-watcher.log` | Log du watcher symlinks |
| `/tools/list/wazuh/agent/` | **Install finale** |
| `/tools/list/wazuh/agent/bin/` | Binaires runtime |
| `/tools/list/wazuh/agent/lib/` | Shared libs (.so + .a symlinks) |
| `/tools/list/wazuh/agent/etc/ossec.conf` | Configuration principale |
| `/tools/list/wazuh/agent/logs/ossec.log` | Log unifié runtime |
| `/opt/freeware/bin/` | Toolchain GNU (gcc, make, tar, find, sed, ...) |

## Pour aller plus loin

- [GUIDE-02 — Créer les kits air-gap](./GUIDE-02-CREATE-KITS.md)
- [GUIDE-03 — Déployer sur cible air-gap](./GUIDE-03-DEPLOY-AIRGAP.md)
- [GUIDE-04 — Troubleshooting général](./GUIDE-04-TROUBLESHOOTING.md)
