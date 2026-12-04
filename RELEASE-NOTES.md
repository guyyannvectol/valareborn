# ValaReborn 0.14.0

## Reprise des circuits après perte d’instance

`enable_circuit_recovery(redis, deployment)` active la reprise Redis pour les
pages publiques qui déclarent un état sérialisable via `save_circuit_state()`
et `restore_circuit_state()`. Les instances partagent Redis et le même
identifiant de déploiement ; chaque connexion et écriture acceptée renouvelle
l’expiration (30 minutes par défaut).

Après la perte d’une instance, l’onglet reconnecte son WebSocket et retrouve
le dernier état écrit dans Redis, sans rechargement. Les événements envoyés
pendant la coupure ne sont pas rejoués. Si Redis est indisponible au moment de
la reprise, le WebSocket se ferme avec le code 1013 (« État du circuit
indisponible ») et l’onglet réessaie avec un délai croissant. Si la clé a
expiré ou si Redis a perdu les données, le WebSocket se ferme avec le code
1008 (« Circuit indisponible ») sans nouvelle tentative : rechargez la page
pour créer un nouveau circuit.

La démo expose un compteur sur `/reprise/` quand Redis est configuré.

## Formulaires JSON et multipart

Les routes qui activent les formulaires acceptent `application/json` et
`multipart/form-data` en plus de `application/x-www-form-urlencoded`. La
validation JSON utilise JSON-GLib 1.8 ou supérieur. Les champs texte sont
transmis aux pages interactives via `data-vr-fetch`.

## Changements de colonnes et migrations de données

`SchemaOperation.change_column` modifie le type ou la nullabilité d’une colonne
texte ou entière. `valareborn makemigrations --change-column` génère la
migration correspondante. Les conversions qui ne peuvent pas être effectuées
sans perte nécessitent une reprise de données préalable via
`Migration.data(n, connection => { ... })`.

La reconstruction SQLite est réservée aux tables qui correspondent au schéma de
modèle déclaré.

## Mise à niveau depuis 0.13.0

Aucune migration n’est obligatoire pour continuer à utiliser un projet 0.13.0.
Les nouvelles fonctionnalités sont opt-in : la reprise des circuits nécessite
Redis et une déclaration explicite, les formulaires JSON et multipart sont
activés par route, et les changements de colonnes doivent être déclarés avec
`--change-column`.

| Fichier | Usage |
| --- | --- |
| `valareborn_0.14.0_amd64.deb` | Installation sur Debian 13 amd64 ; le premier projet SSR démarre sans clone ni chaîne WebAssembly |
| `valareborn-0.14.0.tar.gz` | Compilation depuis les sources |
| `valareborn-pages-0.1.9.vsix` | Extension `.vr` pour VSCodium et VS Code, version inchangée |

Chaque fichier est accompagné de sa somme SHA-256 (`.sha256`).
