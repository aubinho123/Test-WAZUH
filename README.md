# Wazuh Agent 4.14.4 — AIX 7.2 TL5 POWER9 — Kits & Guides

Suite de livrables permettant de **builder, packager et déployer** l'agent Wazuh
sur AIX 7.2 TL5 (POWER9) en environnement **air-gap** (sans accès internet sur la cible).

## Contenu de ce répertoire

| Fichier | Description |
|---|---|
| `wazuh-agent-4.14.4-aix72ppc-airgap.tar.gz` | **Kit Niveau 1** — bundle install (29 MB) |
| `wazuh-build-kit-4.14.4-aix72ppc.tar.gz` | **Kit Niveau 2** — build-kit complet (518 MB) |
| `GUIDE-01-BUILD-FROM-SOURCE.md` | Comment compiler Wazuh from source sur AIX 7.2 |
| `GUIDE-02-CREATE-KITS.md` | Comment fabriquer les deux kits depuis un build réussi |
| `GUIDE-03-DEPLOY-AIRGAP.md` | Comment utiliser un kit sur une cible air-gap |
| `GUIDE-04-TROUBLESHOOTING.md` | Erreurs fréquentes + solutions |
| `README.md` | Ce fichier |

## SHA256

```
eb086fc21fb896e79745a6b88968a1c6e0c6bece04634b7d5e2ebe904f607408  wazuh-agent-4.14.4-aix72ppc-airgap.tar.gz
138a5e4120aad1725d124459e9c4746d157f517e42d52b45e7d4aa9e9c46d163  wazuh-build-kit-4.14.4-aix72ppc.tar.gz
```

## Quel kit choisir ?

```
┌──────────────────────────────────────────────────────────────────────┐
│                                                                      │
│  Quelle est ta situation ?                                           │
│                                                                      │
│  ┌─────────────────────────────────────────────────────────────┐     │
│  │ Cible identique au build (AIX 7.2 TL5 POWER9, mêmes libs) ? │     │
│  │ Veut-on l'install la plus rapide (~30s) ?                   │     │
│  │                                                             │     │
│  │           OUI ────────────► KIT NIVEAU 1 (29 MB)            │     │
│  │                                                             │     │
│  │   ./install.sh → tout est compilé, juste à copier           │     │
│  └─────────────────────────────────────────────────────────────┘     │
│                                                                      │
│  ┌─────────────────────────────────────────────────────────────┐     │
│  │ Veux-on re-compiler from source sur la cible (audit code) ? │     │
│  │ Cible légèrement différente ? Compliance "from source" ?    │     │
│  │                                                             │     │
│  │           OUI ────────────► KIT NIVEAU 2 (518 MB)           │     │
│  │                                                             │     │
│  │   bootstrap → recompile → install (30-60 min)               │     │
│  └─────────────────────────────────────────────────────────────┘     │
│                                                                      │
└──────────────────────────────────────────────────────────────────────┘
```

## Quick start

### Déploiement rapide (Niveau 1)

```sh
# Copier le bundle sur la cible
scp wazuh-agent-4.14.4-aix72ppc-airgap.tar.gz root@aix-cible:/tmp/

# Sur la cible (en root)
cd /tmp
tar -xzf wazuh-agent-4.14.4-aix72ppc-airgap.tar.gz
cd airgap-bundle
sh install.sh

# Configurer le manager
vi /tools/list/wazuh/agent/etc/ossec.conf
# → modifier <server><address>MANAGER_IP</address>

# Enregistrer + démarrer
/tools/list/wazuh/agent/bin/agent-auth -m MANAGER_IP
/tools/list/wazuh/agent/bin/wazuh-control start
```

### Build complet from source (Niveau 2)

```sh
# Copier le build-kit sur la cible
scp wazuh-build-kit-4.14.4-aix72ppc.tar.gz root@aix-cible:/tmp/

# Sur la cible (en root, sur AIX 7.2 TL5)
cd /tmp
tar -xzf wazuh-build-kit-4.14.4-aix72ppc.tar.gz
cd build-kit

# 1. Installer toolchain (15-20 min)
sh scripts/bootstrap-build-env.sh

# 2. Compiler + installer (30-60 min)
sh scripts/build-agent.sh
```

## Versions

- **Wazuh** : 4.14.4 (rc2) depuis `github.com/wazuh/wazuh` tag `v4.14.4`
- **AIX** : 7200-05-11-2546 (TL5 SP11)
- **Architecture** : POWER9 (s922)
- **GCC** : 13.3.0 (AIX Toolbox)
- **CMake** : 4.2.0
- **Python** : 3.12.13
- **OpenSSL** : 3.0.16

## Crédits

Build réalisé sur IBM Cloud Power Virtual Server (Frankfurt eu-de-1) le 28 mai 2026,
en partant d'une AIX 7.2 TL5 vanilla (image `7200-05-11`).

## Licence

Le code Wazuh est sous GPLv2. Voir `payload/LICENSE` après extraction du kit niveau 1.
