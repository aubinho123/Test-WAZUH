#!/bin/bash
#
# Build the Wazuh AIX air-gap BUILD-KIT (Niveau 2) from a Linux machine
# No AIX machine needed. Output: wazuh-build-kit-4.14.4-aix72ppc.tar.gz
#
# Pre-req on Linux:
#   - curl, git, tar, gzip
#   - ~2 GB free disk
#   - Internet access to: public.dhe.ibm.com, packages.wazuh.com, github.com
#
# Usage:
#   ./make-buildkit-from-linux.sh [output_dir]
#

set -euo pipefail

# ============================================
# Configuration
# ============================================
WAZUH_VERSION="4.14.4"
WAZUH_TAG="v${WAZUH_VERSION}"
HTTP_REQUEST_COMMIT="cd50797cfe03c27f3759bdc243fecca6f7535d35"

OUTPUT_DIR="${1:-$(pwd)}"
WORK_DIR="$(mktemp -d -t wazuh-buildkit-XXXXXX)"
KIT_DIR="${WORK_DIR}/build-kit"
TARBALL="${OUTPUT_DIR}/wazuh-build-kit-${WAZUH_VERSION}-aix72ppc.tar.gz"

# AIX dependencies (pre-compiled for AIX powerpc by Wazuh)
WAZUH_DEPS=(
    cJSON curl libdb libffi libyaml openssl audit-userspace benchmark
    bzip2 cpp-httplib googletest libarchive libpcre2 libplist lua lzma
    msgpack nlohmann pacman popt procps rocksdb rpm sqlite zlib
)

# Toolchain RPMs to bundle. Picked from AIX Toolbox repos.
# ppc-7.1 (general) + ppc-7.2 (gcc) + noarch (autotools)
AIX_TOOLBOX_BASE="https://public.dhe.ibm.com/aix/freeSoftware/aixtoolbox/RPMS"

RPMS_PPC71=(
    # Build tools
    "make/make-4.4.1-1.aix7.1.ppc.rpm"
    "make-libs/make-libs-4.4.1-1.aix7.1.ppc.rpm"
    "git/git-2.51.2-1.aix7.1.ppc.rpm"
    "git/git-core-2.51.2-1.aix7.1.ppc.rpm"
    "libtool/libtool-2.5.4-1.aix7.1.ppc.rpm"
    "pkg-config/pkg-config-0.29.2-3.aix7.1.ppc.rpm"
    "tar/tar-1.35-3.aix7.1.ppc.rpm"
    "findutils/findutils-4.9.0-1.aix7.1.ppc.rpm"
    "coreutils/coreutils-9.5-1.aix7.1.ppc.rpm"
    "sed/sed-4.9-1.aix7.1.ppc.rpm"
    "grep/grep-3.7-2.aix7.1.ppc.rpm"
    "m4/m4-1.4.19-1.aix7.1.ppc.rpm"
    # Python
    "python3/python3-3.12.13-1.aix7.1.ppc.rpm"
    "python3.12/python3.12-3.12.13-1.aix7.1.ppc.rpm"
    # Curl + crypto stack
    "curl/curl-8.20.0-1.aix7.1.ppc.rpm"
    "libssh2/libssh2-1.11.1-1.aix7.1.ppc.rpm"
    "libnghttp2/libnghttp2-1.62.1-1.aix7.1.ppc.rpm"
    "krb5-libs/krb5-libs-1.21.3-3.aix7.1.ppc.rpm"
    "openldap/openldap-2.6.9-1.aix7.1.ppc.rpm"
    "cyrus-sasl/cyrus-sasl-2.1.28-1.aix6.1.ppc.rpm"
    # Utilities
    "db/db-5.3.28-1.aix6.1.ppc.rpm"
    "pcre/pcre-8.44-2.aix6.1.ppc.rpm"
    "gmp/gmp-6.3.0-1.aix7.1.ppc.rpm"
    "mpfr/mpfr-4.2.1-1.aix7.1.ppc.rpm"
    "libmpc/libmpc-1.3.1-1.aix7.1.ppc.rpm"
    "lz4/lz4-1.10.0-2.aix7.1.ppc.rpm"
    "libzstd/libzstd-1.5.7-100.aix7.1.ppc.rpm"
    "zlib/zlib-1.3.2-1.aix7.1.ppc.rpm"
    "sqlite/sqlite-3.51.0-1.aix7.1.ppc.rpm"
    "expat/expat-2.7.4-1.aix7.1.ppc.rpm"
    "less/less-661-1.aix7.1.ppc.rpm"
    "rsync/rsync-3.4.3-1.aix7.1.ppc.rpm"
    "perl/perl-5.38.5-1.aix7.1.ppc.rpm"
)

