# Dette technique — ValaReborn 1.10.0

Constats sur `aba191f`. Les corrections ci-dessous restent à faire. Les
priorités portent sur des usages précis ; voir [mesures et provenance](AUDIT.md).

## P0 pour le pilotage par métriques : compteur HTTP erroné

`src/observability.vala:235-264` stocke des `uint64?` dans une table.
Avec valac 0.56.18 et GCC 14.2, l’argument variadique de `append_printf`
est un `guint64 *` pour un format entier `%lu` (avertissement `-Wformat`,
ligne 260 ; C du build local, `build/libvalareborn.a.p/src/observability.c:2539`).
La valeur observée pour GET/200 est de l’ordre de 10¹³ dès le démarrage.
Sur 500 lectures supplémentaires de `/` et une collecte, le delta observé
est **924 704**. Les adresses numériques ne doivent pas être publiées.
Restreindre l’export aux collecteurs autorisés ; exclure cette série des
calculs de débit, d’erreur et d’alertes avant correction. Aucun constat
équivalent établi sur les compteurs du limiteur.

Reproduction fonctionnelle locale : répertoire temporaire, démo compilée,
`PORT` libre, `VR_SQLITE` neuf, `VR_DB_METRICS=1`, sans DSN ni Redis.
Lire `/_demo/metrics`, effectuer N GET réussis, relire. Tenir compte de la
collecte elle-même si elle est comptée une fois la réponse finie. Pour une
assertion déterministe, utiliser un statut distinct de celui de la collecte
et attendre la fin des réponses. Tester aussi directement `format_metrics`
hors HTTP, compte initial, +1, +N, stabilité sans trafic, plusieurs statuts.
`tests/observability.vala:156-157` et `tests/core.vala:2978` vérifient la
présence de la série. Imposer une valeur numérique exacte et matérialiser
un entier non nullable avant formatage. Examiner les autres appels variadiques
et bloquer les nouveaux diagnostics de format sur les deux architectures.
Séparer ce contrôle des avertissements automatiques du C généré.

## P1 — Frontières d’exécution et de confiance

| Chemin observé | Conséquence possible | Épreuve à ajouter avant évolution |
|---|---|---|
| `src/rate_limit.vala:68,211-229`, `src/channels.vala:122-185` : connexion et échanges Redis synchrones pour le quota ; `src/admin_auth.vala:108` sur le chemin de connexion | Un Redis lent peut retarder une route indépendante ; le refus par défaut sur erreur ne supprime pas le délai | Mesurer latence d’une route témoin et retard du MainContext pendant panne et reprise locales ; borner concurrence et délai. Conserver `check` synchrone ; une API asynchrone additive exige une mineure. |
| `examples/demo.vala:624-633,889-907`, `src/jobs.vala:622-629` : session SQL et statistiques de file dans des callbacks HTTP | La présence du pool ne garantit pas que toutes les routes l’utilisent | Séparer collecte lente et rendu, comparer trajet direct et délégué sous contention ; vérifier 503, Retry-After, conservation de saisie et délais. |
| `src/database_executor.vala:76-113,154-184,246-300,332-385` : pair par travailleur, retour par source GLib ; `src/database.vala:493-520` réinitialise dont `DISCARD ALL` PostgreSQL | Coût par travail et risque de réponse tardive lors de déconnexion ; retirer un travail en attente ne garantit pas l’interruption d’une requête SQL en vol | Tester contexte non global, file pleine, abandon avant et après démarrage, fermeture, transaction échouée puis réutilisation et état de session propre. Chronométrer la remise à zéro avant toute optimisation. |
| `src/security_headers.vala:23-27,72-85`, `src/rate_limit.vala:97-113`, `src/application.vala:624-628` | Trois décisions de confiance distinctes. `strict` active par défaut la lecture du protocole transmis hors liste explicite. La description `site/content/api.md:145` est trop catégorique pour HSTS. | Matrice HTTPS direct, pair approuvé ou non, plusieurs sauts et en-têtes absents ; distinguer HSTS, cookie Secure et identité de quota. Fixer la même liste sur chaque consommateur, réécrire les en-têtes en bordure, désactiver les options historiques inutiles. |
| `src/media.vala:53-58,97-145,205-216`, `compose.yaml:1-38` | I/O synchrones sur `Bytes`, volume PostgreSQL seul ; plusieurs instances ne partagent pas automatiquement les fichiers locaux | Restaurer fichiers et SQL ensemble, simuler écriture interrompue et orphelins, vérifier accès depuis les deux instances. Ne pas brancher S3 bloquant sur la boucle. |
| `src/jobs.vala:251,292-365,484-500` | Après expiration du bail, un effet externe peut être répété même avec une clé d’enfilement unique | Arrêt après effet avant acquittement, traitement plus long que le bail, preuve d’idempotence chez le destinataire et métrique des tâches mortes. |

### Mémoire, propriété et annulation

Le correctif `a794bca` maintient `page_body` en vie pendant le parcours de
`MatchInfo` (`tests/testing_integration.vala:515-519`). Un getter qui
renvoie une copie peut détruire le temporaire en fin d’expression ; conserver
le propriétaire jusqu’au dernier `fetch`. Même discipline pour `unowned`
sur `Row.get` (`src/database.vala:20`), `FormResult.raw` (`src/forms.vala:274`)
et les vues sur `Bytes`. Copier avant passage asynchrone si le propriétaire
peut disparaître. Aucun autre défaut mémoire déduit de ces seules signatures.

