## Ouvrir une base

`new Database.sqlite (path)` crée ou ouvre un fichier SQLite ; `new Database.postgres (dsn)` accepte une chaîne libpq. Réutilisez la même configuration pour migrer, administrer et servir une application. Dans la démo, `VR_DATABASE_URL` choisit PostgreSQL ; sinon, `VR_SQLITE` choisit le fichier (par défaut `valareborn.db`).

## Déclarer et interroger des modèles

L’exemple suivant s’exécute dans une méthode autorisée à lever `DatabaseError`. Il crée les tables sur une base neuve et insère une tâche liée à un projet :

```vala
var db = new Database.sqlite ("projets.db");
var projects = new Model ("projects", "Projets", {
    new TextField ("name", "Nom")
});
var tasks = new Model.with_fields ("tasks", "Tâches", {
    new TextField ("title", "Titre"),
    new BooleanField ("done", "Terminée"),
    new ForeignKey ("project_id", "Projet", projects, true)
});
db.migrate ({ projects.create_table (1), tasks.create_table (2) });

int64 project_id = projects.insert (db, { "Refonte" });
tasks.insert (db, { "Maquette", "0", project_id.to_string () });
var rows = tasks.list (db, 20, 0, {
    new EqualFilter ("project_id", project_id.to_string ()),
    new EqualFilter ("done", "0")
});
foreach (var row in rows)
    stdout.printf ("%s\n", row.get (1) ?? "");
```

| Type | Valeur passée au modèle |
| --- | --- |
| `TextField` | Texte non vide, longueur maximale configurable (200 par défaut). |
| `IntegerField` | Entier signé 64 bits sous forme de chaîne. |
| `BooleanField` | `"0"` ou `"1"`. |
| `ForeignKey` | Identifiant positif d’une ligne du modèle cible ; `null` si la relation est nullable. |

`insert` et `update` reçoivent les valeurs dans l’ordre des champs, sans l’identifiant. Les résultats de `list` commencent par `id` à l’index 0. `Row.get_integer` et `Row.get_boolean` donnent des résultats typés et nullables. `list` combine les `EqualFilter` par `AND` ; un filtre à `null` recherche `IS NULL`. `remove` échoue si une clé étrangère référence la ligne.

## Projeter, filtrer et trier une relation

Utilisez `list_related` pour lire une colonne du modèle cible sans faire une requête par ligne. Un chemin comme `project_id.name` désigne le champ `name` de la table à laquelle `project_id` fait référence.

```vala
var page = tasks.list_related (db, { "project_id.name" }, 20, 0, {
    new EqualFilter ("done", "0")
}, "project_id.name", false);

foreach (var row in page)
    stdout.printf ("%s — %s\n", row.get (1) ?? "", row.get (4) ?? "Sans projet");
```

Le résultat contient l’identifiant et les champs du modèle de départ, suivis des colonnes projetées, dans l’ordre demandé. Une relation absente produit `null`. Utilisez `new EqualFilter ("project_id.name", "Refonte")` pour limiter les résultats ; une colonne utilisée pour filtrer ou trier n’a pas besoin d’être projetée.

Seuls les champs déclarés, `id` et les chemins directs `clé_étrangère.colonne` sont acceptés. Le tri place toujours `NULL` en dernier et départage les égalités par identifiant décroissant. Pour passer à la page suivante, gardez le filtre et le tri et augmentez l’offset de la taille de page. La limite de `list` et `list_related` est comprise entre 1 et 1 000, l’offset doit être positif ou nul.

## Relations plusieurs-à-plusieurs

`ManyToMany` associe deux modèles existants par une table de liaison. Créez cette table avec `create_table(version)` après ses deux tables cibles.

```vala
var tags = new Model ("tags", "Étiquettes", { new TextField ("name", "Nom") });
var task_tags = new ManyToMany ("task_tags", tasks, tags);
db.migrate ({ projects.create_table (1), tasks.create_table (2),
    tags.create_table (3), task_tags.create_table (4) });

int64 task_id = tasks.insert (db, { "Maquette", "0", null });
int64 urgent = tags.insert (db, { "Urgent" });
task_tags.add (db, task_id, urgent);
var tagged_tasks = tasks.list_with_memberships (db, {
    new MembershipFilter (task_tags, urgent)
});
```

Utilisez `list` pour lire les cibles d’une seule source ou `list_batch` pour lire les liens d’un lot de sources. `replace` remplace atomiquement les cibles et accepte un tableau vide. `add`, `remove` et `replace` ouvrent leur propre transaction ; une relation ne porte pas de colonnes métier. `list_with_memberships` combine les appartenances par `AND` sans dupliquer les lignes de départ.

## Migrations versionnées

`Database.migrate` attend tout l’historique, numéroté de 1 à N sans trou et dans l’ordre. Il applique les migrations manquantes dans une transaction et enregistre leurs versions dans `vr_migrations`. Déclarez la table parente avant la table qui la référence.

`Model.create_table(version)` produit une migration pratique au démarrage d’un projet. Figez chaque migration publiée et ajoutez une nouvelle version pour faire évoluer le schéma.

