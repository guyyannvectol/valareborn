## Comptes publics et administration

Pour donner un compte aux visiteurs de votre application, utilisez
`PublicAccountStore` et `PublicAccountHttp`. Les comptes publics ont leurs
propres sessions et ne donnent aucun droit d’administration.
L’[application de référence](https://github.com/guyyannvectol/valareborn/tree/v0.15.0/examples/accounts)
montre l’inscription, la vérification d’adresse, l’accès à une page privée
et la réinitialisation du mot de passe. Elle affiche les codes dans le
terminal ; en production, l’application choisit comment les remettre.

Dans `/member/`, emballez un carnet et un stylo. Le total passe à 2 sur 5
après confirmation SQL. Ouvrez deux onglets puis modifiez la même commande :
le second signale le conflit et recharge les quantités. Vérifiez-les avant
de réessayer. Sans JavaScript, le formulaire HTTP renvoie `409` en cas de
conflit. Le changement de session invalide les anciens formulaires CSRF.

Les étapes ci-dessous concernent les comptes d’administration.

## Créer le premier compte

À la racine du dépôt, avec le binaire déjà compilé, exécutez dans Bash :

```bash
IFS= read -r -s -p 'Mot de passe admin (12 caractères minimum) : ' password
printf '\n'
printf '%s\n' "$password" | ./build/valareborn-demo account bootstrap admin
unset password
./build/valareborn-demo serve
```

Connectez-vous à [http://localhost:8080/admin/](http://localhost:8080/admin/). Créez d’abord un projet sous `/admin/projects/` ; associez ensuite une tâche à ce projet. Le formulaire encode le statut par `"0"` ou `"1"` et propose les projets visibles par le compte. Les listes filtrent par valeur exacte et permettent de choisir une colonne et un sens de tri.

## Créer un compte et accorder des droits

`account bootstrap` ne crée qu’un superutilisateur. `account create IDENTIFIANT` lit lui aussi le mot de passe depuis l’entrée standard, mais crée un compte sans droits. Utilisez ensuite :

```sh
./build/valareborn-demo account grant lecteur tasks.view
./build/valareborn-demo account revoke lecteur tasks.view
```

Les permissions sont `<table>.view`, `.create`, `.update` et `.delete`. Pour modifier une ligne, accordez aussi `.view`. La permission `.view` sur la table cible donne accès à ses suggestions, à ses libellés et au filtre et au tri par libellé. Les droits sont relus à la requête suivante ; une reconnexion n’est pas nécessaire.

## Préparation des commandes par équipe

Sur une base de démo isolée, exportez `VR_ADMIN_GROUPS=1` avant les
commandes de comptes et le démarrage. Créez l’administrateur initial et
un compte `alice` sans droit direct. Connectez-vous comme administrateur,
créez deux projets `alice` et `bob` et une tâche par projet.

1. Dans **Groupes** (`/admin/groups/`), créez la clé `preparation` et
   le libellé « Préparation ». Ajoutez `tasks.view` et `tasks.update`,
   puis `alice` comme membre. Chaque envoi modifie une seule attribution.
2. Dans un autre navigateur, connectez-vous comme `alice`. La politique
   limite la liste, la recherche, le CSV, les actions et l’API des tâches
   au projet portant son identifiant. La suppression reste interdite.
   Avec cette option, `/admin/` et `/admin/taches-politique/` partagent
   le filtre. N’accordez pas `tasks.all` : la politique de démonstration
   donne explicitement à cette permission accès à tous les projets.
3. Comme superutilisateur, recherchez `alice` dans **Origine des droits**.
   Retirez le membre et actualisez la liste dans sa session ouverte :
   accès refusé dès la résolution suivante, sauf autre source du droit.
   Une opération déjà autorisée peut se terminer. Une page déjà affichée
   reste visible jusqu’à son renouvellement.

Seul le superutilisateur peut consulter les affectations et les détails du
journal. Les écritures exigent une session active, l’origine correcte,
un jeton CSRF et, après création, la révision affichée. Un conflit HTTP 409
réaffiche les données : relisez-les avant de renvoyer le formulaire.
Le journal comporte une entrée par changement effectif. Aucun groupe
imbriqué, refus explicite ou compte public. Dans une application, montez
la même politique sur chaque accès au modèle et activez les groupes
dans tous les résolveurs de session, y compris les routes personnalisées.

**Renommer** change le libellé sans toucher aux affectations. Pour
**Supprimer le groupe**, retapez sa clé. Cette opération retire membres et
permissions du groupe en une transaction. La clé reste réservée et le
journal est conservé. Vérifiez ensuite **Origine des droits** : une permission
directe ou issue d’un autre groupe reste valable. Une requête déjà autorisée
peut se terminer ; la prochaine résolution après commit relit la base.

`vr_admin_audit.view` donne accès aux métadonnées globales (acteur, action,
identifiant et corrélation), y compris via `/api/politique/audit/`. Le
détail des affectations reste réservé au superutilisateur. Dans la démo,
`tasks.all` étend le périmètre à tous les projets : limitez son attribution.

## Intégrer l’admin à son application

1. Ajoutez `AuthStore.migration(version)` après vos migrations de schéma.
2. Créez un `AuthStore` sur la base migrée puis un `AdminAuth (app, store, "/admin/")`.
3. Montez un modèle à l’adresse d’accueil avec `mount_admin (app, "/admin/", db, tasks, auth)`. L’admin redirige vers cette adresse après connexion.
4. Montez les autres modèles avec la même instance d’`AdminAuth`, par exemple sous `/admin/projects/`.

Dans votre application, les commandes `account …` ci-dessus ne sont pas
fournies par la bibliothèque. Initialisez les comptes à partir d’une
commande de votre application, après les migrations et avec la même base que
le serveur. Utilisez `store.bootstrap_admin (username, password)` pour le
premier compte, puis `store.create_account (username, password)` et
`store.set_permission (username, "tasks.view", true)` pour un compte
lecteur. Accordez aussi `"projects.view"` si ce lecteur doit voir les projets
liés. Lisez les mots de passe sur l’entrée standard.

Les sessions expirent après huit heures ; elles sont révoquées en base à la déconnexion. `AuthStore` et `PublicAccountStore` exposent également la gestion sélective des sessions actives sans jamais divulguer le jeton porteur ni son empreinte stockée (`SessionInfo`, `list_sessions`, `revoke_session`, `revoke_other_sessions`, strictement compatibles avec les tables existantes `vr_sessions` et `vr_public_sessions`). Les actions sensibles des comptes publics (connexion, inscription, réinitialisation) peuvent s’appuyer sur un `RateLimiter` opt-in via `PublicAccountHttp.check_rate_limit`. Les mots de passe sont hachés par PBKDF2-HMAC-SHA-256, avec sel et 600 000 itérations. L’admin utilise un cookie `HttpOnly`, `SameSite=Lax` et `Secure` en HTTPS. Les modifications, la connexion et la déconnexion vérifient l’origine et un jeton CSRF.

## Restreindre et journaliser les actions par enregistrement

Pour restreindre les lignes d’un modèle, montez-le avec
`mount_admin_with_policy` et un `AdminModelPolicy`. La politique renvoie
des filtres ORM pour chaque action (`view`, `create`, `update`, `delete`) :
`null` refuse l’action, un tableau vide autorise toutes les lignes si la
permission de modèle existe. Pour les écritures, utilisez les colonnes du
modèle lui-même. Une création ou modification doit aussi satisfaire la
politique après écriture ; sinon, la transaction est annulée. Les politiques
peuvent s’exécuter sur un thread du pool SQL.

Pour journaliser les mutations réussies du modèle dans la même transaction,
ajoutez `AdminAudit.migration(n)` à votre historique et activez `audit`
dans `AdminModelPolicy`. La table `vr_admin_audit` conserve le compte,
l’action, le modèle, l’identifiant et l’heure UTC, sans les valeurs du
formulaire (`AdminAudit.list` permet de relire ces entrées). La démo combine
ces options sur `/admin/etiquette-personnelle/`.

## Partager une politique d’autorisation et ajouter des actions groupées

`AccessPolicy` centralise les règles d’accès (`allow`, `allow_scope`, refus par
défaut) autour d’une identité unifiée `AccessPrincipal` (anonyme, compte admin
ou compte public). Une même instance gouverne :

- l’administration via `policy.for_admin (model, true)` (ou `mount_admin_with_relation_and_policy`) ;
- les routes HTTP via le middleware `policy.guard_route (resolve, resource, action, id_param)` et `policy.can_access_record (...)` ;
- les circuits privés via `app.add_authorized_private_circuit (...)`.

Sur un `AdminModelPolicy`, `add_bulk_action` enregistre une `AdminBulkAction`
(ou `new AdminBulkAction.delete ()`). L’administration affiche les actions
autorisées et exécute la sélection dans une transaction unique : chaque ligne
est verrouillée et contrôlée individuellement contre le périmètre de la
politique ; un seul identifiant hors périmètre annule tout le lot avec `403`.
Chaque ligne modifiée reçoit sa propre entrée `bulk:<nom>` dans `vr_admin_audit`.
La démo expose cette intégration sur `/admin/taches-politique/` et `/api/politique/taches/`.

## Rechercher en plein texte dans l’administration (opt-in)

Pour activer la recherche plein texte SQL (`FullTextIndex`) sur un modèle monté
avec `AdminModelPolicy`, appelez `policy.enable_search (index)` en fournissant
un index déclaré sur ce même modèle :

```vala
var tasks_fts = new FullTextIndex (tasks, "tasks_fts", { "title" });
var tasks_policy = shared_policy.for_admin (tasks, true);
tasks_policy.enable_search (tasks_fts);
tasks_policy.enable_csv_export ();
mount_admin_with_policy (app, "/admin/taches-politique/", database, tasks, auth, tasks_policy);
```

- L’interface ajoute un champ `<input type="search" name="q">` au formulaire de
  filtre.
- La recherche `q` se combine avec les filtres exacts (`column`/`value`), le
  filtre de relation many-to-many (`related_id`), le périmètre par
  enregistrement (`AdminModelPolicy` / `AccessPolicy`), la pagination (`offset`)
  et l’export CSV (`export.csv?q=...` et `?export=csv&q=...`).
- Lorsque `q` est non vide et qu’aucun tri explicite n’est demandé, les
  résultats sont classés par **pertinence** (`rank` SQLite FTS5 / `ts_rank_cd`
  PostgreSQL) ; choisir une colonne dans `order`/`direction` reprend la main.
- La saisie est automatiquement assainie par `FullTextIndex.sanitize_query`
  (aucune erreur FTS5 sur `"`, `*`, `-`, `:`, `OR` ou parenthèses, aucune
  injection SQL) et soumise à la permission `<table_name>.view`. La démo active
  cette option sur `/admin/taches-politique/` (migration additive `12`).

## Exporter en CSV de façon sécurisée (opt-in)

L’export CSV est désactivé par défaut (`404`). Pour l’activer sur un modèle
monté avec `AdminModelPolicy`, appelez `policy.enable_csv_export (max_rows)`
(plafond par défaut : `10 000` lignes, maximum `100 000`) :

```vala
var tasks_policy = shared_policy.for_admin (tasks, true);
tasks_policy.enable_csv_export ();
mount_admin_with_policy (app, "/admin/taches-politique/", database, tasks, auth, tasks_policy);
```

Les routes `GET <chemin>export.csv` et `GET <chemin>?export=csv` :

- vérifient la session administrateur, la permission `<table_name>.view`, la
  recherche plein texte `q`, les filtres actifs (`column`, `value`,
  `related_id`, `order`, `direction`) ainsi que le périmètre par enregistrement
  (`AdminModelPolicy` / `AccessPolicy`) ;
- encodent en UTF-8 RFC 4180 (`text/csv; charset=utf-8`, fins de ligne `CRLF`)
  avec `Content-Disposition: attachment; filename="<table>.csv"`,
  `Cache-Control: no-store` et `X-Content-Type-Options: nosniff` ;
- neutralisent automatiquement l’injection de formules tableur (préfixe `'`
  pour toute cellule commençant par `=`, `+`, `-`, `@`, `\t` ou `\r`, également
  accessible via `AdminModelPolicy.escape_csv_cell`) ;
- enregistrent une entrée `export_csv` dans `vr_admin_audit` (si `audit = true`)
  avec le nombre de lignes exportées et l’identifiant de corrélation `X-Request-ID`.

## Consulter le journal d’audit dans le back-office

Pour consulter `vr_admin_audit` en lecture seule directement depuis
l’administration, montez `mount_admin_audit` sous le préfixe protégé par
`AdminAuth` :

```vala
mount_admin_audit (app, "/admin/audit/", database, auth, "vr_admin_audit.view", true);
```

- L’accès exige une session administrateur valide et la permission configurée
  (`vr_admin_audit.view` par défaut ; les superutilisateurs y ont accès d’office).
- La vue est strictement **en lecture seule** (`GET`/`HEAD`, `405` sur `POST`),
  compatible avec `AdminAuth.with_executor`, paginée par `offset` (20 entrées
  par page), filtrable par `model`, `actor`, `correlation_id`, `action`,
  `since` et `until`, servie avec
  `Cache-Control: no-store` et `X-Frame-Options: DENY` et échappe entièrement
  chaque cellule HTML sans exposer de secrets.
- Exemple : `/admin/audit/?action=export_csv&since=2026-12-01&until=2026-12-31`.
  L’action est exacte. Chaque borne accepte une date `YYYY-MM-DD` ou des
  secondes Unix. Les deux bornes sont inclusives : une date commence à
  00:00:00 UTC pour `since` et se termine à 23:59:59 UTC pour `until`.
  Une date impossible ou une plage inversée donne HTTP 400. La pagination
  conserve les filtres ; l’export repart du début de la sélection.
- En passant `enable_csv_export = true`, les routes `export.csv` et
  `?export=csv` exportent les entrées filtrées en RFC 4180 avec protection
  anti-injection de formules (`AdminModelPolicy.escape_csv_cell`). La démo
  monte cette vue sur `/admin/audit/`.

## Gérer ses sessions actives dans le back-office

Pour permettre à tout compte administrateur authentifié de consulter et révoquer
ses propres sessions depuis l’interface, montez `mount_admin_sessions` sous le
préfixe protégé par `AdminAuth` :

```vala
mount_admin_sessions (app, "/admin/sessions/", database, auth, true);
```

- Aucune permission supplémentaire n’est requise : chaque utilisateur connecté
  ne voit et ne peut révoquer que **ses propres** sessions (isolation stricte
  inter-comptes ; une tentative sur l’identifiant d’un autre compte renvoie `404`).
- `GET`/`HEAD` affiche l’identifiant opaque `SessionInfo.id`, les horodatages
  UTC de création et d’expiration et le badge **Session courante** sans jamais
  exposer le jeton ni son hash, avec `Cache-Control: no-store` et
  `X-Frame-Options: DENY`.
- `POST` exige la même origine et le jeton CSRF courant : `action=revoke`
  révoque une session précise (si la session courante est révoquée, le cookie
  `vr_session` est effacé et l’utilisateur est redirigé vers la connexion) ;
  `action=revoke_others` révoque toutes les autres sessions du compte.
- Le paramètre facultatif `audit = true` (par défaut `false`) journalise chaque
  révocation dans `vr_admin_audit` (`model = "vr_sessions"`), corrélée par
  `X-Request-ID`. La démo monte cette page sur `/admin/sessions/` et ajoute le
  lien **Mes sessions** dans la barre de navigation de l’admin.

## Exécuter les lectures hors de la boucle serveur

`AdminAuth.with_executor` permet aux listes, aux écritures des formulaires, à la connexion et à la déconnexion de s’exécuter dans des threads de travail avec leur propre connexion SQL. Dans la démo, cela est activé par défaut. Une file pleine renvoie `503` et `Retry-After: 1`. Si un formulaire de modèle est refusé avant exécution, la saisie et les relations sont conservées et le bouton **Réessayer** permet de les resoumettre après ce délai. Consultez [la configuration](/docs/configuration/) pour ajuster les travailleurs et la taille de file.

## Mettre une ancienne démo à niveau

La migration 4 ajoute comptes, permissions et sessions sans remplacer les tâches ni les projets. Les migrations 5 et 6 ajoutent les étiquettes et la table de liaison des tâches. Si vous utilisiez `VR_ADMIN_PASSWORD`, initialisez le compte persistant avec `account bootstrap`. Pour une ancienne base sans relations, la migration ajoute le statut initial « non terminée » et laisse les tâches sans projet.
