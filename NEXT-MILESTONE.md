# Proposition 1.11.0 — Gérer les droits d’une équipe

Décision proposée au 1er janvier 2027, sur `aba191f`. Aucun numéro réservé.
Le [bilan](AUDIT.md) conditionne ce chantier à la correction du compteur HTTP.

## Problème et résultat attendu

Une responsable attribue « préparation » à trois employés. Ils peuvent voir et
modifier les commandes de leur secteur, sans obtenir la suppression ni voir
celles des autres secteurs. Elle retire un membre, qui perd ces droits dès la
requête suivante, y compris avec sa session existante. Elle peut expliquer
chaque attribution et retrouver la modification dans le journal.

Aujourd’hui `AuthStore.set_permission` écrit par utilisateur et
`find_session` relit les droits (`src/auth.vala:91-140`). Le modèle de
permission, les filtres par objet et le journal existent. Les recopier pour
chaque membre rend les retraits difficiles à vérifier. Les groupes résolvent
ce problème sans changer les pages, le navigateur ou la chaîne SSR. Livrer
ensemble persistance, résolution, administration et preuves de révocation :
une table seule ne justifie pas une mineure.

**Alternative considérée :** les formsets serviraient aussi le pilote de
commande. Ils exigent d’abord un contrat d’identité de ligne, de limites de
charge, de restitution d’erreurs, de validation collective et d’autorisation
parent/enfant. Le bénéfice des groupes traverse déjà listes, recherche, CSV,
actions et HTTP. C’est le changement plus circonscrit. Confirmer le besoin
avec une application pilote avant de figer ces nouveaux symboles publics.

## Contrat envisagé (noms de travail)

- Cœur : `AdminGroups` lié à une `Database`, `migration(version)`,
  `create`, `set_member`, `set_permission`, listes bornées de groupes,
  membres et droits, consultation des origines d’un droit. Accepter un
  acteur et une corrélation pour les écritures auditées. Distinguer acteur
  issu d’une session et maintenance locale de confiance. Retours explicites
  pour changement, opération sans effet et erreur. Aucun jeton en sortie.
- Activation explicite par constructeur nommé `AuthStore.with_groups(db)`
  après migration. Garder `AuthStore(db)` inchangé, sans détection de schéma
  par requête. Introduire une fabrique **interne** qui reconstruit le store
  sur la connexion du travailleur avec la même option immuable.
  `AdminAuth.with_executor` accepte déjà un store. Capturer l’option avant
  soumission ; aucune connexion, session mutable ou instance Soup partagée.
  Fournir la même configuration aux résolveurs HTTP de l’application.
- `AccountSession.allows` conserve son contrat. Charger les droits directs
  et hérités par une seule requête paramétrée `UNION` sur les groupes de
  l’utilisateur, après vérification de session. Préserver le chemin superuser.
  Aucun cache inter-requêtes. Retirer une attribution conserve les autres
  sources ; afficher leur provenance. Pas de refus explicite ni d’héritage
  transitif. Un groupe ne contourne jamais un filtre `AccessPolicy`.
- Trois tables de droits facultatives `vr_admin_groups`, `vr_admin_group_members`,
  `vr_admin_group_permissions`. Clé de groupe stable et unique, libellé
  séparé, clés composées, références à `vr_accounts.username` et au groupe,
  index par utilisateur. Réutiliser la validation des permissions directes.
  Aucune modification des migrations historiques. Dépendances explicites
  vers les tables comptes et audit dans la liste de migrations applicative.
- Interface facultative `mount_admin_groups` : lecture paginée, création,
  ajout/retrait, aperçu des droits effectifs. Superutilisateurs uniquement
  pour cette première itération ; interdiction d’attribuer le statut
  superuser. POST, origine, session relue, CSRF, limites, échappement, aucun
  effet sur GET. Journaliser acteur, groupe, opération, cible et corrélation
  dans la transaction. `AdminAudit.record` impose un identifiant numérique
  positif et ne stocke pas de détail structuré. Prévoir une table additive
  `vr_admin_group_changes` pour groupe, type et cible ; journaliser son ID
  sous ce nom de modèle et restreindre la consultation du détail. Aligner
  les durées de rétention. Aucun secret ni liste complète de membres dans
  les logs. En cas d’échec d’audit, annuler l’écriture.
- Concurrence : version de groupe monotone, mise à jour conditionnelle dans
  la transaction ; un formulaire obsolète reçoit 409 et une vue actualisée.
  Vérifier l’autorité dans la transaction. La révocation vaut pour une
  résolution commencée après commit ; elle n’annule pas une action déjà
  validée. Documenter cette frontière et tester les entrelacements.

## Phases et fichiers ciblés

