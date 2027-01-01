# Django, Blazor et ValaReborn : comparaison au 1er janvier 2027

Base : `v1.10.0` (`aba191f`), revue du code, VAPI reconstruite, tests et
[mesures](AUDIT.md). Comparaison de capacités utilisables ; aucun score
global. Un site SSR, un back-office et un composant autonome ont des besoins
différents. Les colonnes de référence décrivent les moyens disponibles,
sans prétendre que les trois piles ont été exécutées.

## Références officielles consultées

- **Django 6.1.4** : [version publiée](https://www.djangoproject.com/download/),
  [manuel 6.1](https://docs.djangoproject.com/en/6.1/). Pour la plateforme :
  [URL](https://docs.djangoproject.com/en/6.1/topics/http/urls/),
  [asynchronisme](https://docs.djangoproject.com/en/6.1/topics/async/).
  Pour les données : [requêtes](https://docs.djangoproject.com/en/6.1/topics/db/queries/),
  [QuerySet](https://docs.djangoproject.com/en/6.1/ref/models/querysets/),
  [transactions](https://docs.djangoproject.com/en/6.1/topics/db/transactions/),
  [migrations](https://docs.djangoproject.com/en/6.1/topics/migrations/),
  [bases multiples](https://docs.djangoproject.com/en/6.1/topics/db/multi-db/).
- Django métier : [admin](https://docs.djangoproject.com/en/6.1/ref/contrib/admin/),
  [formsets](https://docs.djangoproject.com/en/6.1/topics/forms/formsets/),
  [authentification](https://docs.djangoproject.com/en/6.1/topics/auth/default/),
  [sécurité](https://docs.djangoproject.com/en/6.1/topics/security/),
  [CSP](https://docs.djangoproject.com/en/6.1/ref/csp/),
  [tâches](https://docs.djangoproject.com/en/6.1/topics/tasks/),
  [cache](https://docs.djangoproject.com/en/6.1/topics/cache/),
  [courriel](https://docs.djangoproject.com/en/6.1/topics/email/),
  [fichiers](https://docs.djangoproject.com/en/6.1/topics/files/),
  [i18n](https://docs.djangoproject.com/en/6.1/topics/i18n/).
- **ASP.NET Core / Blazor 11**, correctif de plateforme **.NET 11.0.1**
  ([support Microsoft](https://dotnet.microsoft.com/en-us/platform/support/policy/dotnet-core)).
  [Composants](https://learn.microsoft.com/en-us/aspnet/core/blazor/components/?view=aspnetcore-11.0),
  [modes](https://learn.microsoft.com/en-us/aspnet/core/blazor/components/render-modes?view=aspnetcore-11.0),
  [cycle et streaming](https://learn.microsoft.com/en-us/aspnet/core/blazor/components/lifecycle?view=aspnetcore-11.0),
  [layouts](https://learn.microsoft.com/en-us/aspnet/core/blazor/components/layouts?view=aspnetcore-11.0),
  [liaison](https://learn.microsoft.com/en-us/aspnet/core/blazor/components/data-binding?view=aspnetcore-11.0),
  [validation](https://learn.microsoft.com/en-us/aspnet/core/blazor/forms/validation?view=aspnetcore-11.0),
  [virtualisation](https://learn.microsoft.com/en-us/aspnet/core/blazor/components/virtualization?view=aspnetcore-11.0).
- Microsoft : [DI](https://learn.microsoft.com/en-us/aspnet/core/blazor/fundamentals/dependency-injection?view=aspnetcore-11.0),
  [erreurs](https://learn.microsoft.com/en-us/aspnet/core/blazor/fundamentals/handle-errors?view=aspnetcore-11.0),
  [état serveur](https://learn.microsoft.com/en-us/aspnet/core/blazor/state-management/server?view=aspnetcore-11.0),
  [PWA](https://learn.microsoft.com/en-us/aspnet/core/blazor/progressive-web-app/?view=aspnetcore-11.0),
  [SignalR](https://learn.microsoft.com/en-us/aspnet/core/signalr/introduction?view=aspnetcore-11.0),
  [Identity](https://learn.microsoft.com/en-us/aspnet/core/security/authentication/identity?view=aspnetcore-11.0),
  [OpenAPI](https://learn.microsoft.com/en-us/aspnet/core/fundamentals/openapi/overview?view=aspnetcore-11.0),
  [relations EF Core](https://learn.microsoft.com/en-us/ef/core/querying/related-data/),
  [migrations EF Core](https://learn.microsoft.com/en-us/ef/core/managing-schemas/migrations/).

**Périmètre.** Django inclut ses applications `contrib`. DRF (Django REST
Framework), Channels, Celery, extensions CORS, MFA et stockage objet relèvent
de l’écosystème. Django Tasks définit et enfile des tâches ; l’exécution
durable en production exige une infrastructure complémentaire. Chez Microsoft,
Identity et SignalR relèvent d’ASP.NET Core ; EF Core et ses fournisseurs sont
distincts de Blazor. « App » désigne un travail applicatif ; « ext. » un
complément. La présence d’un service externe ne donne aucun crédit automatique
à l’interface qui l’utilise.

**Lecture.** État ValaReborn sur le cas nommé : ✅ complet et testé ;
🟢 disponible avec limites mineures ; 🟠 partiel ; 🟡 expérimental ;
🔴 absent ; ⚪ hors périmètre volontaire proposé ; ❓ non vérifié ;
N/A non pertinent. Aucune API publique identifiée comme expérimentale.
Une absence signifie qu’aucun contrat intégré correspondant n’a été trouvé
dans les sources, la VAPI et les outils examinés. La preuve indique alors le
point d’extension le plus proche. P0 bloque l’usage indiqué, P1 métier ou
production, P2 productivité, P3 confort. F/M/E/TE : complexité faible,
moyenne, élevée ou très élevée du travail restant. « Suivi » : maintenir la
régression ; « étude » : aucune promesse de version. Les références courtes
`D`, `C`, `P`, `R`, `J`, `A` désignent respectivement `src/database.vala`,
`tests/core.vala`, `tools/pages.py`, `src/render.vala`, `web/runtime.js`,
`src/application.vala`. `C:4549-4589` enregistre les scénarios GLib par nom.
Les chemins `.vala` sans dossier sont sous `src/`. Lignes de la révision auditée.

## Projet, HTTP et expérience développeur

| Domaine | Fonctionnalité | Django | Blazor / ASP.NET Core | ValaReborn 1.10.0 | État | Preuves | Limites | Priorité | Complexité | Version proposée |
|---|---|---|---|---|---|---|---|---|---|---|
| Projet | Génération SSR | startproject, startapp | dotnet new blazor | new, pages et tests | ✅ | tools/valareborn:26-221 ; tests/standalone_app.py:55 | Debian cible | Suivi | F | 1.x |
| Projet | Modules réutilisables | applications, AppConfig | bibliothèques Razor, NuGet | bibliothèques Vala, Meson | 🟠 | meson.build:18-42 | pas de registre d’apps et ressources | P2 | M | étude |
| Projet | Environnements | settings | configuration, options, secrets | variables lues par l’app | 🟠 | examples/demo.vala:988-1007 | validation dispersée | P1 | F | guide 1.10.x |
| Projet | Plugins et commandes tierces | commandes d’app | outils .NET, DI | délégués, outils externes | 🔴 | tools/valareborn:1172-1200 | pas de découverte | P3 | E | étude |
| HTTP | Routes et méthodes | URLconf | endpoints | add_route, add_page_route | ✅ | A:129-135 ; C:4555 | fabrique explicite | Suivi | F | 1.x |
| HTTP | Paramètres typés | convertisseurs | contraintes, binding | param et query_param UTF-8 | 🟠 | http_router.vala:25-40,102-150 | conversion manuelle | P2 | M | étude |
| HTTP | Middleware | chaîne globale | pipeline async | use, garde booléenne | 🟠 | http_router.vala:8-10,52-66 ; authorization.vala:149 | pas de pipeline async général | P2 | E | étude |
| HTTP | Diagnostic d’erreur | DEBUG, checks | page développeur | diagnostics de build, erreurs HTTP | 🟠 | tools/dev.py:223-317 ; tests/installed-starter.cjs:156 | pas de page trace universelle | P2 | M | étude |
| CLI | run et autoreload | runserver | dotnet watch | reconstruction, publication et WS | ✅ | tools/valareborn:446 ; tests/standalone_app.py:97 | Linux/WSL2, état natif perdu | Suivi | M | 1.x |
| CLI | CSS et état en développement | outillage | Hot Reload selon modification | CSS et restauration Wasm compatibles dans la démo | 🟢 | J:584-660 ; tests/browser.cjs:265-301 | contrats de dev distincts | P2 | F | guide |
| CLI | Remplacement natif à chaud | redémarrage | Hot Reload limité | redémarrage contrôlé | ⚪ | development.vala:42 ; tools/dev.py:269 | risque d’état incohérent | Hors périmètre | TE | — |
| CLI | test | test runner | dotnet test | Meson ciblé, -j | 🟢 | tools/valareborn:467 ; tools/validate-release.py:175-188 | build requis | Suivi | F | 1.x |
| CLI | check | contrôles système | build, analyseurs | contrôle des pages | 🟠 | tools/valareborn:497 ; P:1514 ; tests/standalone_app.py:726 | ne prouve pas le projet compilable | P2 | F | guide |
| CLI | add-page | génération manuelle | modèles Razor | squelette .vr | 🟢 | tools/valareborn:539 | vérifier raccordement et build | P2 | F | guide |
| CLI | doctor, vim-path | check, outils | dotnet --info | prérequis, JSON, chemins | 🟢 | tools/valareborn:287,316 ; tools/validate-release.py:164-178 | disponibilité locale seulement | Suivi | F | 1.x |
| Tests | Client et serveur | Client, TestCase | WebApplicationFactory, bUnit ext. | TestClient, TestServer, WebSocket, multipart, bases temporaires | 🟢 | testing.vala:274,399,638-647,769-860 ; tests/testing_integration.vala:418 | pas de simulateur DOM complet | P2 | M | étude |
| Éditeur | Pages 1.5.0 | IDE Python | Razor, Roslyn | complétion HTML/Vala, projection et diagnostics | 🟢 | editors/vscodium/extension.cjs:350 ; editors/vscodium/test/test_pages.py:1 | VLS facultatif, source incomplète délicate | P1 | M | 1.10.x |
| Éditeur | Vim, Neovim, LSP | serveurs externes | serveur Razor | coloration, indentation, diagnostics et complétion | 🟢 | editors/vim/plugin/valareborn.vim:1 ; tools/vr-lsp.py:529,1193 ; tests/vr_lsp.py:266 | VLS pour sémantique complète | P2 | M | suivi |
| Éditeur | Définition multi-fichiers | IDE | Roslyn | définition et survol LSP, découverte de sources | 🟠 | tools/vr-lsp.py:261,1282-1287 ; tests/vr_lsp.py:472 | ne pas extrapoler à toutes les intégrations VSIX | P2 | M | étude |
| Éditeur | Renommage, refactoring et formatage .vr | outils tiers | IDE Razor | indentation Vim | 🔴 | tools/vr-lsp.py:1282-1287 ; editors/vim/indent/vr.vim:1 | pas de fournisseur sémantique complet | P2 | E | étude |
| Éditeur | Débogage source | débogueur Python | débogueur .NET/Wasm | Vala/C, diagnostics remappés | 🟠 | P:1477-1482 | pas de débogage unifié .vr | P2 | E | étude |

Parcours : Django demande Python, environnement isolé, paquet, projet,
applications et migrations, puis serveur WSGI/ASGI et statiques en production.
Blazor demande le SDK, le choix du modèle et de l’interactivité, `dotnet
watch`, puis `publish` et l’hôte adapté. Sur Debian 13, ValaReborn ramène
l’entrée à un paquet, `new`, `cd`, `run`. Les coûts apparaissent ensuite :
connaissance Vala/GLib, recompilation, configuration des services et migration
explicite, deux niveaux de diagnostic et frontière portable. Priorité à un
tutoriel unique du CRUD protégé à la restauration, avec erreurs et tests,
avant un catalogue de générateurs.

## Persistance

| Domaine | Fonctionnalité | Django | Blazor / ASP.NET Core | ValaReborn 1.10.0 | État | Preuves | Limites | Priorité | Complexité | Version proposée |
|---|---|---|---|---|---|---|---|---|---|---|
| ORM | Modèles et CRUD | Model, instances | EF entités | Model, Field, Row | 🟢 | D:15,861,1463,2070 ; C:4556 | lignes positionnelles | P2 | M | étude |
| ORM | Types | dates, décimaux, JSON, UUID | EF mappings | texte, entier, booléen, FK | 🟠 | D:896-989 ; C:4573 | argent, dates et précision à définir | P1 | E | étude |
| ORM | Contraintes et index | Meta, Check, Unique | EF Fluent | clés, index composés et uniques | 🟠 | D:221-233,1518-1523 ; C:4569-4573 | contraintes arbitraires via SQL | P2 | M | étude |
| ORM | Relations imbriquées | ForeignKey, OneToOne | EF navigation | chemins FK projetés et triés | 🟢 | D:1595-1603 ; C:921-951 | pas de graphe d’objets suivi | P2 | M | étude |
| ORM | Many-to-many | through personnalisable | EF jonction | ManyToMany, paire unique et remplacement | 🟢 | D:1326-1407 ; C:4556 | colonnes métier via modèle distinct | P2 | M | étude |
| ORM | Relations inverses | related_name | EF navigation | requête explicite | 🔴 | D:965,1361,1595 | pas d’accesseur inverse généré | P2 | M | étude |
| ORM | Préchargement N+1 | select_related, prefetch_related | EF Include, split | projections et list_batch | 🟠 | D:1368-1382,1595 ; C:820,1032-1035 | 1 000 sources par lot, orchestration manuelle | P1 | M | guide puis étude |
| ORM | Composition | QuerySet, Q | LINQ | Query clonée, any/all/not, tri et pagination | ✅ | D:1062-1097,1171-1230 ; C:4557 | 100 par défaut | Suivi | M | 1.x |
| ORM | Agrégats | aggregate, annotate | GroupBy, Select | aggregate, group_by, HavingFilter | 🟠 | D:1158,1297-1319 ; C:4557 | pas de calcul arbitraire par ligne | P2 | E | étude |
| ORM | Sous-requêtes | Subquery, Exists | LINQ | IN, EXISTS corrélé | 🟢 | D:1071-1083 ; C:4557 | formes contrôlées | Suivi | M | 1.x |
| ORM | Expressions et fonctions | F, Func, Window | EF.Functions | compare_columns, filtres, SQL direct | 🟠 | D:525,1057 | pas d’arbre général | P2 | E | étude |
| ORM | Plein texte | contrib.postgres | fournisseur EF | FTS5, tsvector et GIN, classement | ✅ | search.vala:57,106,123 ; C:4558,4584 | linguistique selon moteur | Suivi | M | 1.x |
| SQL | Transactions et savepoints | atomic imbriqué | EF transactions | transaction imbriquée | ✅ | D:581-627 ; C:856-866 | connexion synchrone | Suivi | M | 1.x |
| SQL | Verrou pessimiste | select_for_update selon moteur | spécifique fournisseur | usages SQL ciblés | 🟠 | jobs.vala:324 ; public_accounts.vala:71 | pas de verrou Query portable | P2 | M | étude |
| SQL | Concurrence optimiste | app, update conditionnel | jetons EF | révisions privées, conflit | 🟠 | private_circuits.vala:202-240 ; C:4587 | pas de version générale Model | P1 | E | pilote 1.12 |
| SQL | Opérations en masse | bulk_create, bulk_update | ExecuteUpdate/Delete | actions admin, lots de liens | 🟠 | admin.vala:510 ; D:1407 | pas de CRUD en masse général | P2 | M | étude |
| SQL | SQLite et PostgreSQL | pilotes intégrés | fournisseurs EF | deux pilotes natifs | ✅ | D:453-472 ; C:4556-4559 | éviter écritures SQLite multi-processus | Suivi | M | 1.x |
| SQL | Plusieurs bases | alias, routers | DbContext multiples | Database explicites | 🟠 | D:444-472 | pas de routeur ni transaction distribuée | P3 | E | étude |
| SQL | Async et pool | requêtes async, transactions sync | EF async, pool fournisseur | travailleurs bornés, connexion par pair | 🟢 | database_executor.vala:92-113,154-176 ; C:4579 | pas de pilote non bloquant | P1 | M | 1.10.x tests |
| Migration | Génération | autodétection makemigrations | migrations EF | diff de deux snapshots et plan | 🟠 | model_snapshot.vala:6 ; tools/valareborn:855,1105 ; tests/migration_proposals.py:754 | capture et validation manuelles | P2 | M | étude |
| Migration | Données | RunPython, RunSQL | SQL, opérations | Migration.data et SQL différencié | 🟢 | D:317,334 ; C:575-587 | pas de reprise par lots à curseur | P1 | M | exemple |
| Migration | Retour arrière | reverse_code | Down | with_rollback_data, plan_rollback, rollback_to | 🟢 | D:370-398,746-814 ; C:1968,2052,4559 | inverse à fournir | Suivi | M | 1.x |
| Migration | Destruction | opérations explicites | revue de migration | options de suppression et conversion contrôlée | 🟢 | column_change.vala:25,118 ; C:4572-4573 | reconstruction SQLite contrainte | P1 | M | guide |
| Reprise | Sauvegarde/restauration | dumpdata, loaddata et outils DB | outils DB | DatabaseBackup logique, backup_sqlite | 🟠 | migration_plan.vala:114-116,193-201 ; D:814 ; C:4559 | tables déclarées, aucun PRA complet | P1 | M | exercice 1.10.x |

## Administration, formulaires, identité

| Domaine | Fonctionnalité | Django | Blazor / ASP.NET Core | ValaReborn 1.10.0 | État | Preuves | Limites | Priorité | Complexité | Version proposée |
|---|---|---|---|---|---|---|---|---|---|---|
| Admin | CRUD généré | ModelAdmin | scaffolding MVC ou app | mount_admin | ✅ | admin.vala:3-20 ; tests/async_admin.py:343 | montage par modèle | Suivi | M | 1.x |
| Admin | Listes, recherche et tri | list_display, filters, search | app | filtres, offset, pertinence FTS | 🟢 | admin.vala:151-160 ; admin_policy.vala:56 ; C:4584 | configuration plus étroite | P2 | M | étude |
| Admin | Actions collectives | actions | app | AdminBulkAction, transaction | ✅ | admin_policy.vala:10,88 ; admin.vala:510 ; tests/authz_bulk.vala:1 | périmètre par objet | Suivi | M | 1.x |
| Admin | Relations | autocomplete, many-to-many | app | montage avec relation, replace | 🟢 | admin.vala:14,650 ; tests/authz_bulk.vala:1 | formulaire de liaison spécialisé | P2 | M | étude |
| Admin | Inlines | InlineModelAdmin | composants applicatifs | aucun montage intégré | 🔴 | admin.vala:3-32 | atomicité parent/enfant à définir | P1 | E | 1.12 candidate |
| Admin | Portée par objet | hooks, backend spécifique | autorisation par ressource | AccessPolicy, filtres SQL | 🟢 | authorization.vala:98-149 ; C:4561 | politique à fournir | P1 | M | suivi |
| Admin | Droits par champ | hooks, readonly_fields | app | pas de politique par champ | 🔴 | admin_policy.vala:40-106 | couvrir lecture, CSV et écriture | P2 | E | étude |
| Admin | Historique, audit | LogEntry | app | acteur, action, cible, corrélation, dates UTC | 🟢 | admin_policy.vala:144,204 ; C:4585 | pas de diff avant/après ni d’immuabilité | P1 | M | 1.11 |
| Admin | Export CSV | action personnalisée | app | option bornée, échappement, audit | ✅ | admin_policy.vala:63-88 ; C:4583 ; tests/authz_bulk.vala:1 | diffusion à autoriser | Suivi | F | 1.x |
| Admin | Import métier | app, ext. | app | restauration logique distincte | 🔴 | migration_plan.vala:196 | conflits et validation métier | P2 | E | module |
| Admin | Comptes et sessions | UserAdmin, groupes | Identity UI | création et droits en démo, révocation en UI | 🟠 | examples/demo.vala:933-950 ; admin.vala:76 ; C:4586 | pas de console complète des comptes | P1 | E | 1.11 groupes |
| Admin | Interface, tableaux de bord | templates, AdminSite | Razor, composants | HTML intégré | 🟠 | admin.vala:788-905 | peu de points de personnalisation | P3 | M | exemple |
| Formulaire | Champs et validation croisée | clean, validators | EditContext, annotations | FormSchema, FormRule | ✅ | forms.vala:350-407 ; C:4552-4553 | règles explicites | Suivi | M | 1.x |
| Formulaire | Modèle | ModelForm | modèle et EditForm | add_model_field | 🟠 | forms.vala:374 | pas de save automatique général | P2 | M | étude |
| Formulaire | Collections, imbrication | formsets, inlineformset | modèles imbriqués | schémas plats | 🔴 | forms.vala:320-422 | identité et erreurs de ligne | P1 | E | 1.12 candidate |
| Formulaire | Widgets | catalogue | InputBase | HTML et liaisons | 🟠 | P:43-46 ; examples/interactive_form.vr:10-45 | pas de catalogue de widgets | P2 | M | module |
| Formulaire | Téléversement | handlers | InputFile, multipart | FormFile, read_with_limit | 🟢 | forms.vala:10-61 ; tests/forms_http.vala:1 | contenu en mémoire | P1 | M | guide |
| Formulaire | Restitution et validation interactive | bound forms, JS app | validation interactive | raw, erreurs, bind:after | ✅ | forms.vala:274-309 ; tests/async_binding.vala:22 ; tests/browser.cjs:538 | schéma serveur | Suivi | M | 1.x |
| Identité | Comptes, sessions SQL distribuées | auth, sessions | Identity, cookies et clés partagées | AuthStore et PublicAccountStore séparés | 🟢 | auth.vala:44,125 ; public_accounts.vala:12,71 ; C:4576 | base commune requise | Suivi | M | 1.x |
| Identité | Révocation ciblée | app pour inventaire utilisateur | SecurityStamp et app | SessionInfo, révocation des autres | ✅ | auth.vala:145-202 ; C:4576,4586 | contrôler à nouveau la session | Suivi | M | 1.x |
| Identité | Groupes, rôles | Group, Permission | IdentityRole | droits directs seulement | 🔴 | auth.vala:59,91,125-140 | duplication de droits | P1 | E | 1.11 |
| Identité | Mots de passe | hashers | PasswordHasher | OpenSSL PBKDF2-SHA256 | 🟢 | auth.vala:213-247 ; tests/public_accounts.py:1 | politique de rotation à revoir | P1 | M | revue |
| Identité | Vérification mail, reset | reset intégré, vérification app | Identity | codes, expiration et version de compte public | 🟢 | public_accounts.vala:176-209 ; tests/public_accounts.py:1 | remise externe | P1 | M | guide |
| Identité | MFA | ext. | Identity | aucun second facteur intégré | 🔴 | auth.vala:103 ; public_accounts.vala:59 | critique selon secteur | P1 | E | module |
| Identité | OAuth2, OpenID Connect | ext. | handlers dédiés | aucun client intégré | 🔴 | authorization.vala:9,50 | liaison des identités à définir | P1 | E | module |
| Sécurité | CSRF | middleware | antiforgery | admin et aides comptes | 🟠 | admin.vala:474 ; public_accounts.vala:271-299 ; tests/public_accounts.py:1 | routes personnalisées à protéger | P1 | M | guide |
| Sécurité | XSS | autoescape | encodage Razor | interpolation échappée | 🟢 | P:603 ; tests/standalone_app.py:86-90 | HTML manuel, URL et scripts à auditer | P1 | M | revue |
| Sécurité | Valeurs SQL | ORM paramétré | EF paramétré | query avec paramètres | 🟢 | D:525,1374-1382 ; C:4571 | SQL libre sous responsabilité app | Suivi | M | 1.x |
| Sécurité | Cookies et en-têtes | settings, middleware | CookiePolicy, HSTS | HttpOnly, SameSite, Secure conditionnel | 🟢 | auth.vala:290 ; security_headers.vala:56 ; C:4581 | dépend de l’origine et du proxy | P1 | F | 1.10.x guide |
| Sécurité | CORS et CSP | CSP native, CORS ext. | CORS, CSP configurable | CorsPolicy, SecurityHeaders.strict | 🟢 | security_headers.vala:23,94 ; C:4581 | opt-in, profil Wasm | P1 | F | guide |
| Sécurité | Quota local et Redis | ext. | middleware, distribution app | fenêtre fixe, Redis atomique | 🟠 | rate_limit.vala:29,211 ; C:4580,4589 | Redis synchrone, éviction locale | P1 | E | étude |
| Sécurité | Proxys | réglages de confiance | ForwardedHeaders | CIDR IPv4/IPv6 explicites | 🟠 | trusted_proxies.vala:16-84 ; C:4582 | anciens booléens subsistent | P1 | F | 1.10.x guide |
| Sécurité | Secrets et données sensibles | settings, filtres | configuration, Data Protection | variables, identifiants de session dérivés | 🟠 | auth.vala:217-222 ; compose.yaml:4-19 | rotation, chiffrement et rétention externes | P1 | M | exploitation |

## Services et exploitation

| Domaine | Fonctionnalité | Django | Blazor / ASP.NET Core | ValaReborn 1.10.0 | État | Preuves | Limites | Priorité | Complexité | Version proposée |
|---|---|---|---|---|---|---|---|---|---|---|
| Cache | Redis | backends dont Redis | IDistributedCache | cache_get/set async, TTL | 🟢 | channels.vala:58-90 ; C:4588 | texte limité à 64 Kio, pas de cache de vue général | P2 | M | étude |
| Tâches | File et exécution | Tasks, worker externe | BackgroundService, files ext. | JobQueue SQL, baux, backoff, dead, retry | 🟢 | jobs.vala:251-365,595 ; C:4562-4563 | au moins une fois | P1 | M | guide |
| Tâches | Périodicité | Celery beat ext. | timer, ordonnanceur ext. | run_after et polling | 🔴 | jobs.vala:324,484 | pas de calendrier récurrent | P2 | F | exemple |
| Courriel | Envoi | backends SMTP, etc. | fournisseur app | PublicAccountMailer async | 🟠 | account_mail.vala:17-50 | relais sendmail, deux usages ; remise réelle non vérifiée | P2 | M | module |
| Médias | Fichiers et accès | Storage | IFormFile et app | MediaBackend local et politique | 🟢 | media.vala:53,65,205 ; C:4564 | 5 Mio par défaut, I/O synchrones | P1 | M | guide |
| Médias | S3 | ext. | SDK | backend à écrire | 🔴 | media.vala:53-58 | interface par blocs entiers | P2 | E | module |
| Langues | Catalogues et pluriels | gettext | localisation .NET | JSON/Vala, négociation et règles | 🟢 | i18n.vala:235,258,548 ; C:4565 | couverture linguistique limitée | P2 | M | module |
| Langues | Fuseaux horaires | timezone, zoneinfo | TimeZoneInfo | DateTime fourni, dates audit UTC | 🟠 | i18n.vala:216-228 ; admin.vala:1008-1016 | pas de politique par utilisateur | P2 | M | exemple |
| Événements | Signaux | signaux de modèle | événements .NET | signaux GObject | 🟠 | R:41-45 | pas de bus général de cycle ORM | P3 | M | étude |
| API | Sérialisation JSON | serializers, JsonResponse | System.Text.Json | FormData, réponses et sauvegarde | 🟠 | forms.vala:56 ; http_router.vala:43 ; migration_plan.vala:196 | pas de mapping DTO général | P2 | M | module |
| API | REST | DRF ext. | Minimal APIs, MVC | routes et gardes manuelles | 🟠 | examples/demo.vala:685-744 | schémas, erreurs et pagination par app | P2 | E | module |
| API | OpenAPI | ext. | génération Microsoft | absent | 🔴 | http_router.vala:52 ; A:129 | pas de métadonnées typées suffisantes | P2 | E | module |
| Temps réel | WebSocket, groupes | Channels ext. | SignalR | ChannelGroup local ou Redis | 🟢 | A:190 ; channels.vala:208 ; tools/validate-release.py:227-278 | diffusion sans historique durable | Suivi | M | 1.x |
| Ressources | Statiques | staticfiles | static assets | GResource, add_asset, export | 🟢 | meson.build:13 ; A:203,273 ; R:565 | pipeline manuel hors modules | P2 | M | étude |
| Observabilité | Logs et corrélation | logging | ILogger, Activity | StructuredLogger JSON, X-Request-ID | 🟢 | observability.vala:25,176-218 ; C:4566 | pas de traçage distribué complet | P1 | M | guide |
| Observabilité | Nombre de requêtes | ext. | Meter | série Prometheus incorrecte | 🟠 | observability.vala:260 ; tests/observability.vala:157 ; reproduction locale | valeur numérique inutilisable | P0 | F | 1.10.x |
| Observabilité | Pool, circuits, jobs, quotas | ext. | compteurs et exportateurs | MetricsRegistry | 🟢 | observability.vala:286-326 ; private_circuits.vala:83 ; tests/pilot_metrics.py:1 | agrégation et accès à gérer | P1 | M | 1.10.x tests |
| Production | Déploiement multi-instance | WSGI/ASGI et infra | Kestrel et infra | Compose, Nginx et affinité | 🟢 | compose.multi.yaml:1-30 ; deploy/nginx.multi.conf:51-111 ; tests/multi-instance.cjs:1 | TLS frontal, pas de HA SQL incluse | P1 | M | guide |

## Composants, rendu et navigateur

| Domaine | Fonctionnalité | Django | Blazor / ASP.NET Core | ValaReborn 1.10.0 | État | Preuves | Limites | Priorité | Complexité | Version proposée |
|---|---|---|---|---|---|---|---|---|---|---|
| Composant | Syntaxe et réutilisation | templates, includes | Razor, .razor | .vr, HTML, Vala et @code | 🟢 | P:81,730 ; examples/interactive_form.vr:1 | langage spécifique | Suivi | M | 1.x |
| Composant | Paramètres typés | contexte | Parameter | constructeur et @factory | 🟢 | P:25,859 ; tests/standalone_app.py:186 | initialisation native | P2 | F | guide |
| Composant | Paramètres en cascade | contexte | CascadingValue | passage explicite | 🔴 | R:20-60 | pas de propagation réactive | P2 | E | étude |
| Composant | Callbacks | app | EventCallback | signaux et dispatch_payload | 🟠 | R:41-52 ; C:4550 | pas de contrat généré parent/enfant | P2 | M | étude |
| Composant | Slots | blocs | RenderFragment | slots HTML nommés | 🟢 | R:55,623-656 ; C:9-44 | statiques, sans contexte générique | Suivi | M | 1.x |
| Composant | Layouts imbriqués | héritage de templates | LayoutComponentBase | composition de Mount statiques | 🟠 | R:540-550,596-656 ; site/content/composants.md:63 | imbrication profonde non qualifiée, pas de directive dédiée | P2 | M | étude |
| Composant | Génériques | N/A | @typeparam | pas de composant générique .vr | 🔴 | P:25,730 | Vala natif distinct du générateur | P3 | E | étude |
| Composant | Enfants dynamiques | rendu serveur | DynamicComponent | get_children, Mount.keyed | 🟢 | R:38,83,548 ; C:4550 | Static/Server seulement | P2 | M | suivi |
| Composant | Références composant et DOM | JS | @ref, ElementReference | références Vala, attributs DOM | 🟠 | R:60-83 ; J:137-165 | pas de @ref DOM typé | P3 | M | étude |
| Composant | Cycle synchrone | N/A | méthodes de cycle | on_mount, on_unmount | 🟢 | R:32-36,224,328 ; C:4550 | montage vivant serveur | Suivi | M | 1.x |
| Composant | Async et annulation | vues async | Task, CancellationToken | on_mount_async, Cancellable, request_render | 🟢 | R:34,237,318-328 ; C:4551 | annulation coopérative | P1 | M | tests |
| Composant | Error Boundaries | app | ErrorBoundary | erreurs de rendu et fermeture | 🔴 | R:538-568 ; private_circuits.vala:346 | pas de repli local d’un sous-arbre | P2 | E | étude |
| Services | Injection | conventions Python | singleton, scoped, transient | constructeur, fabrique | 🟠 | README.md:379 ; tests/standalone_app.py:186 | aucun conteneur ni scope de circuit | P2 | M | exemple |
| Style | CSS isolé | app | .razor.css | CSS partagé | 🔴 | web/style.css:1 ; J:584 | pas de réécriture des sélecteurs | P3 | M | module |
| Rendu | Static | templates SSR | static SSR | HTML sans circuit | ✅ | R:2,540 ; C:4549 | interactivité explicite | Suivi | F | 1.x |
| Rendu | InteractiveServer | ext. | SignalR | circuit WebSocket | ✅ | A:430,697 ; C:4550 | disponibilité réseau | Suivi | M | 1.x |
| Rendu | InteractiveWebAssembly | N/A | .NET navigateur | module par composant | 🟢 | R:559-568 ; J:56 ; tests/keyed_lines.vala:271 | sous-ensemble décrit plus bas | P2 | E | étude |
| Rendu | InteractiveAuto | N/A | serveur puis client aux visites suivantes | choix au montage selon cache | ✅ | J:407 ; tests/browser.cjs:43-79 | jamais de transfert à chaud | Suivi | M | 1.x |
| Rendu | Héritage, prérendu | SSR | application, composant et propagation | global, route et composant, validation | ✅ | A:46,135 ; R:540-558 ; C:4549 | hôtes incompatibles refusés | Suivi | M | 1.x |
| Rendu | Hydratation et état | app | état persistant explicite | état initial, reconstruction de vue | 🟠 | R:24-30 ; J:105-117 | pas d’hydratation universelle du DOM | P2 | E | étude |
| Rendu | Streaming progressif | StreamingHttpResponse | StreamRendering | page construite avant réponse | 🔴 | A:430-441 ; R:596 | montage async après connexion distinct | P3 | TE | étude |
| Navigation | Améliorée | JS app | enhanced navigation | interception liens, historique et remplacement | 🟢 | J:520-556 ; tests/browser.cjs:43 | hors périmètre retour classique | Suivi | M | 1.x |
| Navigation | Programmatique | redirects | NavigationManager | navigateur, HTTP | 🟠 | J:520,553 ; http_router.vala:43 | pas de service Vala équivalent | P2 | M | étude |
| Navigation | Titre et métadonnées | blocs head | PageTitle, HeadContent | titre, set_document_head | 🟠 | A:79 ; J:535-536 | synchronisation générale du head non garantie | P2 | M | étude |
| Sortie | Export statique | ext. | publication Wasm, génération app | export_static | ✅ | A:273 ; R:560 ; tests/browser.cjs:355 | Server et Auto refusés | Suivi | M | 1.x |
| Sortie | PWA | app | modèle PWA | service worker et page hors ligne | 🟢 | web/sw.js:3-11 ; tests/browser.cjs:355-363 | pas de synchronisation des écritures | Suivi | M | 1.x |
| Syntaxe | Conditions | if, else, endif | @if, else | @if, @else, @endif, groupes | 🟢 | P:306,437-564 ; tests/browser.cjs:482 | expressions Wasm limitées | P2 | M | étude |
| Syntaxe | Collections | for | @foreach | @foreach, @state versionné | 🟢 | P:342,631,742 ; examples/filtered_list_parity.vr:5 | liste portable spécialisée | P2 | E | étude |
| Liaison | Événements HTML | JS | événements DOM | @onclick bouton, @onsubmit formulaire | 🟠 | P:43,158 ; tests/browser.cjs:551 | pas de catalogue de tous les événements | P2 | M | étude |
| Liaison | string, int, bool | forms | @bind et modificateurs | @bind, @bind:input, @bind:after | ✅ | P:673,1360-1378 ; tests/standalone_app.py:429 ; tests/browser.cjs:482 | contrôles compatibles, int32 signé | Suivi | M | 1.x |
| Liaison | Dates, décimaux et autres nombres | champs dédiés | InputDate, InputNumber | conversion depuis texte | 🔴 | P:1360-1378 | pas de liaison typée dédiée | P2 | E | étude |
| DOM | Clés et vue ciblée | N/A | @key, diff de rendu | réutilisation d’instance et vue remplacée | 🟢 | R:399-411 ; J:137 ; tests/keyed_lines.vala:408 | granularité de vue | Suivi | M | 1.x |
| DOM | Focus, curseur et saisie | app | DOM et focus | restauration via data-vr-focus | 🟢 | J:137-165 ; tests/browser.cjs:515 | sélection selon type, IME à qualifier | P1 | M | tests |
| DOM | Virtualisation | pagination | Virtualize | listes et pagination | 🔴 | R:38 ; D:1177 | pas de fenêtre visible | P3 | E | module |
| DOM | Accessibilité globale | templates | composants et app | labels, erreurs et focus ponctuels | ❓ | examples/interactive_form.vr:10-45 ; tests/standalone_app.py:86 | conformité WCAG non établie | P1 | M | audit |

## Portabilité et continuité

| Domaine | Fonctionnalité | Django | Blazor / ASP.NET Core | ValaReborn 1.10.0 | État | Preuves | Limites | Priorité | Complexité | Version proposée |
|---|---|---|---|---|---|---|---|---|---|---|
| Wasm | Calcul métier partagé | N/A | bibliothèques .NET compatibles | Vala POSIX, méthodes portables | 🟠 | P:859-906,1303 ; examples/filtered_list_parity.vr:49-115 | pas de graphe GObject | P2 | E | étude |
| Wasm | ABI entière et texte | N/A | runtime .NET | vr_view/dispatch et vr_text_* | ✅ | meson.build:58-83 ; P:1423-1446 ; J:56-126 | contrats distincts | Suivi | M | 1.x |
| Wasm | États historiques | N/A | sérialisation app | préfixes conservés, validation | 🟢 | P:1177-1190 ; tests/keyed_lines.vala:362-373 | pas de conversion de tout schéma | P1 | M | tests |
| Wasm | Objets et collections arbitraires | N/A | types .NET compatibles | VrListItem et scalaires | 🔴 | P:1323-1348 | aucune sérialisation d’objet libre | P2 | E | étude |
| Wasm | Async, réseau, DOM direct | N/A | HttpClient, JS interop | JS hôte, aucun import généré | 🔴 | P:1454-1501 ; J:17-56 | protocole asynchrone absent | P2 | TE | étude |
| Wasm | GLib/GObject et WASI runtime complets | N/A | N/A | exclus du profil portable | ⚪ | P:1467-1501 | préserver SSR et autonomie | Hors périmètre | TE | — |
| Wasm | Parité HTML des pilotes | N/A | app | comparaison octet par octet | ✅ | tests/keyed_lines.vala:368-373,408-409 ; tests/browser.cjs:482,512 | deux parcours ciblés | Suivi | M | 1.x |
| Circuits | Reconnexion | Channels ext. | SignalR et reconnexion Blazor | WebSocket et temporisation | 🟢 | J:224-298 ; tests/multi-instance.cjs:1 | circuit ordinaire local | P1 | M | tests |
| Circuits | État public distribué | app | état sélectionné, cache | instantané Redis, CAS et TTL | 🟢 | circuits.vala:13-52 ; channels.vala:102 ; tests/multi_instance_hardening.py:405-480 | public sans effet externe | Suivi | M | 1.x |
| Circuits | Reprise privée et autorisation | app | identité et persistance app | session verrouillée, relecture SQL | ✅ | A:453-465 ; private_circuits.vala:186,257 ; C:4587 | politique et loader requis | Suivi | E | 1.x |
| Circuits | Conflit et révocation | app | gestion app | révision, conflict, 1008 | ✅ | private_circuits.vala:202-240,318-325 ; tests/public_accounts.py:1 | pas de rejeu automatique | Suivi | E | 1.x |
| Circuits | Pression et panne | dépend du serveur | limites et buffers | quotas, file, 503/1011 | 🟢 | A:432,653 ; circuits.vala:71,111 ; private_circuits.vala:351-358 ; tests/async_admin.py:319 | charge prolongée non vérifiée | P1 | E | tests |
| Circuits | Capacité multi-instance soutenue | infra | infra, affinité | bascule testée | ❓ | tests/multi_instance_hardening.py:490 ; deploy/nginx.multi.conf:78-111 | pas de courbe de capacité | P1 | M | mesures |

### Ce que compile réellement une page

1. `split_page`, `template_parts`, `event_bindings` et `control_parts`
   reconnaissent directives, HTML, expressions et contrôles. `generate_page`
   émet le composant natif. La voie portable analyse les membres par motifs
   et équilibrage des accolades après masquage des littéraux. Un constructeur
   initialise l’état côté natif ; le navigateur le décode. Un `wasm_module`
   explicite délègue le contrat à l’application.
2. `scalar_condition` et `scalar_expression` (`P:499-602`) acceptent entre
   autres booléens, comparaison de chaîne à littéral sûr, int32, longueur
   et groupes parenthésés. Une combinaison ambiguë de connecteurs différents
   exige un groupement. Les prédicats de liste sont ciblés. Les corps de
   méthodes retenus passent encore par valac POSIX : reconnaître la signature
   ne garantit pas la portabilité du corps. Pas d’accès direct au serveur,
   aux services injectés ou aux objets GLib. Partager des fonctions pures
   permet la prévalidation ; l’autorité d’une mutation demeure côté serveur.
3. Le générateur produit `VrPage` et son encodeur. Le format historique
   d’un entier est sans préfixe ; `valareborn-ints:`, `valareborn-scalars:`,
   `valareborn-fields:`, `valareborn-list:` et `valareborn-state:` distinguent
   les autres cas. Noms, ordre, types et version selon la famille participent
   à l’identité. Ne pas réordonner les champs en promettant une reprise.
   Une liste combinée n’est pas un sérialiseur général de tableaux et objets.
4. `valac --profile=posix` → C → Clang `wasm32-wasi -nostdlib -fwrapv -O2`
   → `wasm-ld` avec libc du sysroot, puis rejet des imports. **wasi-libc
   sert à construire**. Les cinq modules inspectés s’instancient sans import
   de l’hôte. Meson sépare cette chaîne du projet SSR. Les modules générés
   sont encodés en base64 dans le Vala généré puis servis comme actifs.
5. `J:56-126` distingue l’ABI entière du contrat texte. Entrées UTF-8
   terminées par zéro, `malloc`, copie, libération dans `finally`.
   `vr_text_validate` accepte l’état compatible ou provoque le retour à
   l’initial ; `vr_text_view` produit le HTML, `vr_text_dispatch` renvoie
   le nouvel état ou un pointeur nul qui laisse la vue intacte. Rendu puis
   remplacement de la vue ; la sélection est restaurée si possible. Le coût
   inclut téléchargement, compilation, instance, copies, décodage et DOM.
   Une saisie peut donc retraiter toute la liste. Temps de chargement à froid
   et au cache, mémoire linéaire et coût par caractère : non mesuré.

### Stratégies d’évolution portables

| Choix | Bénéfice et coût | Garde-fou et compatibilité |
|---|---|---|
| A. Fonctions pures manuelles sur l’ABI existante | Faible coût initial, contrôle fin ; maintenance et tests par application | Exemple officiel sur calcul de commande, mêmes entrées/sorties natives et Node, aucun nouveau contrat |
| B. Représentation commune typée limitée | Coût élevé initial, réduit la divergence entre projection éditeur, validation et rendu | D’abord comparaison sans changer les sorties ; ensuite un type borné, p. ex. date civile ISO, opt-in en mineure. Conserver anciens lecteurs et diagnostics stricts |
| C. Collections de petits enregistrements versionnés | Utile pour lignes de commande ; hausse de taille, copies et combinatoire | Après B et mesures, limites explicites de lignes et octets, nouveau préfixe, rejet sans mutation, anciens formats inchangés. Tester Unicode, valeurs extrêmes et versions mixtes |
| D. Effets asynchrones via pont optionnel | Réseau et annulation possibles ; coût très élevé : ordonnancement, navigation, erreurs et autorisation | Prototyper hors cœur : requête déclarée, réponse corrélée à l’instance, délai et annulation, validation serveur. Aucune API DOM générale ni import système dans les modules existants |

Recommandation : A maintenant comme exemple, B après stabilisation ; C sur
besoin mesuré. Différer D. Conserver des fixtures de chaque famille émise
par les tags, contrôler `WebAssembly.Module.imports`, taille brute/compressée,
état après événement rejeté, HTML initial et après chaque transition, sur
Server/Wasm et les deux choix d’Auto. Ajouter cache invalide, navigation
pendant compilation et bascule entre deux versions de service worker.

### Ce que « reprendre » signifie

Le circuit ordinaire dépend du processus : ticket de 30 s, plafond de 256
pour actifs et tickets en attente, éviction possible. L’affinité Nginx aide
tant que l’instance existe. Le circuit public enregistre un instantané
UTF-8 de 64 Kio maximum, TTL par défaut 1 800 s (`A:111`), file de 32
événements et écriture conditionnelle. Seul l’état confirmé est récupérable.
Redis indisponible peut donner 503 ou 1011 ; expiration et refus terminent
la reprise. Aucune donnée privée dans ces instantanés.

Pour le privé, la vérité est reconstruite sous transaction depuis SQL avec
contrôle de session et de politique. La révision évite l’écrasement d’une
vue périmée ; après une course à la sauvegarde, relecture et signal de
conflit. Un formulaire HTTP de secours doit traiter 409. Révocation contrôlée
à l’opération suivante, sans promesse de fermeture instantanée de tout client
inactif. Les files bornées ne garantissent pas la disponibilité d’un service
aval lent. Tester le temps de rendu sous verrou et les clients lents.

Blazor s’appuie sur SignalR, ses transports, sa gestion de connexion et son
circuit côté serveur. La reconnexion au circuit retenu et la persistance
explicite d’état sélectionné sont distinctes chez Microsoft aussi. La
reconstitution transactionnelle ValaReborn est un choix métier utile ;
elle ne fournit ni protocole SignalR, ni sérialisation transparente d’un
arbre vivant, ni garantie de traitement exactement une fois.

## Arbitrages de produit

Les colonnes de coût incluent la maintenance après livraison. « N » désigne
le serveur natif et « W » le sous-ensemble navigateur. Les effets de
performance sont des hypothèses à mesurer. Toute nouvelle API cœur ou
directive additive exige une mineure ; les modules externes ont leur propre
version. Une modification incompatible des anciens contrats serait majeure.

| Piste et priorité | Destination, valeur | Dépendance et risque de régression | Coût durable, effet CPU/mémoire, hôtes |
|---|---|---|---|
| Observabilité P0/P1 | cœur et guide, alertes fiables | exactitude des valeurs avant tableaux de bord | faible, surveiller cardinalité N, W inchangé |
| Groupes P1 | cœur opt-in, délégation métier | migration, même décision en pool et en direct | moyen, jointure indexée N, W sans droit local |
| Formsets et inlines P1 | cœur borné puis admin optionnel, saisie collective | portée, conflits, CSRF, erreurs par ligne | élevé, HTML et mémoire proportionnels aux lignes N ; W différé |
| MFA et fédération P1 | module officiel avec bibliothèque éprouvée, accès réglementés | fournisseur, rattachement, révocation, secours et revue indépendante | élevé, réseau et sessions N ; éviter secrets W |
| Migrations avancées P1 | exemple puis module de lots reprenables | idempotence, curseur et restauration | moyen, limiter verrous et RSS N ; W N/A |
| Accessibilité P1 | cœur pour HTML fourni, exemple et campagne manuelle | focus, annonces, contraste, IME | moyen, peu de calcul N/W, tests continus |
| Outillage P1/P2 | éditeurs, diagnostics partagés | projection et versions embarquées | moyen, limiter sous-processus et mémoire de l’IDE, aucun coût déployé |
| Internationalisation P2 | module de catalogues et guide fuseaux | conventions, pluriels, changements d’heure | moyen, charger par locale N/W, éviter données globales |
| Stockage distant P2 | adaptateur officiel sur SDK externe | I/O asynchrones, cohérence SQL/objet | élevé, buffers et reprises bornés N ; W via HTTP autorisé |
| REST et OpenAPI P2 | module officiel, contrat client | métadonnées de routes et DTO, dérive schéma/runtime | élevé, génération au build si possible, validation N ; clients W ultérieurs |
| DI P2 | exemple de composition par constructeur | durée de vie requête/circuit et annulation | faible sans conteneur, références N ; W fonctions pures |
| Layouts P2 | cœur si répétition, bibliothèque d’exemples d’abord | slots, frontières de modes et export | moyen, taille HTML N ; W dans les feuilles |
| Cascades P2 | prototype de contexte explicite | invalidations, isolation des circuits | élevé, retenir peu de références N ; W état explicite |
| Error Boundaries P2 | cœur, isoler un widget en erreur | contrat de rendu, annulation et démontage | élevé, état de secours par frontière N/W ; éviter changement de signature |
| Portabilité enrichie P2 | compilateur et tests communs | stratégie B puis C, formats historiques | élevé, copies W et compilation N, SSR indépendant |
| Bibliothèque de composants P2 | module officiel léger, exemple accessible | conventions de ressources et versionnement | moyen, coût par composant N/W, aucun bundle obligatoire |
| Virtualisation P3 | bibliothèque externe sur besoin mesuré | défilement, hauteurs, clavier et lecteurs d’écran | élevé, moins de DOM, plus de coordination JS/W et réseau N |
| Streaming P3 | prototype isolé uniquement si premier affichage lent | engagement des en-têtes, proxy, cache, annulation | très élevé, connexions N longues et traitement navigateur |
| Génériques .vr P3 | différer, utiliser types Vala et fabriques | générateur, diagnostics et spécialisation | élevé, compilation et taille W potentiellement accrues |

À exclure du cœur : clone de l’écosystème Python ou .NET, ORM distribué,
serveur d’identité, implémentation maison de protocoles d’authentification,
remplacement natif à chaud, dépendance générale à WASI et transpilation de
la logique métier en JavaScript. Le [prochain jalon](NEXT-MILESTONE.md)
privilégie une amélioration vérifiable de bout en bout.
