# Guide 03 — Déployer Wazuh agent sur AIX air-gap

> Ce guide explique comment installer Wazuh agent **sur une machine cible AIX 7.2 TL5**
> sans accès internet, à partir des deux kits disponibles.

## Sommaire

1. [Pré-requis sur la cible](#1-pré-requis-sur-la-cible)
2. [Transfert des kits](#2-transfert-des-kits)
3. [Méthode A — Kit Niveau 1 (install rapide)](#3-méthode-a--kit-niveau-1-install-rapide)
4. [Méthode B — Kit Niveau 2 (build from source)](#4-méthode-b--kit-niveau-2-build-from-source)
5. [Configuration post-install](#5-configuration-post-install)
6. [Démarrage et validation](#6-démarrage-et-validation)
7. [Désinstallation](#7-désinstallation)
8. [Erreurs fréquentes](#8-erreurs-fréquentes)

---

## 1. Pré-requis sur la cible

### Validation rapide

```sh
# Niveau OS — DOIT être 7200-05-xx
oslevel -s

# Architecture — DOIT être powerpc
uname -p

# OpenSSL — DOIT être >= 3.0.15
openssl version

# Privilèges root
id -u   # doit retourner 0

# Espace disque (selon méthode)
df -g   # Méthode A: /tools nécessite ~150 MB libres
        # Méthode B: /tools + /opt + /tmp + /wazuh-build, total ~5-8 GB
```

### Pré-requis Méthode A (Niveau 1)

| Composant | Requis | Comment installer (sur cible air-gap) |
|---|---|---|
| AIX 7.2 TL5 | ✓ | (déjà installé) |
| POWER9 | ✓ | (architecture matérielle) |
| OpenSSL ≥ 3.0.15 | ✓ | Inclus dans AIX 7.2 récent ; sinon `openssl.base` filesets IBM |
| `/opt/freeware/bin/tar` (GNU tar) | ✓ | RPM `tar-1.35` depuis AIX Toolbox ou inclus dans Niveau 2 |
| /tools/ writable (~150 MB) | ✓ | `mkdir -p /tools` ; ajuster filesystem si besoin |

### Pré-requis Méthode B (Niveau 2)

Tout ce qui est dans A, plus :

| Composant | Requis | Source |
|---|---|---|
| /tmp ≥ 1.25 GiB | ✓ | `chfs -a size=+1G /tmp` |
| /opt ≥ 2.5 GiB | ✓ | `chfs -a size=+1G /opt` |
| Working dir /wazuh-build ≥ 4 GiB | ✓ | `mklv` + `crfs` |
| RAM ≥ 2 GiB (4-8 GiB recommandé) | ✓ | (capacity allocation) |

### Préparer les filesystems (si nécessaire)

```sh
# Vérifier rootvg
lsvg rootvg | grep FREE

# Méthode A — assure-toi que /tools existe
if [ ! -d /tools ]; then
    mklv -y tools_lv -t jfs2 rootvg 32   # 1 GiB
    crfs -v jfs2 -d tools_lv -m /tools -A yes
    mount /tools
fi

# Méthode B — étendre /tmp et /opt + créer /wazuh-build
chfs -a size=+1G /tmp
chfs -a size=+1G /opt
mklv -y wbld_lv -t jfs2 rootvg 128       # 4 GiB
crfs -v jfs2 -d wbld_lv -m /wazuh-build -A yes
mount /wazuh-build
```

---

## 2. Transfert des kits

### Option 1 : SCP (réseau OK depuis machine intermédiaire)

```sh
# Depuis ton poste (qui a accès à la cible)
scp wazuh-agent-4.14.4-aix72ppc-airgap.tar.gz root@AIX_TARGET:/tmp/
# ou
scp wazuh-build-kit-4.14.4-aix72ppc.tar.gz root@AIX_TARGET:/tmp/
```

### Option 2 : USB drive (air-gap strict)

```sh
# Sur poste source — copier sur USB
cp wazuh-*-airgap.tar.gz /Volumes/USB/

# Sur cible AIX — monter USB et copier
cfgmgr           # détecte USB
lspv             # liste disques, repère le nouveau
mkdir -p /mnt/usb
mount -V jfs2 /dev/usb_disk /mnt/usb   # adapter au device
cp /mnt/usb/wazuh-*-airgap.tar.gz /tmp/
umount /mnt/usb
```

### Option 3 : NFS/SMB (intranet)

```sh
mount -V nfs file-server:/share /mnt
cp /mnt/wazuh-*-airgap.tar.gz /tmp/
umount /mnt
```

### Vérifier l'intégrité

**TOUJOURS** vérifier le SHA256 avant install :

```sh
cd /tmp
sha256sum wazuh-agent-4.14.4-aix72ppc-airgap.tar.gz
# eb086fc21fb896e79745a6b88968a1c6e0c6bece04634b7d5e2ebe904f607408
```

Comparer avec le hash de référence.

---

## 3. Méthode A — Kit Niveau 1 (install rapide)

### Pourquoi cette méthode ?

- **Rapide** : install en ~30 secondes (juste extraction + copie)
- **Léger** : 29 MB de tarball
- **Pas de compilation** : tout est déjà compilé pour AIX 7.2 TL5 POWER9
- **Reproductible** : binaire identique à celui audité sur la machine de build

### Limitations

- Nécessite AIX 7.2 TL5 (binaire baked pour cette version)
- Architecture POWER9 obligatoire
- Pas de modifications du code possible
- Pour compliance "must be built from source", utiliser Méthode B

### Étapes

#### 3.1 Extraire

```sh
cd /tmp
tar -xzf wazuh-agent-4.14.4-aix72ppc-airgap.tar.gz
cd airgap-bundle
ls
# install.sh  payload/  README.md  VERSION.txt  uninstall.sh
```

#### 3.2 Inspecter (optionnel mais recommandé)

```sh
cat VERSION.txt
# WAZUH_VERSION=4.14.4-rc2
# BUILD_DATE=Thu May 28 14:24:29 CDT 2026
# BUILD_HOST=wazuh-aix72-01
# ...

cat README.md
ls payload/bin/
# agent-auth  manage_agents  wazuh-agentd  wazuh-control  wazuh-execd
# wazuh-logcollector  wazuh-modulesd  wazuh-syscheckd
```

#### 3.3 Lancer install.sh

```sh
sh install.sh
```

Sortie attendue :

```
===========================================
 Wazuh Agent 4.14.4 - AIR-GAP INSTALLER
===========================================
 Target dir : /tools/list/wazuh/agent
 Host       : aix-target
 OS level   : 7200-05-11-2546

[1/6] Pre-requisites check...
  OpenSSL: 3.0.16 (need >=3.0.15)
[2/6] Creating users/groups...
[3/6] Installing to /tools/list/wazuh/agent...
[4/6] Creating AIX runtime .a symlinks (CRITICAL for AIX ld)...
[5/6] Setting permissions...
[6/6] Done.

===========================================
 NEXT STEPS
===========================================
 1. Edit /tools/list/wazuh/agent/etc/ossec.conf - set <server><address>
 2. Register: /tools/list/wazuh/agent/bin/agent-auth -m <manager_ip>
 3. Start:    /tools/list/wazuh/agent/bin/wazuh-control start
 4. Status:   /tools/list/wazuh/agent/bin/wazuh-control status
```

#### 3.4 Installer dans un répertoire alternatif (optionnel)

```sh
INSTALLDIR=/opt/wazuh-agent sh install.sh
```

⚠️ Le `INSTALLDIR` est **baked dans les binaires** à la compilation. Si tu changes le path,
le runtime cherchera quand même les libs à `/tools/list/wazuh/agent/lib/`. Tu peux :

- **Soit** créer un symlink : `ln -s /opt/wazuh-agent /tools/list/wazuh/agent`
- **Soit** utiliser Méthode B pour rebuilder avec un `INSTALLDIR` différent

---

## 4. Méthode B — Kit Niveau 2 (build from source)

### Pourquoi cette méthode ?

- **Auditable** : code source visible et compilable from scratch
- **Compliance** : satisfait les politiques "must be built from source on-site"
- **Flexible** : peut customiser INSTALLDIR, options de compile, patches
- **Cross-TL** : peut adapter à des AIX 7.2 TL légèrement différents

### Durée

- bootstrap-build-env.sh : 15-20 min
- build-agent.sh : 30-60 min (selon CPU)
- **Total : 45-80 min**

### Étapes

#### 4.1 Extraire

```sh
cd /tmp
tar -xzf wazuh-build-kit-4.14.4-aix72ppc.tar.gz
cd build-kit
ls
# README.md  rpms/  scripts/  wazuh-4.14.4-src.tar.gz  wazuh-deps/
```

#### 4.2 Bootstrap de la toolchain

```sh
sh scripts/bootstrap-build-env.sh
```

Sortie attendue :

```
===========================================
 Wazuh Build-Kit Bootstrap - Air-gap
===========================================
[1/4] OpenSSL: 3.0.16 (need >=3.0.15)
[2/4] dnf already present
[3/4] Installing build toolchain RPMs...
Preparing...
   ...44 RPMs installed...
[4/4] Verifying toolchain...
  OK gcc: gcc (GCC) 13.3.0
  OK git: git version 2.51.2
  OK make: GNU Make 4.4.1
  OK autoconf: autoconf (GNU Autoconf) 2.72
  OK cmake: cmake version 4.2.0
  OK python3: Python 3.12.13
  OK tar: tar (GNU tar) 1.35
  OK find: find (GNU findutils) 4.9.0
```

#### 4.3 Compile + install

```sh
sh scripts/build-agent.sh
```

Phases (avec timing approximatif sur 0.25 core POWER9) :

```
[1/7] Extracting Wazuh source...                      ~30 sec
[2/7] Pre-positioning external deps...                ~1 min
[3/7] Applying AIX patches...                         <1 sec
[4/7] Compiling agent (long step, 30-60 min)...       ~45 min
[5/7] Creating .so→.a symlinks for AIX...             ~5 sec
[6/7] Installing to /tools/list/wazuh/agent...        ~30 sec
[7/7] Creating runtime .a symlinks in lib...          ~1 sec
```

#### 4.4 Customiser le build (optionnel)

```sh
# Install dans un autre path
INSTALLDIR=/opt/wazuh-agent sh scripts/build-agent.sh

# Working dir différent (si /wazuh-build n'existe pas)
WORK_DIR=/var/tmp/wazuh-build sh scripts/build-agent.sh

# Activer SCA Linux-style (désactivé sur AIX par défaut)
# → édite scripts/build-agent.sh et modifie USER_ENABLE_SCA=y
```

---

## 5. Configuration post-install

### 5.1 Vérifier l'install

```sh
ls /tools/list/wazuh/agent/
# Attendu: bin/ etc/ lib/ logs/ queue/ ruleset/ tmp/ var/ wodles/

/tools/list/wazuh/agent/bin/wazuh-control info
# WAZUH_VERSION="v4.14.4"
# WAZUH_REVISION="rc2"
# WAZUH_TYPE="agent"

du -sm /tools/list/wazuh/agent
# ~109 MB
```

### 5.2 Configurer le manager Wazuh

Éditer `ossec.conf` :

```sh
vi /tools/list/wazuh/agent/etc/ossec.conf
```

Trouver le block `<server>` et remplacer :

```xml
<client>
  <server>
    <address>MANAGER_IP_OR_HOSTNAME</address>
    <port>1514</port>
    <protocol>tcp</protocol>
  </server>
  <config-profile>aix, aix7</config-profile>
  <notify_time>10</notify_time>
  <time-reconnect>60</time-reconnect>
  <auto_restart>yes</auto_restart>
</client>
```

### 5.3 Configurer le FIM (File Integrity Monitoring)

Block `<syscheck>` dans ossec.conf :

```xml
<syscheck>
  <disabled>no</disabled>
  <frequency>43200</frequency>   <!-- 12h -->
  <directories check_all="yes">/etc,/usr/bin,/usr/sbin</directories>
  <directories check_all="yes">/bin,/sbin,/boot</directories>
  <ignore>/etc/mnttab</ignore>
  <ignore>/etc/hosts.deny</ignore>
  <ignore>/etc/mail/statistics</ignore>
  <!-- Ajouter ici tes paths AIX-specific -->
</syscheck>
```

### 5.4 Configurer les logs à surveiller

Block `<localfile>` dans ossec.conf :

```xml
<!-- syslog AIX -->
<localfile>
  <log_format>syslog</log_format>
  <location>/var/adm/syslog/syslog.log</location>
</localfile>

<!-- errpt (AIX error report) - via commande -->
<localfile>
  <log_format>command</log_format>
  <command>errpt -a | head -20</command>
  <frequency>360</frequency>
</localfile>
```

### 5.5 Enregistrer l'agent (auto via agent-auth)

Si le manager a authd activé :

```sh
/tools/list/wazuh/agent/bin/agent-auth \
    -m MANAGER_IP \
    -p 1515 \
    -A $(hostname) \
    -G default
```

Sortie attendue :

```
2026/05/28 14:00:00 agent-auth: INFO: Started (pid: 12345).
2026/05/28 14:00:00 agent-auth: INFO: Requesting a key from server: MANAGER_IP
2026/05/28 14:00:00 agent-auth: INFO: Using agent name as: aix-target
2026/05/28 14:00:01 agent-auth: INFO: Valid key received
```

### 5.6 Enregistrer l'agent (manuel)

Si pas d'authd, génère la clé sur le manager :

```sh
# Sur le manager Wazuh
/var/ossec/bin/manage_agents
# A → Ajouter agent
# E → Extraire clé pour cet agent
```

Copier la clé sur la cible AIX :

```sh
echo 'PASTE_THE_KEY_HERE' | /tools/list/wazuh/agent/bin/manage_agents -i -
```

---

## 6. Démarrage et validation

### 6.1 Démarrer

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

Le warning `Unknown module 'cis-cat'` est normal (build avec DISABLE_CISCAT).

### 6.2 Vérifier le status

```sh
/tools/list/wazuh/agent/bin/wazuh-control status
```

```
wazuh-modulesd is running...
wazuh-logcollector is running...
wazuh-syscheckd is running...
wazuh-agentd is running...
wazuh-execd is running...
```

### 6.3 Vérifier les processus AIX

```sh
ps -ef | grep wazuh- | grep -v grep
```

5 processus doivent être listés.

### 6.4 Inspecter les logs

```sh
tail -50 /tools/list/wazuh/agent/logs/ossec.log
```

Signes d'un agent sain :

```
wazuh-syscheckd: INFO: (6000): Starting daemon...
wazuh-syscheckd: INFO: (6008): File integrity monitoring scan started.
wazuh-syscheckd: INFO: (6010): File integrity monitoring scan frequency: 43200 seconds
wazuh-modulesd: INFO: Started (pid: 11534742).
wazuh-modulesd:syscollector: INFO: Module started.
wazuh-modulesd:syscollector: INFO: Starting evaluation.
wazuh-modulesd:syscollector: INFO: Evaluation finished.
sca: INFO: Module started.
wazuh-logcollector: INFO: (1950): Analyzing file: '/tools/list/wazuh/agent/logs/active-responses.log'.
wazuh-agentd: INFO: Trying to connect to server (MANAGER_IP:1514/tcp).
wazuh-agentd: INFO: (4102): Connected to the server (MANAGER_IP:1514/tcp).
```

### 6.5 Vérifier la connexion au manager

```sh
# Côté agent
grep -E "Connected|Trying|disconnect" /tools/list/wazuh/agent/logs/ossec.log | tail -5

# Côté manager (si accès)
/var/ossec/bin/agent_control -l
# Doit lister l'agent comme "Active"
```

### 6.6 Démarrer au boot AIX

L'install.sh ajoute automatiquement une entrée dans `/etc/inittab`. Vérifier :

```sh
grep wazuh /etc/inittab
# Devrait afficher: wazuh:23456789:respawn:/tools/list/wazuh/agent/bin/wazuh-control start
```

Si absent :

```sh
mkitab "wazuh:23456789:respawn:/tools/list/wazuh/agent/bin/wazuh-control start"
```

---

## 7. Désinstallation

### Niveau 1 — via uninstall.sh

```sh
cd /tmp/airgap-bundle
sh uninstall.sh
```

### Manuel

```sh
# Stop l'agent
/tools/list/wazuh/agent/bin/wazuh-control stop

# Retirer du inittab
rmitab wazuh

# Supprimer l'install dir
rm -rf /tools/list/wazuh/agent

# Supprimer users/groups
rmuser wazuh
rmgroup wazuh

# (Optionnel) supprimer le FS /tools si plus utilisé
umount /tools
rmfs /tools
```

---

## 8. Erreurs fréquentes

### A. `sha256sum: command not found` lors de vérif

**Cause** : AIX natif n'a pas `sha256sum` (commande GNU coreutils).

**Fix** : utiliser openssl à la place :
```sh
openssl dgst -sha256 wazuh-*.tar.gz
```

### B. `install.sh: tar: illegal option -- f`

**Cause** : Le shell utilise AIX tar au lieu de GNU tar.

**Fix** : assurer que /opt/freeware/bin/tar est installé et utilisable. Le install.sh
appelle explicitement `/opt/freeware/bin/tar` — si ce chemin manque :

```sh
which tar             # vérifier qu'on a un tar GNU
# Si non:
dnf install tar       # via AIX Toolbox
```

### C. Agent démarre mais ne se connecte pas au manager

**Cause** : Plusieurs possibilités :
1. Manager IP/hostname incorrect dans ossec.conf
2. Firewall AIX bloque le port 1514/tcp ou 1515/tcp (authd)
3. Agent pas enregistré (client.keys vide)

**Diagnostic** :

```sh
# Test connectivité TCP vers manager
nc -zv MANAGER_IP 1514
# Si fail: problème réseau/firewall

# Vérifier client.keys
ls -la /tools/list/wazuh/agent/etc/client.keys
cat /tools/list/wazuh/agent/etc/client.keys
# Vide = pas enregistré → relancer agent-auth

# Logs détaillés
tail -100 /tools/list/wazuh/agent/logs/ossec.log
```

### D. `wazuh-control: line 50: /opt/freeware/bin/python3: No such file or directory`

**Cause** : wazuh-control est un script qui utilise python3.

**Fix** : installer python3 via dnf ou (sur cible air-gap) via le build-kit niveau 2.

### E. FIM scan ne démarre pas / pas d'événements

**Cause** : `<syscheck>` désactivé ou frequency à 0.

**Fix** : vérifier ossec.conf :
```xml
<syscheck>
  <disabled>no</disabled>           <!-- doit être "no" -->
  <frequency>43200</frequency>      <!-- > 0 -->
  <scan_on_start>yes</scan_on_start>
  ...
</syscheck>
```

### F. `wazuh-modulesd: Unknown module 'cis-cat'`

**Cause** : Build avec `DISABLE_CISCAT=yes` mais ossec.conf a un block cis-cat.

**Fix** : c'est cosmétique. Pour silencer :
```sh
sed -i '/<cis-cat>/,/<\/cis-cat>/s/<disabled>no/<disabled>yes/' \
    /tools/list/wazuh/agent/etc/ossec.conf
```

### G. SCA policies skipped

**Cause** : SCA charge des policies Linux par défaut, incompatibles AIX.

**Fix** : créer une policy AIX-spécifique dans `/tools/list/wazuh/agent/ruleset/sca/`,
ou désactiver SCA :
```xml
<sca>
  <enabled>no</enabled>
</sca>
```

### H. L'agent occupe trop de CPU

**Cause** : FIM scan très large ou trop fréquent, ou syscollector trop bavard.

**Fix** :
- Réduire `<frequency>` syscheck (passer de 12h à 24h)
- Limiter les dirs FIM aux paths critiques
- Désactiver `<scan_on_start>yes</scan_on_start>` après premier scan

### I. `mkuser: User wazuh already exists`

**Cause** : Install précédente non nettoyée.

**Fix** : OK pour install.sh, il continue. Mais vérifier que l'UID/GID sont cohérents :
```sh
id wazuh    # noter UID/GID
ls -la /tools/list/wazuh/agent/queue/
# tous les fichiers doivent être chown wazuh:wazuh
```

### J. `0509-022 Cannot load module /tools/list/wazuh/agent/lib/libwazuhext.a`

**Cause** : Le symlink `.a → .so` manquant ou pointant nulle part.

**Fix** :
```sh
cd /tools/list/wazuh/agent/lib
ls -la libwazuhext.*
# Doit montrer: libwazuhext.a -> libwazuhext.so

# Si manquant:
for so in libwazuhext libdbsync librsync libsysinfo libsyscollector libfimdb libwazuhshared; do
    [ -e "${so}.so" ] && ln -sf "${so}.so" "${so}.a"
done
```

### K. L'install.sh demande des entrées interactives

**Cause** : Var d'env manquante ou différente sur la cible.

**Fix** : forcer toutes les vars d'env :
```sh
USER_LANGUAGE=en USER_NO_STOP=y USER_INSTALL_TYPE=agent \
USER_DIR=/tools/list/wazuh/agent USER_DELETE_DIR=y USER_CLEANINSTALL=y \
USER_AGENT_SERVER_IP=MANAGER_IP USER_ENABLE_SYSCHECK=y \
USER_ENABLE_ROOTCHECK=y USER_ENABLE_SYSCOLLECTOR=y USER_ENABLE_SCA=n \
USER_ENABLE_ACTIVE_RESPONSE=n USER_CA_STORE=n USER_AUTO_START=y \
USER_UPDATE=n USER_BINARYINSTALL=y \
sh install.sh
```

---

## Annexe : Templates ossec.conf pour AIX

### Block server minimal

```xml
<client>
  <server>
    <address>WAZUH_MANAGER_IP</address>
    <port>1514</port>
    <protocol>tcp</protocol>
  </server>
  <config-profile>aix</config-profile>
  <crypto_method>aes</crypto_method>
  <notify_time>10</notify_time>
  <time-reconnect>60</time-reconnect>
  <auto_restart>yes</auto_restart>
  <enrollment>
    <enabled>yes</enabled>
    <manager_address>WAZUH_MANAGER_IP</manager_address>
    <port>1515</port>
  </enrollment>
</client>
```

### Block syscheck AIX-specific

```xml
<syscheck>
  <disabled>no</disabled>
  <frequency>43200</frequency>
  <scan_on_start>yes</scan_on_start>

  <!-- Critical AIX paths -->
  <directories check_all="yes" report_changes="yes">/etc</directories>
  <directories check_all="yes">/usr/bin,/usr/sbin</directories>
  <directories check_all="yes">/bin,/sbin</directories>
  <directories check_all="yes">/usr/lib/security</directories>
  <directories check_all="yes">/var/security</directories>

  <!-- Ignore noisy AIX files -->
  <ignore>/etc/mnttab</ignore>
  <ignore>/etc/utmp</ignore>
  <ignore>/etc/security/lastlog</ignore>
  <ignore>/etc/security/failedlogin</ignore>
  <ignore>/var/adm/wtmp</ignore>
</syscheck>
```

### Block localfile AIX-specific

```xml
<!-- AIX syslog -->
<localfile>
  <log_format>syslog</log_format>
  <location>/var/adm/syslog/syslog.log</location>
</localfile>

<!-- AIX errpt - error report -->
<localfile>
  <log_format>command</log_format>
  <command>errpt -a -d H -T PERM -s "$(perl -e 'print scalar localtime(time-3600)')"</command>
  <frequency>3600</frequency>
  <alias>aix_errpt</alias>
</localfile>

<!-- AIX security audit (si activé) -->
<localfile>
  <log_format>full_command</log_format>
  <command>auditpr -h e -i /audit/trail | tail -100</command>
  <frequency>300</frequency>
  <alias>aix_audit</alias>
</localfile>

<!-- AIX who -->
<localfile>
  <log_format>full_command</log_format>
  <command>who</command>
  <frequency>300</frequency>
  <alias>logged_in_users</alias>
</localfile>
```

---

## Annexe : Commandes utiles

```sh
# Voir version
/tools/list/wazuh/agent/bin/wazuh-control info

# Démarrer / arrêter / restart
/tools/list/wazuh/agent/bin/wazuh-control start
/tools/list/wazuh/agent/bin/wazuh-control stop
/tools/list/wazuh/agent/bin/wazuh-control restart

# Status individuel
/tools/list/wazuh/agent/bin/wazuh-control status

# Tail logs en live
tail -f /tools/list/wazuh/agent/logs/ossec.log

# Forcer un scan FIM
kill -USR1 $(cat /tools/list/wazuh/agent/var/run/wazuh-syscheckd-*.pid)

# Lister les modules actifs
grep -E "<.+>(yes|no)</" /tools/list/wazuh/agent/etc/ossec.conf | head -20

# Tester la config (vérifie syntaxe ossec.conf)
/tools/list/wazuh/agent/bin/wazuh-agentd -t

# Voir client.keys
cat /tools/list/wazuh/agent/etc/client.keys
```

## Pour aller plus loin

- [GUIDE-01 — Build from source](./GUIDE-01-BUILD-FROM-SOURCE.md)
- [GUIDE-02 — Créer les kits](./GUIDE-02-CREATE-KITS.md)
- [GUIDE-04 — Troubleshooting général](./GUIDE-04-TROUBLESHOOTING.md)
