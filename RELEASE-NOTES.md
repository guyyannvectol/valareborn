# ValaReborn 0.14.0

## Reprise des circuits après perte d’instance

`enable_circuit_recovery(redis, deployment)` active la reprise Redis pour les
pages publiques inscrites avec `add_resumable_page`. Leurs composants serveur
sérialisent leur état via `save_circuit_state()` et `restore_circuit_state()`.
Leurs gestionnaires ne produisent aucun effet externe. Les instances partagent
Redis et le même identifiant de déploiement ; chaque connexion et écriture
acceptée renouvelle l’expiration (30 minutes par défaut).

Après la perte d’une instance, l’onglet reconnecte son WebSocket et retrouve
le dernier état écrit dans Redis, sans rechargement. Le navigateur ne rejoue
pas les événements non confirmés. Si Redis est indisponible, une nouvelle page
avec reprise répond HTTP 503. Lors d’une reprise ou d’une écriture, le
WebSocket se ferme avec le code 1011 et l’onglet réessaie avec un délai
croissant. Si la clé a expiré ou si Redis a perdu les données, le WebSocket
se ferme à la reconnexion avec le code 1008 (« Circuit indisponible ») sans
nouvelle tentative : rechargez la page pour créer un nouveau circuit.

La démo expose un compteur sur `/reprise/` quand Redis est configuré.

## Formulaires JSON et multipart

Les routes peuvent autoriser `application/json` et `multipart/form-data`
avec `FormData.read_with_encodings`. `FormData.read` continue d’accepter
uniquement `application/x-www-form-urlencoded`. La validation JSON utilise
JSON-GLib 1.8 ou supérieur. Les pages interactives
peuvent aussi transmettre le corps d’une réponse HTTP de même origine
(`text/plain`) à un gestionnaire via `data-vr-fetch`.

## Changements de colonnes et migrations de données

`Migration.change_column` modifie le type ou la nullabilité d’une colonne
texte ou entière, ainsi que la longueur maximale du texte.
`valareborn makemigrations --change-column` génère la migration correspondante.
Les conversions qui ne peuvent pas être effectuées sans perte nécessitent une
reprise de données préalable via
`Migration.data(n, connection => { ... })`.

La reconstruction SQLite est réservée aux tables qui correspondent au schéma de
modèle déclaré.

## Autres nouveautés

- Filtres `OR` et `IN`, agrégats, transactions et changement explicite de
  l’unicité d’un index.
- Périmètres par enregistrement et journal des mutations de l’administration.
- Relais `sendmail` optionnel pour remettre les codes de comptes publics.
- Layouts statiques à slots et champs `bool` dans les composants WebAssembly.

## Mise à niveau depuis 0.13.0

Aucune migration n’est obligatoire pour continuer à utiliser un projet 0.13.0.
La reprise des circuits nécessite Redis et une déclaration explicite. Le
traitement JSON et multipart est activé par route. Pour générer une migration
de changement de colonne, demandez-la explicitement avec `--change-column`.

| Fichier | Usage |
| --- | --- |
| `valareborn_0.14.0_amd64.deb` | Installation sur Debian 13 amd64 ; le premier projet SSR démarre sans clone ni chaîne WebAssembly |
| `valareborn-0.14.0.tar.gz` | Compilation depuis les sources |
| `valareborn-pages-0.1.9.vsix` | Extension `.vr` pour VSCodium et VS Code, version inchangée |

Chaque fichier est accompagné de sa somme SHA-256 (`.sha256`).