RPMS_PPC72=(
    "gcc13/gcc-13-2.aix7.2.ppc.rpm"
    "gcc13/gcc-cpp-13-2.aix7.2.ppc.rpm"
    "gcc13/gcc-cplusplus-13-2.aix7.2.ppc.rpm"
    "gcc13/gcc13-13.3.0-1.aix7.2.ppc.rpm"
    "gcc13/gcc13-cpp-13.3.0-1.aix7.2.ppc.rpm"
    "gcc13/gcc13-cplusplus-13.3.0-1.aix7.2.ppc.rpm"
    "gcc13/libstdcplusplus13-devel-13.3.0-1.aix7.2.ppc.rpm"
    "cmake/cmake-4.2.0-1.aix7.2.ppc.rpm"
)

RPMS_NOARCH=(
    "autoconf/autoconf-2.72-1.aix7.1.noarch.rpm"
    "automake/automake-1.17-1.aix7.1.noarch.rpm"
    "cmake/cmake-data-4.2.0-1.aix7.1.noarch.rpm"
    "git/git-core-doc-2.51.2-1.aix7.1.noarch.rpm"
)

# ============================================
# Helpers
# ============================================
log() { echo "[$(date +%T)] $*"; }
die() { echo "ERROR: $*" >&2; exit 1; }

cleanup() {
    [ -n "${WORK_DIR:-}" ] && [ -d "${WORK_DIR}" ] && rm -rf "${WORK_DIR}"
}
trap cleanup EXIT

# ============================================
# Pre-flight
# ============================================
for tool in curl git tar gzip sha256sum; do
    command -v "$tool" >/dev/null 2>&1 || die "Missing tool: $tool"
done

log "Output dir : ${OUTPUT_DIR}"
log "Work dir   : ${WORK_DIR}"
log "Target     : ${TARBALL}"
mkdir -p "${OUTPUT_DIR}" "${KIT_DIR}/rpms" "${KIT_DIR}/wazuh-deps" "${KIT_DIR}/scripts"

# ============================================
# 1. Download AIX Toolbox RPMs
# ============================================
log "=== 1/5 Downloading 44 AIX Toolbox RPMs ==="

for rpm_path in "${RPMS_PPC71[@]}"; do
    url="${AIX_TOOLBOX_BASE}/ppc-7.1/${rpm_path}"
    file="${KIT_DIR}/rpms/$(basename "$rpm_path")"
    log "  GET $(basename "$rpm_path")"
    curl -fsSL --retry 3 -o "$file" "$url" || log "    WARN: failed, may need version bump"
done

for rpm_path in "${RPMS_PPC72[@]}"; do
    url="${AIX_TOOLBOX_BASE}/ppc-7.2/${rpm_path}"
    file="${KIT_DIR}/rpms/$(basename "$rpm_path")"
    log "  GET $(basename "$rpm_path")"
    curl -fsSL --retry 3 -o "$file" "$url" || log "    WARN: failed"
done

for rpm_path in "${RPMS_NOARCH[@]}"; do
    url="${AIX_TOOLBOX_BASE}/noarch/${rpm_path}"
    file="${KIT_DIR}/rpms/$(basename "$rpm_path")"
    log "  GET $(basename "$rpm_path")"
    curl -fsSL --retry 3 -o "$file" "$url" || log "    WARN: failed"
done

RPM_COUNT=$(ls "${KIT_DIR}/rpms" | wc -l)
log "Downloaded ${RPM_COUNT} RPMs ($(du -sh "${KIT_DIR}/rpms" | cut -f1))"

# ============================================
# 2. Download Wazuh AIX powerpc deps
# ============================================
log "=== 2/5 Downloading 25 Wazuh AIX deps ==="

for dep in "${WAZUH_DEPS[@]}"; do
    url="https://packages.wazuh.com/deps/50/libraries/aix/powerpc/${dep}.tar.gz"
    file="${KIT_DIR}/wazuh-deps/${dep}.tar.gz"
    log "  GET ${dep}.tar.gz"
    curl -fsSL --retry 3 -o "$file" "$url" || log "    WARN: ${dep} failed"
done

# wazuh-http-request from GitHub
log "  GET wazuh-http-request.tar.gz"
curl -fsSL --retry 3 -o "${KIT_DIR}/wazuh-deps/wazuh-http-request.tar.gz" \
    "https://github.com/wazuh/wazuh-http-request/tarball/${HTTP_REQUEST_COMMIT}"

