## Tester pendant le développement

Pour votre propre application, écrivez vos tests HTTP et base de données directement en Vala avec `ValaReborn.Testing` (`TestServer`, `TestClient`, `TestMultipartFile`, `TestWebSocket`, `TempSqliteDatabase`, `TestPostgresDatabase`) et exécutez `valareborn test` (ou ciblé : `valareborn test app -j 1`, équivalent à `meson test -C build app --print-errorlogs`). Les projets créés avec `valareborn new` incluent déjà `tests/app_test.vala`. Vérifiez aussi le parcours dans un navigateur : le code serveur, le runtime et le cache WebAssembly ne s’exécutent pas dans le même environnement.

Dans le dépôt de ValaReborn, configurez la démo et les tests selon votre [installation](/docs/installation/), puis :

```sh
meson compile -C build
meson test -C build --print-errorlogs
# Exemple ciblé sur le scénario d’intégration en Vala pur :
meson test -C build testing-integration --print-errorlogs
```

`keyed-lines` compare les vues serveur et WebAssembly sur `/preparation-parite/`
et `/liste-parite/` et vérifie l’absence d’import WASI. `tests/browser.cjs`
compare aussi le HTML avec le mode Auto dans Chromium. `core` et `authz-bulk`
exercent les filtres UTC et CSV ; `observability` contrôle les compteurs
Prometheus. Utilisez des bases PostgreSQL de test séparées pour `VR_TEST_POSTGRES`
et `VR_TEST_AUTHZ_POSTGRES`.

## Mesurer sur matériel cible (`x86_64` ou `ARM64`)

Le script `tools/measure-platform.py` mesure séparément le temps de compilation SSR et complet, le démarrage HTTP, la mémoire RSS, la suite `meson test` et le banc de charge mixte, en enregistrant l’architecture et le mode exact d’exécution (natif `x86_64`, natif `arm64`, ou émulation QEMU — jamais confondus) :

```sh
# Mesure sobre mono-thread (-j 1) incluant la construction du .deb natif :
python3 tools/measure-platform.py --jobs 1 --build-deb --benchmark=smoke
```

Les tests Meson couvrent notamment le rendu, les modèles, l’ORM composable, les migrations, l’autorisation transversale, les tâches différées, les médias, l’i18n, l’observabilité corrélée, le durcissement multi-instance, le banc de charge (`--smoke`), l’application autonome et, si la démo est activée, les formulaires et les lectures asynchrones de l’administration. Par défaut, un test réussi n’atteste pas que le déploiement Compose ou toutes les variantes PostgreSQL et Chromium ont été exécutés.

## Tests de défaillance multi-instance et banc de charge reproductible

Deux scripts permettent de reproduire localement les scénarios de résilience et les mesures de charge sur SQLite comme sur PostgreSQL :

```sh
# Scénarios multi-instance (perte SIGKILL, JobQueue concurrent, baux expirés, Redis, saturation 503/1011)
python3 tests/multi_instance_hardening.py build/valareborn-demo build/valareborn-accounts

# Banc de charge reproductible (ajouter --json pour une sortie structurée)
python3 tests/load_benchmark.py build/valareborn-demo build/valareborn-accounts
```

Pour cibler PostgreSQL, définissez `VR_BENCH_DEMO_POSTGRES` et `VR_BENCH_ACCOUNTS_POSTGRES` (ou `VR_HARDENING_DEMO_POSTGRES` / `VR_HARDENING_ACCOUNTS_POSTGRES`).

Mesures de référence relevées sur Debian 13 (trixie `amd64`, ValaReborn 1.0.0, SQLite 3.46.1 vs PostgreSQL 17.12, boucle locale) :

