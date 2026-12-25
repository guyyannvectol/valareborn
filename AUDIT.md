# Audit technique — branche 0.15, décembre 2026

Comparaison des usages de [Django](https://docs.djangoproject.com/en/stable/)
et de [Blazor](https://learn.microsoft.com/aspnet/core/blazor/). Le statut
porte sur le cas indiqué : **testé** signifie disponible avec une régression
automatisée ; **partiel**, une partie du besoin ; **expérimental**, un contrat
susceptible de changer ; **absent**, aucune API intégrée identifiée.
Les tests fonctionnels ne mesurent ni la capacité en production ni la sécurité
globale. Cet audit ne vaut pas revue de sécurité indépendante.

| Référence et besoin | État | Périmètre vérifiable ou manque |
|---|---|---|
| Django : modèles, CRUD et relations | testé | SQLite/PostgreSQL, clés étrangères, projections et many-to-many (`tests/core.vala`). |
| Django : requêtes composables | partiel | AND, OR, IN, agrégats et transactions ; pas d’équivalent général des expressions et sous-requêtes QuerySet. |
| Django : historique et génération de migrations | partiel | Versions linéaires, snapshots et propositions contrôlées (`tests/migration_proposals.py`) ; graphe de dépendances et retour arrière automatique manquants. |
| Django : administration CRUD | testé | Modèles, formulaires, sessions, journal et périmètre par enregistrement (`tests/admin.py`, `tests/async_admin.py`). |
| Django : personnalisation de l’admin | partiel | Compléter édition de relations en ligne, filtres et actions groupées avec contrôle individuel. |
| Django : comptes et sessions | testé | Vérification, réinitialisation, révocation, isolation admin/public et CSRF (`tests/public_accounts.py`). |
| Django : autorisations applicatives | partiel | Les règles de l’admin ne constituent pas une politique transversale pour HTTP et composants. L’exemple filtre par propriétaire. |
| Django : formulaires | partiel | HTML, JSON et multipart (`tests/forms.py`) ; construction de formulaires imbriqués à partir des modèles à compléter. |
| Django : cache et diffusion | testé | Cache Redis et groupes Channels entre processus (`tools/validate-release.py`). |
| Django : tâches différées | absent | Pas de file durable avec reprise, limitation et suivi des échecs. |
| Django : médias | absent | Multipart disponible ; manque une abstraction de stockage avec politiques d’accès et nettoyage. |
| Django : internationalisation | absent | Manquent catalogues, pluriels, négociation et formats locaux. |
| Blazor : modes et navigation | testé | Static, Server, WebAssembly, Auto, héritage, prérendu, navigation, export et PWA (`tests/core.vala`, `tests/browser.cjs`). |
| Blazor : paramètres et événements | partiel | Constructeurs typés, signaux Vala et `request_render` (`tests/async_admin.py`). Les paramètres de composants imbriqués restent câblés par `Mount`. |
| Blazor : liaison bidirectionnelle | partiel | Valeurs initiales et remontée des modifications par signal ; aucune directive générale de liaison avec validation. |
| Blazor : composition et cycle de vie | partiel | Slots statiques, instances par page. Pas de contrat général d’initialisation asynchrone ou de démontage ; le pilote privé reconstruit l’arbre. |
| Blazor : conditions et listes | partiel | Texte conditionnel booléen et exemple de liste ; pas de réconciliation générale de sous-arbres par clé. |
| Blazor : parité WebAssembly | partiel | Sous-ensemble Vala portable, ABI texte et entier, restauration compatible en développement (`tests/standalone_app.py`, `tests/dev_sessions.py`). |
| Blazor : reprise publique | testé | Instantanés Redis, expiration et perte d’instance (`tests/multi-instance.cjs`), gestionnaires sans effet externe. |
| Blazor : reprise authentifiée | expérimental | Session vérifiée, transaction et révision SQL, reconnexion entre processus (`tests/public_accounts.py`, `tests/accounts.cjs`). Pas de migration d’objets en mémoire ni d’invalidation visuelle instantanée. |
| Exploitation : sécurité | partiel | Origine, CSRF, requêtes paramétrées, cookies et contrôle à l’écriture. Limitation de débit déléguée ; revue indépendante à prévoir. |
| Exploitation : observabilité | partiel | Métriques de file SQL et journal admin ; manque une corrélation HTTP, événement et transaction. |
| Exploitation : charge | partiel | Pool borné, contre-pression et routage Nginx. Pas de budget de latence mesuré pour le rendu complet sous verrou. |
| Développement et distribution | partiel | CLI, rechargement, VSCodium, site, archive et Debian 13. Étendre les tests de compatibilité interversions et les exemples métier. |

## Jalons proposés, conditionnés aux résultats

1. **0.15** : pilote à deux lignes. Vérifier conflit, absence de rejeu, révocation,
   erreur SQL, changement de processus et formulaire de secours sur les deux bases.
2. **0.16–0.17** : mesurer latence, durée des verrous et saturation sur le pilote.
   Introduire des clés stables, tester insertion, permutation et retrait d’une ligne
   sans transférer son état à une autre. Valider le cycle de vie, les liaisons et
   le même composant sur Server et WebAssembly avant d’étendre la syntaxe `.vr`.
3. **0.18–0.19** : expressions ORM et plans de migration contrôlables. Répéter une
   mise à niveau sur base peuplée avec restauration. Partager les règles d’accès
   entre admin, HTTP et événements ; tester les actions groupées et leurs journaux.
4. **0.20 et suivantes** : éprouver une tâche de confirmation idempotente après
   commit, un justificatif privé avec suppression et deux langues avec pluriels.
   Documenter les dépendances facultatives, les sauvegardes et le diagnostic des pannes.
5. **Avant 1.0** : publier la matrice de compatibilité, les mesures reproductibles
   de charge et les garanties de reprise. Revue de sécurité, tests de défaillance
   multi-instance et politique de dépréciation. Geler les API stables après une
   candidate installée depuis zéro et une mise à niveau documentée sans perte.