DEP_COUNT=$(ls "${KIT_DIR}/wazuh-deps" | wc -l)
log "Downloaded ${DEP_COUNT} deps ($(du -sh "${KIT_DIR}/wazuh-deps" | cut -f1))"

# ============================================
# 3. Clone Wazuh source + tarball it
# ============================================
log "=== 3/5 Cloning Wazuh ${WAZUH_TAG} source ==="

git clone --depth 1 --branch "${WAZUH_TAG}" \
    https://github.com/wazuh/wazuh.git \
    "${WORK_DIR}/wazuh-src" 2>&1 | tail -5

log "Creating source tarball (excluding build artifacts)..."
tar -czf "${KIT_DIR}/wazuh-${WAZUH_VERSION}-src.tar.gz" \
    -C "${WORK_DIR}" wazuh-src \
    --exclude="wazuh-src/.git" \
    --exclude="*.o" --exclude="*.a" --exclude="*.so"

log "Source tarball: $(du -h "${KIT_DIR}/wazuh-${WAZUH_VERSION}-src.tar.gz" | cut -f1)"

# ============================================
# 4. Download dnf bootstrap + write scripts
# ============================================
log "=== 4/5 Writing scripts ==="

curl -fsSL --retry 3 \
    -o "${KIT_DIR}/scripts/dnf_aixtoolbox.sh" \
    "https://public.dhe.ibm.com/aix/freeSoftware/aixtoolbox/ezinstall/ppc/dnf_aixtoolbox.sh"
chmod +x "${KIT_DIR}/scripts/dnf_aixtoolbox.sh"

cat > "${KIT_DIR}/scripts/bootstrap-build-env.sh" << 'BOOTSTRAP'
#!/bin/sh
# Bootstrap Wazuh build environment from air-gap RPMs on AIX 7.2 TL5

set -e
KIT_DIR="$(cd "$(dirname "$0")/.." && pwd)"

echo "==========================================="
echo " Wazuh Build-Kit Bootstrap - Air-gap"
echo "==========================================="
[ "$(id -u)" != "0" ] && { echo "ERROR: Must run as root."; exit 1; }

SSL_VER=$(openssl version 2>/dev/null | awk '{print $2}')
echo "[1/4] OpenSSL: $SSL_VER (need >=3.0.15)"

if [ ! -x /opt/freeware/bin/dnf ]; then
    echo "[2/4] Bootstrapping dnf via AIX Toolbox..."
    sh "${KIT_DIR}/scripts/dnf_aixtoolbox.sh" -y
else
    echo "[2/4] dnf already present"
fi

echo "[3/4] Installing build toolchain RPMs..."
cd "${KIT_DIR}/rpms"
rpm -Uvh --replacepkgs --replacefiles *.rpm 2>&1 | tail -10 || true

echo "[4/4] Verifying toolchain..."
export PATH=/opt/freeware/bin:$PATH
for tool in gcc git make autoconf cmake python3 tar find; do
    command -v $tool >/dev/null 2>&1 \
        && echo "  OK $tool: $($tool --version 2>&1 | head -1)" \
        || echo "  MISSING $tool"
done

echo "==========================================="
echo " Next: sh ${KIT_DIR}/scripts/build-agent.sh"
echo "==========================================="
BOOTSTRAP
chmod +x "${KIT_DIR}/scripts/bootstrap-build-env.sh"

cat > "${KIT_DIR}/scripts/build-agent.sh" << 'BUILDAGENT'
#!/bin/sh
# Build Wazuh Agent 4.14.4 from source - AIR-GAP on AIX 7.2 TL5 POWER9

set -e
KIT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
WORK_DIR="${WORK_DIR:-/wazuh-build}"
INSTALLDIR="${INSTALLDIR:-/tools/list/wazuh/agent}"
export PATH=/opt/freeware/bin:$PATH

echo "==========================================="
echo " Wazuh Build-Kit - Compile Agent (AIR-GAP)"
echo "==========================================="

mkdir -p "${WORK_DIR}"
echo "[1/7] Extracting Wazuh source..."
tar -xzf "${KIT_DIR}"/wazuh-*-src.tar.gz -C "${WORK_DIR}"
SRC="${WORK_DIR}/wazuh-src"