Vérifier sur build de diagnostic Meson ASan/UBSan, avec symboles, GLib
fatal sur les diagnostics pertinents et répétitions de `testing-integration`,
`keyed-lines`, `async-binding`, coupure pendant transaction et arrêt du
travailleur. Isoler les rapports des bibliothèques. Examiner en C les
transferts `owned`, délégués, `destroy_notify`, chaînes temporaires et
liaisons empruntées. `src/render.vala:318-328` déconnecte le signal au
démontage ; exercer aussi échec de montage, fermeture avant fin de
`on_mount_async` et 1 000 cycles. Compter objets vivants, sources, descripteurs,
fils et RSS après stabilisation. Surveiller les cycles application → handler
→ application et socket → fermeture → socket avant de conclure à une fuite.
Vérifier `free` côté JS sur sortie normale et exception (`web/runtime.js:78-134`).
Ces campagnes de diagnostic restent à exécuter.

## Découpage progressif, série 1.x

Tailles en lignes (`wc -l` sur la révision). Chaque étape doit pouvoir
être annulée indépendamment ; figer les sorties observables avant extraction.

1. **Tests et CI** : `tests/core.vala` (4 591) réunit ORM, rendu, sécurité,
   temps réel et services. Extraire par domaine sous les mêmes chemins GLib
   et conserver l’isolation des bases. `tools/validate-release.py` (528)
   et `.github/workflows/release-ci.yml` (540) répètent listes PostgreSQL,
   versions navigateur et contrôles de paquet. Centraliser les sélections,
   lister les prérequis effectivement présents, archiver les logs complets
   et un diff de VAPI par tag. Le succès Meson d’une cible n’implique pas
   chaque branche conditionnelle (`tests/multi_instance_hardening.py:405`,
   `tests/vr_lsp.py:291,386,468`). Ne jamais convertir un service absent en
   validation réussie dans un job qui l’exige.
2. **Données** : `src/database.vala` (2 095) contient pilotes, migrations,
   champs, filtres, compilation SQL et CRUD. Extraire d’abord les types de
   schéma puis le compilateur de requêtes interne ; conserver `Database`,
   `Model` et ordre des paramètres. `src/model_snapshot.vala:6`,
   `src/column_change.vala:25` et `tools/valareborn:676-1171` doivent partager
   des jeux de snapshots et d’opérations de référence, y compris les refus
   de conversion. Comparer plans, résultats et rollback sur bases peuplées.
3. **Admin** : `src/admin.vala` (1 385) mêle collecte HTTP, autorisation,
   requêtes, HTML, CSV, audit et sessions. Extraire la résolution de session
   commune puis des vues internes ; imposer les mêmes décisions à la voie
   synchrone et aux travailleurs. `examples/demo.vala` (1 017) ne doit pas
   devenir une seconde définition des règles métier. Déplacer les scénarios
   d’exemple vers des pages et services dédiés par étapes.
4. **Pages et éditeurs** : `tools/pages.py` (1 535), `tools/vr-lsp.py`
   (1 534), `editors/vscodium/page_bridge.py` (172) et `extension.cjs` (414).
   Séparer jetons avec positions, arbre de contrôle, capacités portables,
   émission Vala puis invocation des outils. Mutualiser la projection et
   les jeux d’entrées incomplètes ; garder analyse tolérante pour la saisie
   et validation stricte à la compilation. Vérifier les fichiers embarqués
   dans `.deb`, archive, VSIX, projet source et résolution de chemins hors
   dépôt **avant** de scinder les scripts. Tester positions UTF-16, Unicode,
   VLS absent, interruption, saisie rapide et projet multi-fichiers.
5. **Hôtes** : `src/application.vala` (798), `src/render.vala` (659),
   `web/runtime.js` (699). Isoler transport, machine de reconnexion,
   chargement Wasm, remplacement de vue et navigation. Garder la ressource
   embarquée et les URLs compatibles sans imposer Node à l’utilisateur
   SSR. Tests de traces réseau déterministes et événements durant navigation,
   mode Auto figé, service worker avec deux versions, cache périmé, erreurs
   de montage et reprise de saisie IME.

Pour chaque lot : diff VAPI avec la version de départ, ancienne application
recompilée, snapshots SQL/HTML/état, mesure propre et incrémentale, suite
des deux moteurs, paquet vierge si le conditionnement change. Un changement
de sortie documentée exige un arbitrage SemVer distinct.

## Fiabilité de la validation

Les deux runs antérieurs en échec avant `a794bca` justifient de conserver les
diagnostics GLib, sans attribuer tout échec futur à la même cause. Les délais
réseau, réservations temporaires de ports, redémarrages et `SIGKILL` rendent
les tests sensibles à la charge. Journaliser les transitions et remplacer
les attentes fixes par des signes de disponibilité bornés ; un nouvel essai
doit conserver le premier résultat. Pas d’intermittence établie par un seul
passage vert.

Manquent à la preuve de production : longue durée et clients lents, saturation
mixte SQL/Redis, redémarrage pendant migration, restauration chronométrée
avec médias et secrets, accessibilité clavier/lecteur d’écran, Firefox/WebKit,
et preuve systématique de compatibilité de chaque ancienne VAPI. Vérifier
aussi le nombre de séries HTTP selon les méthodes observées
(`src/observability.vala:240-249`) et borner les dimensions de surveillance.
