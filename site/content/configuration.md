## Commandes de la CLI `valareborn`

La CLI installée par le paquet Debian (ou exécutée via `tools/valareborn`) pilote tout le cycle de vie d’une application SSR/interactive sans manipuler directement Meson :

| Commande | Action |
| --- | --- |
| `valareborn new DOSSIER` | Génère une nouvelle application (`pages/*.vr`, `main.vala`, `tests/app_test.vala`, `meson.build`). |
| `valareborn run [--no-reload]` | Configure `build/` si besoin, compile et démarre le serveur avec rechargement automatique WebSocket. |
| `valareborn test [NOM ...] [-j N]` | Prépare `build/` si absent, compile et exécute `meson test --print-errorlogs` (ciblé et borné en `-j N`). |
| `valareborn check [FICHIERS ...]` | Valide les pages `.vr` du projet via `pages.py --check` sans lancer de build ni Wasm. |
| `valareborn add-page NOM [--route /chemin/] [--mode MODE] [--title "Titre"]` | Crée un squelette `pages/NOM.vr`, met à jour `meson.build` et indique la ligne `register (app);` pour `main.vala`. |
| `valareborn makemigrations PREVIOUS CURRENT [OPTIONS]` | Propose, vérifie (`--check`) ou prévisualise (`--plan`, `--reversible`) une migration SQL à partir de deux instantanés de modèles. |
| `valareborn vim-path` | Affiche le chemin du plugin Vim/Neovim installé (`/usr/share/valareborn/vim` sur Debian 13). |
| `valareborn doctor [--json]` | Vérifie l’environnement local (socle SSR requis, éditeurs Vim/Neovim/LSP, chaîne WebAssembly et services PostgreSQL/Redis facultatifs). |

## Commandes de la démonstration

Les commandes ci-dessous appartiennent à `./build/valareborn-demo`. Une application qui utilise la bibliothèque définit ses propres commandes.

| Commande | Action |
| --- | --- |
| `serve` (ou aucun argument) | Migre la base de démo, puis lance le serveur. |
| `dev` | Lance l’observateur Python et le serveur local de développement. |
| `migrate` | Applique les migrations et quitte. |
| `export DOSSIER` | Écrit les routes exportables et leurs assets, sans initialiser la base. |
| `account bootstrap IDENTIFIANT` | Crée le superutilisateur. Mot de passe sur stdin. |
| `account create IDENTIFIANT` | Crée un compte sans permission. Mot de passe sur stdin. |
| `account grant IDENTIFIANT PERMISSION` | Attribue une permission. |
| `account revoke IDENTIFIANT PERMISSION` | Retire une permission. |

## Variables de l’application

| Variable | Effet |
| --- | --- |
| `PORT` | Port de l’application, 8080 par défaut pour `serve`, 8082 pour `dev`. |
| `VR_BIND_ALL` | `1` pour écouter sur toutes les interfaces en `serve`. |
| `VR_ORIGIN` | Origine publique exacte quand un proxy relaie les requêtes. Ignorée en `dev`. |
| `VR_TRUSTED_PROXIES` | Démo : `loopback` ou IP/CIDR séparés par des virgules. Vide ou absent : configuration inchangée. Une entrée invalide bloque le démarrage. |
| `VR_INSTANCE_ID` | Identifiant facultatif préfixant les tickets de rendu en `serve` ; 1 à 32 caractères parmi `a-z`, `0-9`, `_`, `-`, dont le premier alphanumérique. `compose.multi.yaml` le fixe pour chaque instance. |
| `VR_SQLITE` | Chemin du fichier SQLite (par défaut `valareborn.db`). |
| `VR_DATABASE_URL` | DSN libpq non vide : sélectionne PostgreSQL au lieu de SQLite. |
| `VR_REDIS_HOST` | Hôte Redis ; absent ou vide, la démo diffuse les messages localement. |
| `VR_REDIS_PORT` | Port Redis (6379 par défaut). |
| `VR_DB_WORKERS` | Threads SQL et connexions persistantes au maximum pour les listes et la connexion admin (4 par défaut, de 1 à 64, par processus de démo). |
| `VR_DB_QUEUE` | Places en attente des travaux SQL (64 par défaut, de 0 à 4 096). File pleine : `503` et `Retry-After: 1`. |
| `VR_DB_METRICS` | `1` expose les métriques Prometheus de la démo : point unifié `/_demo/metrics` (HTTP, circuits, pool SQL et `JobQueue`), `/_demo/db-metrics` et `/_demo/job-metrics` ; réserver l’accès à la supervision. |
| `VR_LOG_FILE` | Chemin d’un fichier recevant les journaux structurés JSON (`StructuredLogger`) corrélés par `X-Request-ID`. |
| `VR_LOG_JSON` | `1` active l’écriture des journaux structurés JSON sur `stderr` quand `VR_LOG_FILE` n’est pas défini. |
| `VR_LOG_LEVEL` | Niveau minimal des journaux structurés (`debug`, `info`, `warn`, `error` ; `info` par défaut). |
| `VR_WORKER_ID` | Identifiant du travailleur `JobQueue` dans la démo (`VR_INSTANCE_ID` ou `demo-worker` par défaut). |
| `VR_JOB_POLL_MS` | Intervalle de scrutation non bloquante en millisecondes (`>= 10`) pour activer le traitement en arrière-plan de `JobQueue` dans la démo. |
| `VR_MEDIA_DIR` | Répertoire racine du stockage `LocalMediaBackend` dans la démo (`valareborn-media` à côté de la base par défaut). |

## Variables Docker Compose et option Meson

- `POSTGRES_PASSWORD` : mot de passe requis par la stack Compose. Celle-ci le transmet notamment à libpq via `PGPASSWORD`.
- `VR_HTTP_PORT` : port HTTP publié en boucle locale par le conteneur Nginx (8080 par défaut).
- `wasi_sysroot` : option Meson pour les en-têtes et bibliothèques `wasm32-wasi`, `/usr` par défaut. À définir avec `meson setup build -Dwasi_sysroot=/chemin` ou `meson configure build -Dwasi_sysroot=/chemin`.
- `demo` et `tests` : options Meson `auto`, `enabled` ou `disabled`. Pour une bibliothèque serveur seule, configurez `-Ddemo=disabled -Dtests=disabled`.
- `site` : option Meson booléenne qui compile l’exporteur du site de documentation. Désactivée par défaut.