echo "[2/7] Pre-positioning external deps..."
mkdir -p "${SRC}/src/external"
for dep in "${KIT_DIR}/wazuh-deps"/*.tar.gz; do
    name=$(basename "$dep" .tar.gz)
    if [ "$name" = "wazuh-http-request" ]; then
        mkdir -p "${SRC}/src/shared_modules/http-request"
        tar -xzf "$dep" --strip-components=1 -C "${SRC}/src/shared_modules/http-request"
    else
        [ ! -d "${SRC}/src/external/${name}" ] && tar -xzf "$dep" -C "${SRC}/src/external/"
    fi
done

echo "[3/7] Applying AIX patches..."
sed -i "/^typedef enum needed_tags {/i\\
#ifdef LOGALL\\
#undef LOGALL\\
#endif" "${SRC}/src/config/config.h" 2>/dev/null || true

echo "[4/7] Compiling agent (30-60 min)..."
cd "${SRC}/src"
make TARGET=agent INSTALLDIR="${INSTALLDIR}" USE_SELINUX=no USE_AUDIT=no DISABLE_CISCAT=yes 2>&1 | tail -100

echo "[5/7] Creating .so→.a symlinks..."
find "${SRC}/src" -name "*.so" -not -path "*/external/*" | while read so; do
    dir=$(dirname "$so"); base=$(basename "$so" .so)
    [ -e "${dir}/${base}.a" ] || ln -sf "$(basename "$so")" "${dir}/${base}.a"
done

echo "[6/7] Installing to ${INSTALLDIR}..."
cd "${SRC}"
USER_LANGUAGE=en USER_NO_STOP=y USER_INSTALL_TYPE=agent \
USER_DIR="${INSTALLDIR}" USER_DELETE_DIR=y USER_CLEANINSTALL=y \
USER_AGENT_SERVER_IP=10.0.0.1 USER_ENABLE_SYSCHECK=y USER_ENABLE_ROOTCHECK=y \
USER_ENABLE_SYSCOLLECTOR=y USER_ENABLE_SCA=y USER_ENABLE_ACTIVE_RESPONSE=n \
USER_CA_STORE=n USER_AUTO_START=n USER_UPDATE=n USER_BINARYINSTALL=y \
sh install.sh

echo "[7/7] Creating runtime .a symlinks in ${INSTALLDIR}/lib..."
cd "${INSTALLDIR}/lib"
for so in libwazuhext libdbsync librsync libsysinfo libsyscollector libfimdb libwazuhshared; do
    [ -e "${so}.so" ] && ln -sf "${so}.so" "${so}.a"
done

echo "==========================================="
echo " BUILD COMPLETE - agent at ${INSTALLDIR}"
echo "==========================================="
BUILDAGENT
chmod +x "${KIT_DIR}/scripts/build-agent.sh"

cat > "${KIT_DIR}/README.md" << EOF
# Wazuh Build-Kit ${WAZUH_VERSION} - Air-gap for AIX 7.2 TL5 POWER9

Built from Linux on $(date) — no AIX needed to assemble.

## Contents
- rpms/                       ${RPM_COUNT} RPMs for AIX 7.2 toolchain
- wazuh-${WAZUH_VERSION}-src.tar.gz   Wazuh source
- wazuh-deps/                 ${DEP_COUNT} pre-compiled AIX powerpc deps
- scripts/                    bootstrap + build scripts
  - dnf_aixtoolbox.sh         IBM dnf bootstrap (optional)
  - bootstrap-build-env.sh    Install toolchain
  - build-agent.sh            Compile + install agent

## Pre-requisites on target AIX 7.2 TL5 POWER9
- OpenSSL ≥ 3.0.15
- /tmp ≥ 1 GB, /opt ≥ 2 GB free
- ~4 GB for /wazuh-build
- root

## Usage
\`\`\`sh
tar -xzf wazuh-build-kit-${WAZUH_VERSION}-aix72ppc.tar.gz
cd build-kit
sh scripts/bootstrap-build-env.sh      # 15-20 min
sh scripts/build-agent.sh              # 30-60 min
\`\`\`

Build kit assembled from $(uname -srm) on $(date).
EOF

# ============================================
# 5. Create final tarball
# ============================================
log "=== 5/5 Creating final tarball ==="

cd "${WORK_DIR}"
tar -cf - build-kit | gzip -1 > "${TARBALL}"
sha256sum "${TARBALL}" | tee "${TARBALL}.sha256"

log "==========================================="
log "DONE"
log "  Tarball : ${TARBALL}"
log "  Size    : $(du -h "${TARBALL}" | cut -f1)"
log "  SHA256  : $(cut -d' ' -f1 < "${TARBALL}.sha256")"
log "==========================================="