### Faire évoluer le schéma en Vala

La démo ajoute cette version à la suite de ses six migrations existantes, qui restent inchangées :

```vala
new Migration.schema (7, {
    new SchemaOperation.add_nullable_column ("tasks", "notes", SchemaColumnType.TEXT),
    new SchemaOperation.rename_column ("projects", "name", "title"),
    new SchemaOperation.create_index ("projects", "projects_title_idx", { "title" })
})
```

Les opérations sont exécutées dans l’ordre déclaré :

- `add_nullable_column` ajoute `tasks.notes`, sans valeur par défaut. Les tâches existantes reçoivent `NULL`. Cette colonne n’est pas éditée par l’administration de la démo.
- `rename_column` renomme `projects.name` en `projects.title`. Un projet « Refonte » garde son nom et son identifiant ; sa tâche « Maquette » conserve le même `project_id`. Le modèle `projects` de la démo utilise désormais `title`.
- `create_index` crée l’index ordinaire `projects_title_idx` sur le titre, une fois la colonne renommée. Un index peut porter sur plusieurs colonnes.

Les noms de tables, colonnes et index commencent par une lettre ASCII minuscule, suivie de lettres minuscules, de chiffres ou de `_` (63 caractères au total au maximum). Les opérations les valident avant de générer le SQL. L’ajout accepte `SchemaColumnType.TEXT` et `SchemaColumnType.BIGINT` (entier signé sur 64 bits).

Pour remplir des données existantes, ajouter une colonne obligatoire ou une contrainte, ou créer un index partiel ou d’expression, utilisez `new Migration (version, sqlite_sql, postgres_sql)`. Omettez la liste PostgreSQL si le SQL est commun aux deux moteurs. Les migrations SQL et déclaratives peuvent se suivre dans le même historique.

### Mettre à niveau la démo vers 0.4.0

Arrêtez toutes les instances de la démo et suspendez les écritures. Avant la commande `migrate` **ou le premier démarrage en 0.4.0** (qui applique aussi les migrations), sauvegardez la base utilisée par la démo. Adaptez les chemins ou le DSN ci-dessous à votre configuration et conservez la sauvegarde dans un emplacement protégé, sous un nom encore inutilisé.

Pour SQLite, utilisez la commande de sauvegarde de `sqlite3`, qui inclut les écritures validées présentes dans le journal WAL :

```sh
sqlite3 -readonly projets.db ".backup 'projets-avant-0.4.0.db'"
sqlite3 -readonly projets-avant-0.4.0.db 'PRAGMA integrity_check;'
```

Vérifiez que le contrôle renvoie `ok`. Pour PostgreSQL, utilisez le même DSN libpq que la démo et vérifiez que le catalogue de l’archive est lisible :

```sh
export VR_DATABASE_URL='dbname=projets'
pg_dump --format=custom --file=projets-avant-0.4.0.dump --dbname="$VR_DATABASE_URL"
pg_restore --list projets-avant-0.4.0.dump
```

Une fois la sauvegarde vérifiée, appliquez la migration avec le binaire 0.4.0 compilé depuis les sources, en choisissant la commande du moteur utilisé :

```sh
# SQLite : supprime la sélection de PostgreSQL pour cette commande
env -u VR_DATABASE_URL VR_SQLITE=projets.db ./build/valareborn-demo migrate

# PostgreSQL : réutilise le DSN exporté lors de la sauvegarde
./build/valareborn-demo migrate
```

Le paquet Debian fournit la CLI `valareborn` et la bibliothèque, sans le binaire de la démo. Sur une base neuve, la commande `migrate` de la démo applique tout l’historique ; sur une base en version 6, elle applique seulement la version 7. Relancer la commande après succès ne réapplique aucune version. Si une opération échoue, l’appel annule les changements de schéma et les versions qu’il venait d’enregistrer ; une nouvelle tentative peut appliquer la migration corrigée.

Après application de la migration 7, revenir au binaire 0.3.0 ne restaure pas l’ancien schéma : la démo 0.3.0 refuse une base dont l’historique est plus récent. Pour revenir en arrière, arrêtez la démo, restaurez la sauvegarde d’avant migration dans un nouveau fichier SQLite ou dans une base PostgreSQL vide (`pg_restore --exit-on-error --dbname=projets_restaure projets-avant-0.4.0.dump`), puis configurez la démo 0.3.0 pour utiliser cette base restaurée. Les écritures postérieures à la sauvegarde ne seront pas présentes dans la base restaurée.

## SQL direct

Pour une jointure à plusieurs niveaux ou un rapport, utilisez `db.query (sql, values)`. Paramétrez les valeurs (`?` dans SQLite, `$1`, `$2`, etc. dans PostgreSQL) au lieu de les concaténer. Ces appels sont synchrones. Pour exécuter un travail SQL hors de la boucle serveur, utilisez `Application.run_database` avec un `DatabaseExecutor` et la connexion fournie au travail. Copiez les entrées avant de lancer le travail ; ne transférez ni le message libsoup ni une connexion ouverte au thread.
