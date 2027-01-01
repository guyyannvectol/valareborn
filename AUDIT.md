# Audit technique de ValaReborn 1.10.0 — 1er janvier 2027

**Décision :** socle crédible pour une application métier Vala à périmètre
maîtrisé. Déploiement critique conditionné à la qualification de l’application,
de ses données, de ses contrôles d’accès et de ses objectifs de reprise.
**Un défaut confirmé bloque l’utilisation du compteur HTTP Prometheus**
pour les alertes et le dimensionnement. Les suites vertes ne le détectent pas.

Voir [comparaison avec Django 6.1.4 et Blazor 11](AUDIT-DJANGO-BLAZOR.md),
[dette et reproduction](TECHNICAL-DEBT.md), [feuille de route](ROADMAP.md),
[jalon proposé](NEXT-MILESTONE.md) et [contrats 1.x](COMPATIBILITY.md).
Cet audit documentaire ne change ni comportement ni version.

## 1. Référence et méthode

État initial propre, `main` et `origin/main` à `aba191f`, après fusion
de la [PR 52](https://github.com/guyyannvectol/valareborn/pull/52) par
`4fbe836`. `git ls-remote` : objet du tag annoté `c917afb`, cible
`aba191f`, branche `feat/release-candidate` à `9aeabc6`. `VERSION`,
Meson, paquet et [dernière publication GitHub](https://github.com/guyyannvectol/valareborn/releases/tag/v1.10.0)
concordent. Les liens de branche peuvent évoluer ; les lignes citées se
rapportent à la [révision auditée](https://github.com/guyyannvectol/valareborn/tree/aba191f).

Inventaire de tous les modules de `src/`, signatures générées, cibles
Meson, exemples et scénarios ; examen ciblé des chemins d’exécution,
conditions de sélection des tests, outils, éditeurs, déploiement et guides.
Les 144 lignes fonctionnelles de la comparaison sont des cas distincts,
sans pondération ni pourcentage de parité. Une preuve locale vaut pour le
chemin parcouru. Une classe publique ou une cible verte ne valide pas
toutes les combinaisons. Pas de certification de sécurité, de revue ligne
par ligne indépendante, ni de preuve de compatibilité binaire universelle.

### Publication et disponibilité revérifiées

| Objet | Résultat et portée |
|---|---|
| GitHub Releases | Huit fichiers téléchargés : `.deb` amd64 et arm64, archive source, VSIX Pages 1.5.0 et quatre `.sha256`. Huit digests SHA-256 conformes aux métadonnées GitHub et quatre contrôles `sha256sum -c` réussis. Ceci contrôle l’intégrité par rapport à cette source. |
| Site public | GET des 22 URL de [sitemap.xml](https://valareborn.com/sitemap.xml) : 22 réponses 200 sans redirection ; accueil en 1.10.0 et [guide éditeurs](https://valareborn.com/docs/editeurs/) mentionnant 1.5.0. Aucun déploiement effectué. Une réponse 200 ne prouve pas l’identité du commit servi. |
| [Actions 53160040570](https://github.com/guyyannvectol/valareborn/actions/runs/53160040570) | Dernier run de publication sur `aba191f` : succès. Six jobs réussis, deux ignorés (QEMU et publication autonome Pages). Le VSIX appartient à la publication du framework. Aucune conclusion sur une place de marché. |
| Historique | Run `53158803268` vert sur `a794bca` après les échecs `53157630387` et `53152798046`. La lecture après libération corrigée concernait `tests/testing_integration.vala:515-525`. |
| API | `build/valareborn.vapi` : 1 082 lignes, identique par `cmp` à la VAPI extraite du paquet amd64 publié. Aucun type SQLite, PostgreSQL, OpenSSL ou JSON-GLib exposé. `src/valareborn.deps:1-2` et `meson.build:3-11,36-40` : `gio-2.0`, `libsoup-3.0`. |

La bibliothèque est statique. Le `.pc` installé et les dépendances Debian
incluent aussi SQLite, libpq, libcrypto et JSON-GLib pour construire et lier
l’application (`meson.build:126-144`, `tools/package-deb.sh:29-55`).
PostgreSQL facultatif comme **serveur** ne rend pas libpq facultative au
build. La stabilité de toute la VAPI, des commandes et de la syntaxe
documentée est un engagement SemVer. Comparer les signatures historiques,
les appels existants et les formats persistés reste nécessaire avant chaque
publication. L’identité avec le paquet 1.10 contrôle une seule version.

## 2. Vérifications exécutées

Dans l’ordre demandé, sur Debian 13 amd64 :

```sh
CCACHE_DISABLE=1 meson compile -C build
PATH="$HOME/.local/bin:$PATH" CCACHE_DISABLE=1 meson test -C build --num-processes 2 --print-errorlogs
(cd editors/vscodium && npm test)
(cd site && CCACHE_DISABLE=1 npm run build)
```

| Vérification locale | Résultat |
|---|---|
| Compilation et seconde construction propre par `measure-platform.py` | Succès ; aucun avertissement **valac** relevé pour `src/`, `examples/`, `tests/`. GCC signale entre autres `-Wformat` dans `src/observability.vala:260`, reproduit dans les deux builds propres SSR et complet. |
| Meson par défaut | **18/18** cibles, zéro cible ignorée. SQLite, migrations, comptes, pilote, pool et saturation, formulaires, autorisations, jobs, médias, i18n, métriques, reprise, charge courte, clés/parité Node, liaison async, starter, dev, Vim et LSP. Seconde suite propre réussie. |
| Éditeur et site | Pages 1.5.0 : 16 tests Python et `test/vls-stop.cjs` réussis. `test/test_vsix.py` et `npm run test:codium -- /chemin/du.vsix` réussis sur le VSIX téléchargé, sans puis avec `VR_TEST_VLS=1`, profils temporaires hors Meson. CLI extraite 1.10.0, outils et VAPI installés sur l’hôte pour ces deux essais. Export local : 21 chapitres, navigation, ancres, sitemap et signatures contrôlés. |
| PostgreSQL 17.12 | Serveur temporaire par socket Unix privé via `tools/validate-release.py:206-225`. Neuf cibles réussies (`core`, `async-admin`, `authz-bulk`, `jobs-media-i18n`, `observability`, `migration-proposals`, `public-accounts`, `multi-instance-hardening`, `load-benchmark`) puis `pilot-metrics` sur base distincte. Sélection et variables de `tools/validate-release.py:464-484`, deux processus maximum. |
| Redis local | Fonctions de validation `tools/validate-release.py:227-278` : cache et quotas avec port explicitement renseigné, diffusion entre processus. `tests/multi_instance_hardening.py:405-480` exerce aussi perte d’instance et indisponibilité Redis. |
| Chromium | `tools/validate-release.py:289-307` appelé avec Playwright Core 1.65.1 en répertoire temporaire et Chromium déjà en cache. Parcours comptes, `tests/browser.cjs` : SSR, Auto froid/chaud, rechargement de page, clés, parité Server/Wasm, formulaire, export et hors ligne réussis. |
| Projet Debian | La CLI système est **1.0.0**. Paquet amd64 1.10 extrait avec `dpkg-deb -x`, `new mon-app` avec sa CLI, fichiers du paquet montés dans un espace Bubblewrap isolé, `/home` masqué. `tests/standalone_app.py:55` avec `cli="valareborn", reload=True` réussi ; pkg-config 1.10.0, bibliothèque `/usr/lib/x86_64-linux-gnu/libvalareborn.a`, aucun `subprojects/` créé. Hôte déjà outillé ; installation vierge couverte par la CI. |

### Établi par la CI existante, sans nouvelle exécution locale équivalente

- Jobs natifs amd64 et arm64 de paquet Debian 13, installation sans sources
  ni Git, Clang, `wasm-ld` ou libc WASI, `doctor`, `check`, test applicatif,
  serveur et rechargement (`tools/validate-release.py:139-198`).
  Parcours `sudo apt install ./valareborn_1.10.0_amd64.deb`, `valareborn new
  mon-app`, `cd mon-app`, `valareborn run` cohérent. Le parcours sous-projet
  reste prioritaire s’il existe (`tools/valareborn:33-48`).
- Validation ARM64 native sur `ubuntu-24.04-arm`, banc mixte Debian 13
  avec PostgreSQL 17, paquet et starter (`.github/workflows/release-ci.yml:69-195,221-313`).
  Aucune émulation comptée, aucune nouvelle mesure ARM locale.
- Validation complète avec Compose/Nginx, affinité et bascule, archive,
  migration historique et mise à niveau du paquet 0.13.0 sur amd64.
  Vérification de l’état des jobs et de leurs étapes via l’API Actions ;
  les logs complets de chaque assertion n’ont pas été réanalysés.

**Tests présents non rejoués séparément** : installation `apt` vierge,
`tests/installed-starter.cjs`, `tests/multi-instance.cjs` derrière Compose,
`tests/admin.py` avec ancienne démo, `tests/debian-migration-upgrade.sh`,
variante `dev` CSS/état Wasm de `tests/browser.cjs:573` qui modifie
temporairement les sources de démo, validation de l’archive extraite et branche PostgreSQL facultative de
`testing-integration`. **Couverture non établie** : campagnes mémoire longues,
lecteurs d’écran, Firefox/WebKit, restauration complète avec fichiers et
secrets, charge soutenue et production réelle. Les tests de migration,
de coupure et de saturation ciblés ne couvrent pas ces scénarios.

## 3. Mesures locales et limites

Une exécution par protocole, poste partagé AMD Ryzen 5 PRO 2500U, 8 CPU
logiques, 31 001 Mio, valac 0.56.18, GCC 14.2, Meson 1.7.0, Ninja 1.12.1,
SQLite 3.46.1. Aucune mesure Django ou Blazor. Aucun résultat de capacité
contractuelle déduit des tests fonctionnels.

```sh
PATH="$HOME/.local/bin:$PATH" CCACHE_DISABLE=1 python3 -B tools/measure-platform.py -j 2 --benchmark full --json
```

Construction propre `debugoptimized` (`tools/measure-platform.py:246-328`) :
SSR bibliothèque seule **22,504 s** de compilation, 23,642 s avec setup ;
démo, Wasm et tests **59,213 s**, 60,312 s avec setup. Suite 83,028 s.
Premier HTTP 200 sur `/a-propos/` à **47,57 ms** (sondage par pas de 10 ms,
`tools/measure-platform.py:134-190`). RSS après démarrage et après 20 GET
séquentiels **14 792 Kio** ; même pic observé. Repos prolongé et RSS sous
charge : non mesuré. Les exécutables du build local distinct `debug`, avec
symboles, font 4 406 000 octets (démo) et 3 263 408 (comptes).

### Deux passages du même banc sur les mêmes exécutables `debug`

`python3 -B tests/load_benchmark.py build/valareborn-demo build/valareborn-accounts --json`
sans variables de services puis avec `VR_BENCH_DEMO_POSTGRES` et
`VR_BENCH_ACCOUNTS_POSTGRES` pointant sur deux bases temporaires vides du
même serveur local. Sans Redis ni proxy. 60 GET alternant
`/api/demo/projets/atlas/` et `/i18n/?count=2`, 25 enfilements puis 30
événements privés. Travailleurs/file démo 4/64, comptes 2/16
(`tests/load_benchmark.py:45-90,149-169,215-235`).

| Mesure | SQLite | PostgreSQL 17 |
|---|---:|---:|
| GET/s ; p50 / p95 en ms | 1 166 ; 0,82 / 1,37 | 949,8 ; 1,10 / 1,42 |
| Enfilements/s ; p50 / p95 en ms | 357,4 ; 2,77 / 3,09 | 398 ; 2,28 / 3,40 |
| Événements privés/s ; p50 / p95 en ms | 1 601,7 ; 0,57 / 0,71 | 542,7 ; 1,67 / 2,08 |
| Transaction privée moyenne en µs ; part du rendu | 424,4 ; 18,4 % | 1 378,6 ; 6,7 % |

Ces courtes séries séquentielles ne classent pas les moteurs. Les GET ne
constituent pas un microbenchmark SQL. Le banc propre `debugoptimized`
renvoie séparément 1 082 GET/s sur SQLite. Variance inter-séries et p99 de
ce banc : non mesuré.

Contrôle supplémentaire pendant la suite, charge ambiante non maîtrisée :
démo `debug`, base SQLite temporaire, `VR_DB_METRICS=1`, loopback, après
une collecte, 500 `urllib.request.urlopen(url + "/").read()` successifs,
`time.perf_counter` autour de chaque requête, rangs triés 250, 475, 495 :
**597,1 GET/s**, p50 **1,49**, p95 **2,21**, p99 **6,58 ms**. Chronométrage
client indépendant du compteur défectueux. Aucune comparaison avec le banc
mixte. Nombre maximal de clients simultanés, coût des circuits privés ou
Redis, effet isolé du pool ou de Redis, impact TLS, matériel contraint
1 CPU/900 Mio et performance ARM64 pendant cette session : **non mesuré**.

### Mémoire des connexions ordinaires

Trois processus successifs de la démo `debug` sur bases SQLite neuves, sans
Redis, `VR_DB_METRICS=1`. Garder ouverts avec `contextlib.ExitStack` les
`render_socket` de `tests/async_admin.py:146` sur `/sans-prerendu/`. Pour
chaque nouveau compteur, envoyer `id:1` et lire une réponse avant d’ouvrir
le suivant. Vérifier la jauge `vr_circuits_active`, relever le RSS serveur
via `tools/measure-platform.py:82` aux quatre paliers :

| Circuits actifs | 0 | 16 | 64 | 128 |
|---|---:|---:|---:|---:|
| Série 1, Kio | 15 308 | 15 376 | 15 676 | 16 160 |
| Série 2, Kio | 15 280 | 15 348 | 15 652 | 16 136 |
| Série 3, Kio | 15 376 | 15 444 | 15 748 | 16 232 |

Entre 16 et 128 : `(RSS128 − RSS16) / 112` donne **7,00 à 7,04 Kio**
supplémentaires par connexion sur ce compteur minimal. Estimation incluant
allocateur et socket côté processus, hors mémoire noyau et client. Les 128
connexions restent ouvertes ensemble, les événements sont séquentiels.
Ce relevé ne prédit pas la capacité d’une application métier.

### Poids navigateur

Octets bruts / gzip indicatif (`zlib.gzipSync`, Node 20.19.2), fichiers
`build/*.wasm`, données `GLib.Base64.decode` reconstituées par concaténation
des littéraux des trois `.vala` générés et `web/runtime.js` :

| Objet | Brut | gzip |
|---|---:|---:|
| counter | 272 | 239 |
| local_list | 13 966 | 5 789 |
| declarative_list | 22 623 | 8 617 |
| preparation_parity | 25 763 | 8 468 |
| filtered_list_parity | 31 939 | 11 008 |
| runtime.js | 29 150 | 7 544 |

`WebAssembly.Module.imports` vide sur les cinq modules. Compression effective
par le serveur, compilation navigateur, premier événement et consommation de
plusieurs instances : non mesuré.

## 4. Décisions pour la production

**Forces vérifiées.** Le starter combine pages `.vr`, compilation native,
SQLite et tests sans chaîne Wasm. Le même dépôt fournit composants et outils
métier : ORM composable, jointures et chargement groupé, migrations de données
réversibles, recherche plein texte portable, actions atomiques, comptes
séparés, file SQL durable, médias privés et reprise SQL avec contrôle de
révision. Le navigateur choisit l’hôte Auto au montage. La reprise publique
Redis est réservée à l’état public sérialisable. Le format texte des modules
et leur faible poids observé offrent une voie de calcul local ciblée.

**À corriger dans les descriptions.** `README.md:70-73` décrit un ancien
sous-ensemble Wasm ; `README.md:1083-1095` documente la 1.0 et peut induire
en erreur sur le statut privé, stable depuis 1.7. L’ancien audit bornait
les expressions aux groupes plats ; `RELEASE-NOTES.md:27-43` et les tests
confirment les parenthèses et int32. Les noms génériques `vr_auth_*` et
`vr_public_accounts_*` de `COMPATIBILITY.md` ne suffisent pas pour préparer
une sauvegarde : voir notamment `vr_accounts`, `vr_permissions`, `vr_sessions`
(`src/auth.vala:55-65`) et `vr_public_sessions`. Le contrat documenté
des en-têtes transmis doit distinguer liste explicite et options historiques.

**Sécurité, trois niveaux de preuve :**

1. Tests ciblés : contrôles de session, refus CSRF, politiques par objet,
   CORS, proxys, quotas, révocation, fermeture et conflits de circuits.
   Références dans la matrice. Une route personnalisée doit demander ses
   propres contrôles. `AccessPolicy.guard_route` appelle `can` ; pour une
   contrainte SQL par enregistrement, vérifier aussi la portée appropriée
   (`src/authorization.vala:125-158`).
2. Pratiques constatées : dérivation via OpenSSL, jetons de session hachés,
   valeurs liées en SQL, échappement des interpolations, journaux corrélés.
   Configurer l’origine, TLS, les pairs approuvés et les limites en amont,
   isoler Redis et les métriques, protéger secrets, sauvegardes et journaux.
   `compose.yaml` fournit un socle local ; prévoir stockage partagé des
   médias, sauvegarde PostgreSQL indépendante, restauration et rotation.
3. Revue indépendante requise pour un usage sensible : séparation des
   organisations, droits effectifs sur chaque voie, confidentialité des
   journaux, cycle des identités, gestion des clés et conformité. MFA et
   fédération à déléguer à des solutions éprouvées lorsque requises.
   Aucun test offensif ni accès administratif au site de production.

**Ordre de traitement :** corriger le compteur, vérifier la confiance proxy,
qualifier blocages et mémoire, prouver la restauration, tester la compatibilité,
puis traiter les droits d’équipe. Les détails d’exécution et exclusions sont
répartis entre [dette](TECHNICAL-DEBT.md) et [prochain jalon](NEXT-MILESTONE.md).
