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

`Model.create_table(version)` produit une migration pratique au démarrage d’un projet. Une fois publiée, figez son SQL ; une modification du modèle doit faire l’objet d’une nouvelle `Migration`, avec une liste de commandes distincte pour PostgreSQL lorsqu’elle diffère de SQLite.

## SQL direct

Pour une jointure à plusieurs niveaux ou un rapport, utilisez `db.query (sql, values)`. Paramétrez les valeurs (`?` dans SQLite, `$1`, `$2`, etc. dans PostgreSQL) au lieu de les concaténer. Ces appels sont synchrones. Pour exécuter un travail SQL hors de la boucle serveur, utilisez `Application.run_database` avec un `DatabaseExecutor` et la connexion fournie au travail. Copiez les entrées avant de lancer le travail ; ne transférez ni le message libsoup ni une connexion ouverte au thread.
