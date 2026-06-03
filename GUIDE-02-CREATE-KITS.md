# Guide 02 — Créer les kits air-gap depuis un build réussi

> Ce guide explique comment fabriquer les deux livrables air-gap **à partir d'une
> machine AIX où Wazuh a été buildé + installé** (cf. GUIDE-01).

## Sommaire

1. [Pré-requis](#1-pré-requis)
2. [Vue d'ensemble](#2-vue-densemble)
3. [Niveau 1 — Kit d'installation](#3-niveau-1--kit-dinstallation)
4. [Niveau 2 — Build-kit](#4-niveau-2--build-kit)
5. [Signature et publication](#5-signature-et-publication)
6. [Erreurs fréquentes](#6-erreurs-fréquentes)

---

## 1. Pré-requis

- Wazuh agent compilé + installé via le GUIDE-01 (`/tools/list/wazuh/agent` opérationnel)
- Toolchain dnf encore présent (`/wazuh/dnfcache` non purgé)
- `/wazuh/wazuh-src` encore présent
- ~1.5 GiB libre sur /wazuh pour assembler les tarballs

Vérification rapide :

```sh
/tools/list/wazuh/agent/bin/wazuh-control info
# WAZUH_VERSION="v4.14.4"

ls /wazuh/wazuh-src/VERSION.json   # source toujours là ?
ls /wazuh/dnfcache | head           # RPMs cache toujours là ?
df -g /wazuh                        # 1.5 GiB libres ?
```

---

## 2. Vue d'ensemble

```
┌─────────────────────────────────────────────────────────────────────┐
│ MACHINE DE BUILD (AIX 7.2 TL5 POWER9, internet OK)                  │
│                                                                     │
│  /wazuh/wazuh-src/        ←  source GitHub                          │
│  /tools/list/wazuh/agent/ ←  install runtime opérationnel           │
│  /wazuh/dnfcache/         ←  RPMs téléchargés (toolchain)           │
│                                                                     │
│              │                              │                       │
│              │                              │                       │
│              ▼                              ▼                       │
│                                                                     │
│  ┌──────────────────────────┐   ┌─────────────────────────────┐     │
│  │ KIT NIVEAU 1 (29 MB)     │   │ KIT NIVEAU 2 (518 MB)       │     │
│  │ wazuh-agent-*-airgap.tgz │   │ wazuh-build-kit-*.tar.gz    │     │
│  │                          │   │                             │     │
│  │ - install.sh             │   │ - bootstrap-build-env.sh    │     │
│  │ - uninstall.sh           │   │ - build-agent.sh            │     │
│  │ - README.md              │   │ - rpms/ (44 RPMs)           │     │
│  │ - VERSION.txt            │   │ - wazuh-deps/ (25 .tar.gz)  │     │
│  │ - payload/               │   │ - wazuh-4.14.4-src.tar.gz   │     │
│  │   = copie de             │   │ - dnf_aixtoolbox.sh         │     │
│  │     /tools/list/wazuh/   │   │ - README.md                 │     │
│  │     agent/               │   │                             │     │
│  └──────────────────────────┘   └─────────────────────────────┘     │
└─────────────────────────────────────────────────────────────────────┘
```

---

## 3. Niveau 1 — Kit d'installation

### 3.1 Préparer la structure

```sh
rm -rf /wazuh/airgap-bundle
mkdir -p /wazuh/airgap-bundle/payload
```

### 3.2 Copier l'install runtime dans le payload

```sh
/opt/freeware/bin/cp -a /tools/list/wazuh/agent/. /wazuh/airgap-bundle/payload/
du -sm /wazuh/airgap-bundle/payload
# ~109 MB
```

> ⚠️ Utilise **`cp -a`** (GNU) pour préserver permissions, ownership et symlinks.
> Le `cp` AIX natif ne supporte pas `-a`.

### 3.3 Écrire install.sh

```sh
cat > /wazuh/airgap-bundle/install.sh << 'EOF'
#!/bin/sh
# Wazuh Agent 4.14.4 - Air-gap installer for AIX 7.2 TL5 POWER9

set -e
INSTALLDIR="${INSTALLDIR:-/tools/list/wazuh/agent}"
WAZUH_USER="wazuh"
WAZUH_GROUP="wazuh"
BUNDLE_DIR="$(cd "$(dirname "$0")" && pwd)"

echo "==========================================="
echo " Wazuh Agent 4.14.4 - AIR-GAP INSTALLER"
echo "==========================================="
echo " Target dir : ${INSTALLDIR}"
echo " Host       : $(hostname)"
echo " OS level   : $(oslevel -s 2>/dev/null || echo unknown)"
echo ""

[ "$(id -u)" != "0" ] && { echo "ERROR: Must run as root."; exit 1; }

OSLVL=$(oslevel -s 2>/dev/null | cut -d- -f1)
if [ "$OSLVL" != "7200" ]; then
    echo "WARNING: Built for AIX 7.2 (7200-05-11). Detected: $OSLVL"
    echo "Press Ctrl+C in 5s to abort..."; sleep 5
fi

echo "[1/6] Pre-requisites check..."
SSL_VER=$(openssl version 2>/dev/null | awk '{print $2}')
echo "  OpenSSL: $SSL_VER (need >=3.0.15)"
[ -x /opt/freeware/bin/tar ] || { echo "ERROR: GNU tar required at /opt/freeware/bin/tar. Install via dnf install tar."; exit 1; }

echo "[2/6] Creating users/groups..."
lsgroup ${WAZUH_GROUP} >/dev/null 2>&1 || mkgroup ${WAZUH_GROUP}
lsuser ${WAZUH_USER} >/dev/null 2>&1 || mkuser pgrp=${WAZUH_GROUP} home="${INSTALLDIR}" shell=/usr/bin/false ${WAZUH_USER}

echo "[3/6] Installing to ${INSTALLDIR}..."
mkdir -p "${INSTALLDIR}"
cd "${BUNDLE_DIR}/payload" && /opt/freeware/bin/tar -cf - . | (cd "${INSTALLDIR}" && /opt/freeware/bin/tar -xf -)

echo "[4/6] Creating AIX runtime .a symlinks (CRITICAL for AIX ld)..."
cd "${INSTALLDIR}/lib"
for so in libwazuhext libdbsync librsync libsysinfo libsyscollector libfimdb libwazuhshared; do
    [ -e "${so}.so" ] && ln -sf "${so}.so" "${so}.a"
done

echo "[5/6] Setting permissions..."
chown -R ${WAZUH_USER}:${WAZUH_GROUP} "${INSTALLDIR}"
chmod -R 750 "${INSTALLDIR}/bin"

echo "[6/6] Done."
echo ""
echo "==========================================="
echo " NEXT STEPS"
echo "==========================================="
echo " 1. Edit ${INSTALLDIR}/etc/ossec.conf - set <server><address>"
echo " 2. Register: ${INSTALLDIR}/bin/agent-auth -m <manager_ip>"
echo " 3. Start:    ${INSTALLDIR}/bin/wazuh-control start"
echo " 4. Status:   ${INSTALLDIR}/bin/wazuh-control status"
EOF
chmod +x /wazuh/airgap-bundle/install.sh
```

### 3.4 Écrire uninstall.sh

```sh
cat > /wazuh/airgap-bundle/uninstall.sh << 'EOF'
#!/bin/sh
INSTALLDIR="${INSTALLDIR:-/tools/list/wazuh/agent}"
echo "Stopping wazuh-control..."
${INSTALLDIR}/bin/wazuh-control stop 2>/dev/null || true
echo "Removing ${INSTALLDIR}..."
rm -rf "${INSTALLDIR}"
echo "Removing users..."
rmuser wazuh 2>/dev/null || true
rmgroup wazuh 2>/dev/null || true
echo "Done."
EOF
chmod +x /wazuh/airgap-bundle/uninstall.sh
```

### 3.5 Écrire VERSION.txt et README.md

```sh
cat > /wazuh/airgap-bundle/VERSION.txt << EOF
WAZUH_VERSION=4.14.4-rc2
BUILD_DATE=$(date)
BUILD_HOST=$(hostname)
BUILD_OS=$(oslevel -s)
BUILD_ARCH=$(uname -p)
GCC_VERSION=$(/opt/freeware/bin/gcc --version | head -1)
EOF

cat > /wazuh/airgap-bundle/README.md << 'EOF'
# Wazuh Agent 4.14.4 - Air-gap bundle for AIX 7.2 TL5 POWER9

## Contents
- payload/         : Complete Wazuh agent install tree
- install.sh       : Installer script
- uninstall.sh     : Uninstaller
- VERSION.txt      : Build metadata

## Pre-requisites on target
- AIX 7.2 TL5 (7200-05-xx), POWER9
- OpenSSL 3.0.15+
- /opt/freeware/bin/tar (GNU tar) - via AIX Toolbox

## Quick install
```
sudo ./install.sh
# Or with custom dir:
sudo INSTALLDIR=/custom/path ./install.sh
```

## Configure & start
```
vi /tools/list/wazuh/agent/etc/ossec.conf      # set <server><address>
/tools/list/wazuh/agent/bin/agent-auth -m <manager_ip>
/tools/list/wazuh/agent/bin/wazuh-control start
```
EOF
```

### 3.6 Créer le tarball final

```sh
export PATH=/opt/freeware/bin:$PATH
cd /wazuh

# Compression maximum (-9) car bundle utilisé sur cible sensible
tar -cf - airgap-bundle | gzip -9 > /wazuh/wazuh-agent-4.14.4-aix72ppc-airgap.tar.gz

ls -la /wazuh/wazuh-agent-4.14.4-aix72ppc-airgap.tar.gz
# devrait afficher ~29 MB
```

### 3.7 Générer le SHA256

```sh
/opt/freeware/bin/sha256sum /wazuh/wazuh-agent-4.14.4-aix72ppc-airgap.tar.gz > \
    /wazuh/wazuh-agent-4.14.4-aix72ppc-airgap.tar.gz.sha256

cat /wazuh/wazuh-agent-4.14.4-aix72ppc-airgap.tar.gz.sha256
```

---

## 4. Niveau 2 — Build-kit

Le build-kit permet de **recompiler Wazuh from source** sur une machine cible
sans accès internet.

### 4.1 Préparer la structure

```sh
rm -rf /wazuh/build-kit
mkdir -p /wazuh/build-kit/rpms
mkdir -p /wazuh/build-kit/wazuh-deps
mkdir -p /wazuh/build-kit/scripts
```

### 4.2 Collecter les RPMs de la toolchain

Les RPMs téléchargés par dnf sont dans `/wazuh/dnfcache/`.

```sh
find /wazuh/dnfcache -name "*.rpm" -exec cp {} /wazuh/build-kit/rpms/ \;
ls /wazuh/build-kit/rpms | wc -l
# Attendu: 44 RPMs
du -sm /wazuh/build-kit/rpms
# ~281 MB
```

Si tu as purgé le dnfcache, tu peux les retélécharger via :

```sh
export PATH=/opt/freeware/bin:$PATH
dnf --setopt=cachedir=/wazuh/dnfcache --downloadonly install \
    gcc gcc-c++ make cmake git autoconf automake libtool pkg-config \
    python3 tar findutils coreutils
find /wazuh/dnfcache -name "*.rpm" -exec cp {} /wazuh/build-kit/rpms/ \;
```

### 4.3 Copier le script dnf bootstrap

```sh
cp /wazuh/dnf_aixtoolbox.sh /wazuh/build-kit/scripts/
```

Si tu n'as plus le script, retélécharge :

```sh
perl -MLWP::Simple -e 'die unless getstore(
  "https://public.dhe.ibm.com/aix/freeSoftware/aixtoolbox/ezinstall/ppc/dnf_aixtoolbox.sh",
  "/wazuh/build-kit/scripts/dnf_aixtoolbox.sh"
) == 200'
chmod +x /wazuh/build-kit/scripts/dnf_aixtoolbox.sh
```

### 4.4 Télécharger les deps Wazuh AIX powerpc

```sh
cd /wazuh/build-kit/wazuh-deps
export PATH=/opt/freeware/bin:$PATH

DEPS="cJSON curl libdb libffi libyaml openssl audit-userspace benchmark
      bzip2 cpp-httplib googletest libarchive libpcre2 libplist lua lzma
      msgpack nlohmann pacman popt procps rocksdb rpm sqlite zlib"

for d in $DEPS; do
    url="https://packages.wazuh.com/deps/50/libraries/aix/powerpc/${d}.tar.gz"
    curl -fsSL -o "${d}.tar.gz" "$url" && echo "OK ${d}" || echo "FAIL ${d}"
done

# Le module http-request vient de GitHub
curl -fsSL -o wazuh-http-request.tar.gz \
    https://github.com/wazuh/wazuh-http-request/tarball/cd50797cfe03c27f3759bdc243fecca6f7535d35

ls -la
du -sm .
# ~65 MB
```

> 💡 Le commit hash `cd50797...` est celui figé pour Wazuh v4.14.4. Pour une autre
> version, regarder le Makefile (`grep http-request /wazuh/wazuh-src/src/Makefile`).

### 4.5 Créer le tarball source Wazuh

```sh
export PATH=/opt/freeware/bin:$PATH
cd /wazuh

tar -czf /wazuh/build-kit/wazuh-4.14.4-src.tar.gz \
    -C /wazuh wazuh-src \
    --exclude="wazuh-src/src/external/*/build*" \
    --exclude="*.o" \
    --exclude="*.a" \
    --exclude="*.so" \
    --exclude=".git"

ls -la /wazuh/build-kit/wazuh-4.14.4-src.tar.gz
# ~181 MB (inclut les deps déjà extraits)
```

Les exclusions retirent les artifacts de build (gagne ~500 MB).

### 4.6 Écrire bootstrap-build-env.sh

```sh
cat > /wazuh/build-kit/scripts/bootstrap-build-env.sh << 'EOF'
#!/bin/sh
# Bootstrap Wazuh build environment from air-gap RPMs

set -e
KIT_DIR="$(cd "$(dirname "$0")/.." && pwd)"

echo "==========================================="
echo " Wazuh Build-Kit Bootstrap - Air-gap"
echo "==========================================="
echo " Kit dir: ${KIT_DIR}"

[ "$(id -u)" != "0" ] && { echo "ERROR: Must run as root."; exit 1; }

OSLVL=$(oslevel -s 2>/dev/null | cut -d- -f1)
[ "$OSLVL" != "7200" ] && { echo "WARNING: not AIX 7.2 ($OSLVL)"; sleep 3; }

# 1. Pre-check OpenSSL
SSL_VER=$(openssl version 2>/dev/null | awk '{print $2}')
echo "[1/4] OpenSSL: $SSL_VER (need >=3.0.15)"

# 2. Bootstrap dnf if not present
if [ ! -x /opt/freeware/bin/dnf ]; then
    echo "[2/4] Bootstrapping dnf via AIX Toolbox script..."
    sh "${KIT_DIR}/scripts/dnf_aixtoolbox.sh" -y
else
    echo "[2/4] dnf already present"
fi

# 3. Install all RPMs from kit
echo "[3/4] Installing build toolchain RPMs..."
cd "${KIT_DIR}/rpms"
rpm -Uvh --replacepkgs --replacefiles *.rpm 2>&1 | tail -10 || true

# 4. Verify
echo "[4/4] Verifying toolchain..."
export PATH=/opt/freeware/bin:$PATH
for tool in gcc git make autoconf cmake python3 tar find; do
    if command -v $tool >/dev/null 2>&1; then
        echo "  OK $tool: $($tool --version 2>&1 | head -1)"
    else
        echo "  MISSING $tool"
    fi
done

echo "==========================================="
echo " Next: sh ${KIT_DIR}/scripts/build-agent.sh"
echo "==========================================="
EOF
chmod +x /wazuh/build-kit/scripts/bootstrap-build-env.sh
```

### 4.7 Écrire build-agent.sh

```sh
cat > /wazuh/build-kit/scripts/build-agent.sh << 'EOF'
#!/bin/sh
# Build Wazuh Agent 4.14.4 from source - AIR-GAP

set -e
KIT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
WORK_DIR="${WORK_DIR:-/wazuh-build}"
INSTALLDIR="${INSTALLDIR:-/tools/list/wazuh/agent}"
export PATH=/opt/freeware/bin:$PATH

echo "==========================================="
echo " Wazuh Build-Kit - Compile Agent (AIR-GAP)"
echo "==========================================="
echo " Work dir  : ${WORK_DIR}"
echo " Target dir: ${INSTALLDIR}"

# 1. Extract source
mkdir -p "${WORK_DIR}"
echo "[1/7] Extracting Wazuh source..."
tar -xzf "${KIT_DIR}/wazuh-4.14.4-src.tar.gz" -C "${WORK_DIR}"
SRC="${WORK_DIR}/wazuh-src"

# 2. Pre-position deps (skip network make deps)
echo "[2/7] Pre-positioning external deps..."
mkdir -p "${SRC}/src/external"
for dep in $(ls "${KIT_DIR}/wazuh-deps"/*.tar.gz 2>/dev/null); do
    name=$(basename "$dep" .tar.gz)
    if [ "$name" = "wazuh-http-request" ]; then
        mkdir -p "${SRC}/src/shared_modules/http-request"
        tar -xzf "$dep" --strip-components=1 -C "${SRC}/src/shared_modules/http-request"
    else
        [ ! -d "${SRC}/src/external/${name}" ] && tar -xzf "$dep" -C "${SRC}/src/external/"
    fi
done

# 3. Patch AIX LOGALL conflict
echo "[3/7] Applying AIX patches..."
sed -i "/^typedef enum needed_tags {/i\\
#ifdef LOGALL\\
#undef LOGALL\\
#endif" "${SRC}/src/config/config.h" 2>/dev/null || true

# 4. Compile
echo "[4/7] Compiling agent (long step, 30-60 min)..."
cd "${SRC}/src"
make TARGET=agent INSTALLDIR="${INSTALLDIR}" USE_SELINUX=no USE_AUDIT=no DISABLE_CISCAT=yes 2>&1 | tail -100

# 5. Create .so→.a symlinks (build time)
echo "[5/7] Creating .so→.a symlinks for AIX..."
find "${SRC}/src" -name "*.so" -not -path "*/external/*" | while read so; do
    dir=$(dirname "$so"); base=$(basename "$so" .so)
    [ -e "${dir}/${base}.a" ] || ln -sf "$(basename "$so")" "${dir}/${base}.a"
done

# 6. Install via install.sh (unattended)
echo "[6/7] Installing to ${INSTALLDIR}..."
cd "${SRC}"
USER_LANGUAGE=en USER_NO_STOP=y USER_INSTALL_TYPE=agent \
USER_DIR="${INSTALLDIR}" USER_DELETE_DIR=y USER_CLEANINSTALL=y \
USER_AGENT_SERVER_IP=10.0.0.1 USER_ENABLE_SYSCHECK=y USER_ENABLE_ROOTCHECK=y \
USER_ENABLE_SYSCOLLECTOR=y USER_ENABLE_SCA=y USER_ENABLE_ACTIVE_RESPONSE=n \
USER_CA_STORE=n USER_AUTO_START=n USER_UPDATE=n USER_BINARYINSTALL=y \
sh install.sh

# 7. Create runtime .a symlinks in install dir (CRITICAL)
echo "[7/7] Creating runtime .a symlinks in ${INSTALLDIR}/lib..."
cd "${INSTALLDIR}/lib"
for so in libwazuhext libdbsync librsync libsysinfo libsyscollector libfimdb libwazuhshared; do
    [ -e "${so}.so" ] && ln -sf "${so}.so" "${so}.a"
done

echo "==========================================="
echo " BUILD COMPLETE - agent installed at ${INSTALLDIR}"
echo "==========================================="
EOF
chmod +x /wazuh/build-kit/scripts/build-agent.sh
```

### 4.8 Écrire README.md

```sh
cat > /wazuh/build-kit/README.md << 'EOF'
# Wazuh Build-Kit 4.14.4 - Air-gap for AIX 7.2 TL5 POWER9

Compile Wazuh agent from source on AIX 7.2 TL5 POWER9 **without internet access**.

## Contents

```
build-kit/
├── README.md                  This file
├── rpms/                      44 RPMs: gcc-13, git, cmake, make, etc.
├── wazuh-4.14.4-src.tar.gz    Wazuh source tarball (181 MB)
├── wazuh-deps/                26 pre-compiled AIX deps (65 MB)
└── scripts/
    ├── dnf_aixtoolbox.sh      IBM bootstrap (if dnf not pre-installed)
    ├── bootstrap-build-env.sh Install toolchain RPMs
    └── build-agent.sh         Compile + install agent
```

## Pre-requisites on target

- AIX 7.2 TL5 (7200-05-xx), POWER9
- OpenSSL 3.0.15+ (openssl.base >= 3.0.15)
- /tmp ≥ 1 GB free, /opt ≥ 2 GB free, ~4 GB for /wazuh-build
- root access

## Usage

```sh
# 1. Extract kit
tar -xzf wazuh-build-kit-4.14.4-aix72ppc.tar.gz
cd build-kit

# 2. Install toolchain (15-20 min)
sh scripts/bootstrap-build-env.sh

# 3. Compile + install agent (30-60 min on a single core)
sh scripts/build-agent.sh

# 4. Result: Wazuh agent installed at /tools/list/wazuh/agent
```

## Versions

- Wazuh: 4.14.4 (rc2)
- GCC: 13.3.0
- CMake: 4.2.0
- Python: 3.12.13
EOF
```

### 4.9 Créer le tarball final

```sh
export PATH=/opt/freeware/bin:$PATH
cd /wazuh

# Compression légère (-1) car les RPMs sont déjà compressés
tar -cf - build-kit | gzip -1 > /wazuh/wazuh-build-kit-4.14.4-aix72ppc.tar.gz

ls -la /wazuh/wazuh-build-kit-4.14.4-aix72ppc.tar.gz
# ~543 MB

/opt/freeware/bin/sha256sum /wazuh/wazuh-build-kit-4.14.4-aix72ppc.tar.gz > \
    /wazuh/wazuh-build-kit-4.14.4-aix72ppc.tar.gz.sha256
```

---

## 5. Signature et publication

### Signer (recommandé pour distribution)

Si tu as GPG sur la machine de build :

```sh
gpg --armor --detach-sign /wazuh/wazuh-agent-4.14.4-aix72ppc-airgap.tar.gz
gpg --armor --detach-sign /wazuh/wazuh-build-kit-4.14.4-aix72ppc.tar.gz

# Génère .asc files
ls /wazuh/*.asc
```

### Vérifier intégrité

```sh
# Sur la machine de build
/opt/freeware/bin/sha256sum -c /wazuh/wazuh-*-airgap.tar.gz.sha256

# Sur la cible après transfert
sha256sum -c wazuh-*-airgap.tar.gz.sha256
```

### Transférer

| Méthode | Adapté pour |
|---|---|
| `scp` | LAN/VPN, transfert direct |
| `rsync` | LAN/VPN, reprise possible |
| USB drive | Air-gap strict |
| `aspera` | Gros volumes |

Pour USB :

```sh
# Sur la machine de build
cp /wazuh/wazuh-*-airgap.tar.gz* /mnt/usb/
sync && umount /mnt/usb
```

---

## 6. Erreurs fréquentes

### A. `find /wazuh/dnfcache -name "*.rpm"` retourne 0 fichiers

**Cause** : Le cache dnf a été purgé par `dnf clean all` ou par un cron AIX.

**Fix** : retélécharger via `--downloadonly` (cf. section 4.2).

### B. `curl: (60) SSL certificate problem` pendant download deps

**Cause** : Certificat IBM/Wazuh non reconnu sur AIX.

**Fix** : utiliser `curl -k` (skip SSL verification — pas idéal) ou installer ca-certificates :
```sh
dnf install ca-certificates
```

### C. Le tarball source explose à plusieurs GB

**Cause** : pas exclu les artifacts de build (`*.o`, `*.a`, `*.so`, `.git`).

**Fix** : utiliser les `--exclude` de la section 4.5.

### D. `gzip: stdout: No space left on device` pendant création du tarball

**Cause** : /wazuh plein. Le tarball à 540 MB + le contenu source à 1 GB + le build dir = 3 GB.

**Fix** :
```sh
# Purger /wazuh/dnfcache si déjà copié dans build-kit
rm -rf /wazuh/dnfcache

# Ou retirer le wazuh-src (déjà dans le tarball source)
rm -rf /wazuh/wazuh-src
```

### E. `rpm -Uvh` échoue avec "Failed dependencies"

**Cause** : Un RPM dans le kit dépend de quelque chose hors du kit.

**Diagnostic** :
```sh
rpm -qpR /wazuh/build-kit/rpms/foo.rpm
```

**Fix** : Re-télécharger les deps manquantes via dnf et les ajouter au kit.

### F. Le bootstrap-build-env.sh échoue : "openssl 3.0.15 required"

**Cause** : OpenSSL trop ancien sur la cible.

**Fix** : la cible doit avoir OpenSSL ≥ 3.0.15 **avant** de lancer le bootstrap.
Sinon télécharger depuis IBM AIX Web Download Programs (ne peut pas être dans le kit pour cause de licence).

---

## Annexe : Tailles cibles

| Composant | Taille typique |
|---|---|
| Kit Niveau 1 (.tar.gz) | 29 MB |
| Kit Niveau 1 décompressé | ~110 MB |
| Kit Niveau 2 (.tar.gz) | 543 MB |
| Kit Niveau 2 décompressé | ~527 MB |
| - rpms/ | 281 MB |
| - wazuh-deps/ | 65 MB |
| - wazuh-4.14.4-src.tar.gz | 181 MB |
| - scripts + README | <100 KB |

## Annexe : Checklist livraison

Avant de remettre les kits :

- [ ] SHA256 généré pour chaque tarball
- [ ] Versions documentées (Wazuh, GCC, OpenSSL, AIX OS level)
- [ ] README.md à jour avec instructions d'install
- [ ] install.sh testé en simulation (cf. GUIDE-04)
- [ ] uninstall.sh testé
- [ ] Tarballs signés GPG (si distribution externe)
- [ ] Documentation des erreurs connues fournie (GUIDE-04)

## Pour aller plus loin

- [GUIDE-01 — Build from source](./GUIDE-01-BUILD-FROM-SOURCE.md)
- [GUIDE-03 — Déployer sur cible air-gap](./GUIDE-03-DEPLOY-AIRGAP.md)
- [GUIDE-04 — Troubleshooting général](./GUIDE-04-TROUBLESHOOTING.md)