| Scénario | SQLite 3.46.1 | PostgreSQL 17.12 |
| --- | --- | --- |
| HTTP mixte SSR + JSON (`n=60`) | `711,7 req/s` · p50 `1,34 ms` · p95 `2,38 ms` | `703,0 req/s` · p50 `1,44 ms` · p95 `2,16 ms` |
| Circuits privés SQL (`n=30`) | `753,9 ev/s` · p50 `1,12 ms` · p95 `1,83 ms` · tx moy `864 µs` (rendu `13,0 %`) | `327,9 ev/s` · p50 `2,99 ms` · p95 `3,29 ms` · tx moy `2 135 µs` (rendu `8,5 %`) |
| `JobQueue` enfilage transactionnel (`n=25`) | `291,7 job/s` · p50 `3,47 ms` · p95 `3,90 ms` | `238,3 job/s` · p50 `4,02 ms` · p95 `4,95 ms` |
| `JobQueue` vidage travailleur (`n=25`) | `410,8 job/s` · exéc. moy `538 µs` | `600,7 job/s` · exéc. moy `250 µs` |

Ces chiffres servent de base de comparaison reproductible d’une version à l’autre ; ils ne remplacent pas un essai de capacité sur le matériel et le jeu de données de production.

### Mesures natives ARM64 (`aarch64`, ARM Neoverse-N1, matériel modeste `-j1`)

Relevées nativement (sans émulation QEMU) dans Debian 13 (trixie `arm64`, conteneur bridé `--cpus=1 --memory=900m`, `Vala 0.56.18`, `GCC 14.2.0`, `Meson 1.7.0`, `SQLite 3.46.1`, `buildtype=debugoptimized`, `jobs=1`) via `tools/measure-platform.py` :

| Mesure (`native-arm64`, `-j1`) | Valeur relevée |
| --- | --- |
| Build bibliothèque SSR seule (sans Wasm) | `42,27 s` (`setup 1,03 s` + `compile 41,23 s`) |
| Construction `valareborn_1.0.0_arm64.deb` (`release`, `-j1`) | `40,90 s` (`390 Kio`, validé sans sources dans Debian 13 vierge) |
| Build complet (démo WebAssembly + tests) | `78,14 s` (`setup 1,06 s` + `compile 77,07 s`) |
| Démarrage HTTP `valareborn-demo` (`/a-propos/` → `200`) | `36,52 ms` |
| Mémoire RSS (`valareborn-demo`, après 20 requêtes) | `11,87 Mio` (`12 156 Kio`, pic HWM identique) |
| Suite `meson test` (`-j1`, 16/16 dont `testing-integration`, `standalone-app` et `vim-plugin` avec Vim 9.1) | `90,85 s` (`0,04 s` pour `tests/app_test.vala` d’un projet généré) |
| Banc de charge mixte SQLite — HTTP SSR + JSON (`n=60`) | `956,6 req/s` · p50 `1,04 ms` · p95 `1,53 ms` |
| Banc de charge mixte SQLite — Circuits privés SQL (`n=30`) | `225,3 ev/s` · p50 `4,00 ms` · p95 `5,89 ms` · tx moy `3 750,5 µs` (rendu `2,9 %`) |
| Banc de charge mixte SQLite — `JobQueue` enfilage (`n=25`) | `181,4 job/s` · p50 `5,41 ms` · p95 `6,64 ms` |
| Banc de charge mixte SQLite — `JobQueue` vidage (`n=25`) | `103,4 job/s` · exéc. moy `2 710,8 µs` |

### Mesures natives ARM64 PostgreSQL 17 vs SQLite (`aarch64`, Debian 13, ARM Neoverse-V3)

Relevées nativement (sans émulation QEMU) sur le runner natif ARM64 (`ubuntu-24.04-arm`, 4 vCPUs **ARM Neoverse-V3**) dans un conteneur natif **Debian 13 (`trixie` `arm64`)** (`Vala 0.56.18`, `SQLite 3.46.1`, `PostgreSQL 17.12`, `buildtype=debugoptimized`) via `tests/load_benchmark.py --json` :