1. **Caractériser** dans `tests/core.vala`, `tests/authz_bulk.vala`,
   `tests/async_admin.py` les droits directs, les refus et les deux chemins
   d’administration. Sauver la VAPI de référence hors dépôt. Écrire un cas
   de test pour chaque reconstruction de store (`src/admin.vala:233,354,461,1080,1250,1345`
   et `src/admin_auth.vala:168,247`). Vérifier le format de
   `AdminAudit.record` dans `src/admin_policy.vala:144`.
2. **Persister** dans `src/admin_groups.vala` (nouveau), `src/auth.vala`
   et `meson.build`. Ajouter `tests/admin_groups.vala` (nouveau) à Meson
   et à la sélection PostgreSQL de `tools/validate-release.py` avec sa
   propre base. Tester schéma vide et base 1.10 peuplée, atomicité et plans.
3. **Propager** dans `src/admin_auth.vala`, `src/admin.vala` et
   `examples/demo.vala:571,624-633,941`. Tester `src/authorization.vala`
   sans élargir son contrat. Vérifier notamment que l’export ne possède pas
   un chemin distinct d’autorisation. Exercer le mode sans exécuteur.
4. **Administrer** dans `src/admin_groups_ui.vala` (nouveau), raccorder
   l’audit dans `src/admin_policy.vala`, le montage facultatif dans la démo.
   Réutiliser la protection et le traitement de saturation des sessions.
   Tester clavier et erreurs dans `tests/browser.cjs`, les écritures
   concurrentes dans `tests/authz_bulk.vala` et le parcours de mise à niveau
   dans `tests/debian-migration-upgrade.vala` si le scénario y est applicable.
5. **Qualifier** : `tests/load_benchmark.py`, `site/content/administration.md`,
   `site/content/api.md`, `site/content/donnees.md`, `COMPATIBILITY.md`,
   `README.md`, `RELEASE-NOTES.md`, `ROADMAP.md`. Conserver cette proposition
   distincte de toute annonce de disponibilité.

## Conditions de sortie proposées

| Épreuve | Seuil de décision |
|---|---|
| Compatibilité | Zéro retrait ou modification des signatures 1.10 ; ancien client compilé depuis ses sources et exécuté sans migration ; zéro nouvelle dépendance Vala publique. |
| Données | SQLite et PostgreSQL 17 : mêmes résultats ; double application sans duplication ; zéro perte de compte, droit direct, session ou entrée d’audit ; transaction interrompue sans demi-écriture. |
| Droits | Tester droit direct seul, groupe seul, deux groupes, chevauchement, retrait final, superuser, compte public, refus par objet. Même verdict sur liste, recherche, CSV, POST, action groupée et route protégée, modes synchrone et avec pool. |
| Révocation | Deux instances PostgreSQL, session conservée : première requête après commit refusée si dernière source retirée ; deux modifications de même version : un succès, un 409. |
| Sécurité et UX | Refus sans CSRF, sans session, origine incorrecte ou privilège insuffisant ; aucune mutation ni fuite de liste ; une trace par changement validé ; messages accessibles, focus et saisie conservés après erreur récupérable. |
| Ressources | Nombre de requêtes de résolution constant pour 0, 1 et 100 groupes ; aucune requête supplémentaire option désactivée. Cinq séries identiques avant/après, même machine et mêmes données, 1 000 requêtes après chauffe ; investiguer et bloquer si régression reproductible supérieure à 5 % de p95 ou RSS à option désactivée. Publier médianes et dispersion, vérifier aussi à 1 CPU/900 Mio. |
| Distribution | Suite locale à deux processus, régressions Chromium, Redis, reprise SQL, parité Wasm, PWA, projet SSR neuf. CI native amd64/arm64, paquet sans sources et migration, Compose/Nginx. Aucun changement de format d’état. |

**Déploiement :** sauvegarde et restauration à blanc, appliquer les tables
additives avec l’option inactive, déployer tous les binaires, activer
uniformément, puis attribuer les groupes. Éviter la coexistence de résolveurs
différents. Pour revenir en arrière, suspendre les modifications, exporter
les affectations, désactiver partout, conserver les tables : seuls les droits
directs restent effectifs. Vérifier la récupération de l’unique compte de
bootstrap (`src/auth.vala:58`).
Ne jamais recopier automatiquement les droits hérités comme droits directs.

Complexité élevée, risque principal : incohérence entre chemins de résolution.
Exclure comptes publics, modification des circuits privés, droits négatifs,
gestion d’identité externe, inlines, permissions par champ, langage de règles,
nouvelle CLI et nouveau runtime. Aucune incidence attendue sur le binaire
Wasm ; à vérifier sur les mêmes modules générés. À arbitrer : pilote métier,
administration réservée au superuser et seuils de performance.