| Scénario (`native-arm64`, Debian 13) | SQLite 3.46.1 | PostgreSQL 17.12 |
| --- | --- | --- |
| HTTP mixte SSR + JSON (`n=60`) | `5 266,1 req/s` · p50 `0,22 ms` · p95 `0,27 ms` | `5 279,9 req/s` · p50 `0,22 ms` · p95 `0,26 ms` |
| Circuits privés SQL (`n=30`) | `1 057,1 ev/s` · p50 `0,72 ms` · p95 `3,33 ms` · tx moy `843,8 µs` (rendu `3,5 %`) | `2 050,1 ev/s` · p50 `0,45 ms` · p95 `0,55 ms` · tx moy `376,2 µs` (rendu `7,7 %`) |
| `JobQueue` enfilage transactionnel (`n=25`) | `1 029,5 job/s` · p50 `0,93 ms` · p95 `1,26 ms` | `1 228,7 job/s` · p50 `0,80 ms` · p95 `0,97 ms` |
| `JobQueue` vidage travailleur (`n=25`) | `552,0 job/s` · exéc. moy `536,6 µs` | `1 678,7 job/s` · exéc. moy `126,3 µs` |

## Valider une version du framework

Sur Linux, avec un compte non root, depuis le dépôt Git :

```sh
python3 tools/validate-release.py
```

La commande valide les fichiers suivis de `HEAD` dans un checkout temporaire. Commitez les changements à valider avant de la lancer. Utilisez un historique Git non superficiel contenant le commit de référence `67852a1` pour le scénario de migration de l’administration.

Préparez la chaîne de compilation de la démo, PostgreSQL avec ses outils serveur et client, Redis, Node.js ≥ 20 avec npm et les [dépendances Chromium de Playwright](https://playwright.dev/docs/browsers#install-system-dependencies). Préparez aussi Docker ou Podman avec Compose pour la vérification du déploiement, et l’accès au registre npm, au téléchargement Chromium et aux images de conteneurs. Le script lance ses propres services de test et n’a pas besoin des identifiants d’une base de production.

La validation couvre l’application autonome, SQLite et PostgreSQL, la migration d’une ancienne base, Redis entre deux instances, les parcours Chromium, le site de documentation et la pile Compose derrière Nginx. Les résultats sont affichés comme `RÉUSSI`, `ÉCHOUÉ` ou `IGNORÉ`. En local sans moteur de conteneurs, `--allow-missing-compose` autorise cette seule omission ; une version à distribuer doit passer sans cette option.

Pour vérifier uniquement l’archive candidate et l’application qu’elle permet de générer, préparez l’archive depuis le checkout, puis lancez :

```sh
bash tools/package-release.sh dist
(cd dist && sha256sum -c valareborn-1.11.0.tar.gz.sha256)
python3 tools/validate-release.py --archive dist/valareborn-1.11.0.tar.gz
```

Cette vérification utilise les dépendances serveur et ne requiert ni WebAssembly ni services externes.

Le job Debian de la CI construit également le `.deb`, puis exécute
`python3 tools/validate-release.py --deb /chemin/vers/paquet.deb` en root
dans un conteneur Debian 13 vierge avec Python 3. Seuls le paquet et les
scripts de test sont accessibles. Ce parcours vérifie l’installation,
le premier démarrage, l’accueil SSR, le formulaire, le conflit de port et
la recompilation après une modification.

## Vérifier un comportement dans le navigateur

Pour isoler un problème sans lancer toute la validation, ouvrez la démo et vérifiez le parcours concerné :

- **Serveur interactif** : cliquez sur un compteur, puis contrôlez l’upgrade WebSocket `/_vr/socket` et les messages dans l’onglet Réseau.
- **WebAssembly et Auto** : observez le chargement des modules `.wasm` et comparez un premier montage à un montage après mise en cache.
- **Hors connexion** : ouvrez `/offline/`, attendez l’activation du service worker, puis rechargez en mode hors ligne.
- **Administration et tests PostgreSQL** : utilisez une base de test isolée. Ne lancez pas les scénarios de migration sur une base qui contient de vraies données.
