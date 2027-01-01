## Ouvrir une base

`new Database.sqlite (path)` crée ou ouvre un fichier SQLite ; `new Database.postgres (dsn)` accepte une chaîne libpq. Réutilisez la même configuration pour migrer, administrer et servir une application. Dans la démo, `VR_DATABASE_URL` choisit PostgreSQL ; sinon, `VR_SQLITE` choisit le fichier (par défaut `valareborn.db`).

## Migrer les groupes facultatifs

Sauvegardez la base et vérifiez sa restauration. Gardez toutes les migrations
publiées. Dans une application neuve, par exemple :

```vala
db.migrate ({
    AuthStore.migration (1),
    AdminAudit.migration (2),
    AdminGroups.migration (3).depends_on ({ 1, 2 })
});
```

Avec un ancien journal, incluez aussi `AdminAudit.correlation_migration`
avant les groupes. La démo ajoute la migration 13 après les versions 4,
8 et 11. Elle crée `vr_admin_groups`, `vr_admin_group_members` (index
par compte), `vr_admin_group_permissions` et `vr_admin_group_changes`.
Les détails sont reliés à `vr_admin_audit` par le modèle
`vr_admin_group_changes` et `record_id`. Appliquez la même rétention
aux deux tables en supprimant les paires dans une transaction.
Conservez les lignes `deleted=1` de `vr_admin_groups` pour réserver les
clés historiques. Sauvegardez ensemble comptes, sessions, permissions,
groupes, journal et historique des migrations. Sur une copie isolée,
vérifiez les séquences, l’accès du superutilisateur et les droits effectifs
avant de reprendre les écritures. Une restauration peut réactiver des
sessions et des droits révoqués : invalidez les sessions restaurées et
réconciliez les changements intervenus depuis la sauvegarde.

Déployez les binaires compatibles sur toutes les instances. Dans la démo,
utilisez `VR_ADMIN_GROUPS=schema` pour migrer sans attribuer de droits,
puis `1` partout avant la première affectation. Pour désactiver, suspendez
les écritures, sauvegardez les affectations, repassez partout à `schema`.
Conservez ce réglage pour les commandes `account` également : `0` et les
anciens binaires ne connaissent pas la migration 13. Aucun droit hérité
n’est recopié comme droit direct. Vérifiez l’accès de l’administrateur initial.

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
| `TextField` | Texte non vide, longueur maximale configurable (200 par défaut) ; `null` avec `TextField.optional`. |
| `IntegerField` | Entier signé 64 bits sous forme de chaîne ; `null` avec `IntegerField.optional`. |
| `BooleanField` | `"0"` ou `"1"`. |
| `ForeignKey` | Identifiant positif d’une ligne du modèle cible ; `null` si la relation est nullable. |

`insert` et `update` reçoivent les valeurs dans l’ordre des champs, sans l’identifiant. Les résultats de `list` commencent par `id` à l’index 0. `Row.get_integer` et `Row.get_boolean` donnent des résultats typés et nullables. `list` combine les `EqualFilter` par `AND` ; un filtre à `null` recherche `IS NULL`. `remove` échoue si une clé étrangère référence la ligne.

### Comparer, rechercher un motif et tester NULL

`EqualFilter` reste le raccourci d’égalité. Pour les autres comparaisons, utilisez
`Filter` et ses constructeurs nommés avec `list_where`, `list_related_where` ou
`list_with_memberships_where` :

```vala
var rows = tasks.list_where (db, {
    new Filter.compare ("done", FilterOperator.EQUAL, "0"),
    new Filter.compare ("project_id", FilterOperator.NOT_EQUAL, null),
    new Filter.like ("title", "M%")
}, 20, 0);
```

Les opérateurs disponibles sont `EQUAL`, `NOT_EQUAL`, `LESS`,
`LESS_OR_EQUAL`, `GREATER`, `GREATER_OR_EQUAL`, `LIKE` et `NOT_LIKE`.
`new Filter (column, value)` construit un filtre d’égalité, tandis que
`new Filter.like (column, motif)` et `new Filter.not_like (column, motif)`
transmettent le motif comme paramètre SQL.

Les valeurs restent validées par le champ : un entier est normalisé, un
booléen vaut `"0"` ou `"1"` et un identifiant doit être un entier positif.
`null` n’est accepté qu’avec `EQUAL` ou `NOT_EQUAL`, où il produit `IS NULL`
ou `IS NOT NULL` ; les autres opérateurs avec `null` lèvent
`DatabaseError.INVALID_VALUE`. `LIKE` et `NOT_LIKE` ne s’appliquent qu’aux
champs texte. Comme pour `list_related`, les variantes `_where` acceptent les
chemins de clés étrangères, par exemple
`new Filter.like ("project_id.name", "Ref%")`.

Les filtres de premier niveau sont combinés par `AND`. Regroupez des
conditions avec `new Filter.any ({ ... })` (`OR`) ou
`new Filter.all ({ ... })` (`AND`). `new Filter.in_values ("id", { "1", "3" })`
applique un `IN` paramétré. Une liste vide ne sélectionne aucune ligne ;
un élément `null` sélectionne aussi les valeurs SQL `NULL`.

`model.aggregate_where (db, metrics, filters, group_by)` calcule `COUNT`,
`SUM`, `AVG`, `MIN` et `MAX`. Une ligne contient d’abord les colonnes du
groupe, puis les agrégats, dans les ordres déclarés. `new Aggregate
(AggregateFunction.COUNT)` compte toutes les lignes ; un agrégat avec
colonne ignore les valeurs `NULL`.

Regroupez plusieurs opérations avec `db.transaction (connection => { ... })`.
Une erreur annule la transaction. Un appel imbriqué ouvre un point de
sauvegarde, ce qui permet d’annuler le travail intérieur et de continuer
si l’appelant intercepte l’erreur.

## Projeter, filtrer et trier des relations

Depuis ValaReborn 0.5.0, `Model.list_related` peut suivre plusieurs clés étrangères déclarées par les modèles. `project_id.name` lit le nom du projet ; `project_id.organization_id.name` passe par le projet pour lire le nom de son organisation. Chaque segment avant le dernier doit être une clé étrangère ; le dernier doit être un champ déclaré ou `id`. Un chemin invalide lève `DatabaseError.INVALID_VALUE` avant l’exécution SQL.

Cet exemple autonome crée une base SQLite en mémoire, puis lit deux pages contenant chacune une tâche. Chaque appel sélectionne le nom de l’organisation, filtre sur `Atelier` et trie par nom d’organisation croissant dans une seule requête SQL :

```vala
using ValaReborn;

int main () {
    try {
        var db = new Database.sqlite (":memory:");
        var organizations = new Model ("organizations", "Organisations", {
            new TextField ("name", "Nom")
        });
        var projects = new Model.with_fields ("projects", "Projets", {
            new TextField ("name", "Nom"),
            new ForeignKey ("organization_id", "Organisation", organizations, true)
        });
        var tasks = new Model.with_fields ("tasks", "Tâches", {
            new TextField ("title", "Titre"),
            new ForeignKey ("project_id", "Projet", projects, true)
        });
        db.migrate ({ organizations.create_table (1), projects.create_table (2),
            tasks.create_table (3) });

        string organization = organizations.insert (db, { "Atelier" }).to_string ();
        string project = projects.insert (db, { "Refonte", organization }).to_string ();
        string independent = projects.insert (db, { "Prototype", null }).to_string ();
        tasks.insert (db, { "Maquette", project });
        tasks.insert (db, { "Plan", project });
        tasks.insert (db, { "À rattacher", independent });
        tasks.insert (db, { "À planifier", null });

        const string organization_name = "project_id.organization_id.name";
        EqualFilter[] filters = {
            new EqualFilter (organization_name, "Atelier")
        };
        const int page_size = 1;
        for (int offset = 0; offset < 2 * page_size; offset += page_size) {
            var page = tasks.list_related (db, { organization_name },
                page_size, offset, filters, organization_name, false);

            foreach (var row in page)
                stdout.printf ("%s — %s\n", row.get (1) ?? "", row.get (3) ?? "Sans organisation");
        }
        return 0;
    } catch (DatabaseError error) {
        stderr.printf ("%s\n", error.message);
        return 1;
    }
}
```

Enregistrez le code sous `relations.vala`. Depuis la racine du dépôt, après avoir compilé ValaReborn dans `build`, exécutez :

```sh
valac --vapidir=build --pkg=valareborn --pkg=gio-2.0 --pkg=libsoup-3.0 \
    -X -Ibuild -X -Lbuild -X -lvalareborn -X -lsqlite3 -X -lpq -X -lcrypto -X -ljson-glib-1.0 \
    -o relations relations.vala
./relations
```

La première page affiche `Plan — Atelier` et la deuxième `Maquette — Atelier`. Les noms d’organisation sont identiques : `Plan`, insérée après `Maquette`, a l’identifiant le plus élevé et passe en premier.

La projection, les filtres et le tri réutilisent les jointures de leurs préfixes communs. Chaque ligne commence par l’identifiant et les champs de la tâche, suivis des colonnes projetées dans l’ordre demandé. Un champ utilisé pour filtrer ou trier peut être omis de la projection. Les valeurs des filtres sont liées comme paramètres.

Avec `{}` à la place de `filters` et une limite de 20 à l’offset 0, les quatre tâches sont visibles grâce aux jointures externes (`LEFT JOIN`). Le nom de l’organisation vaut `null` pour `À planifier` (pas de projet) et `À rattacher` (projet sans organisation). `new EqualFilter (organization_name, null)` teste le résultat du chemin avec `IS NULL` : il sélectionne ces deux cas, ainsi que tout cas où la colonne finale vaut elle-même `NULL`.

En tri croissant comme décroissant, `NULL` vient en dernier et les égalités sont départagées par identifiant de tâche décroissant. Pour passer à la page suivante, gardez le filtre et le tri et augmentez l’offset de la taille de page. La limite de `list` et `list_related` est comprise entre 1 et 1 000, l’offset doit être positif ou nul.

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

`Database.migrate` attend tout l’historique, numéroté de 1 à N sans trou et dans l’ordre. Il applique les migrations manquantes dans une transaction et enregistre leurs versions dans `vr_migrations`. Déclarez la table parente avant la table qui la référence. Pour une reprise de données, utilisez `new Migration.data (n, connection => { ... })` entre les versions de schéma concernées ; la transformation et sa version sont validées ou annulées ensemble.

### Changer le type ou la nullabilité d’une colonne

Utilisez `valareborn makemigrations avant.snapshot apres.snapshot
--change-column commandes.quantite --version 4 --output migration_4.vala`
pour une colonne texte ou entière. La colonne doit conserver son nom et
être le seul changement entre les deux instantanés. La proposition utilise
`Migration.change_column`, à laquelle on peut aussi fournir directement
les anciennes colonnes de la table et la nouvelle définition du champ.

Les chaînes converties en entiers doivent déjà être la représentation
décimale d’un entier signé 64 bits : `7` est accepté, `007` est refusé.
Si des lignes contiennent encore `NULL`, une migration qui rend le champ
obligatoire échoue. Utilisez une `Migration.data` pour corriger les valeurs
concernées avant d’appliquer la nouvelle définition.

PostgreSQL utilise `ALTER TABLE` et conserve les dépendances compatibles.
SQLite reconstruit uniquement une table dont les définitions correspondent
au modèle déclaré. Il conserve les identifiants, les index et les
déclencheurs explicites, et vérifie les clés étrangères avant validation.
Un schéma SQLite personnalisé (par exemple, une contrainte ou une valeur
par défaut ajoutée en SQL) est refusé et demande une migration dédiée.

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

Pour calculer une valeur différente pour chaque ligne existante, ajouter une contrainte à une colonne existante ou créer un index partiel ou d’expression, utilisez `new Migration (version, sqlite_sql, postgres_sql)`. Omettez la liste PostgreSQL si le SQL est commun aux deux moteurs. Les migrations SQL et déclaratives peuvent se suivre dans le même historique.

### Proposer une migration à partir des modèles

`valareborn makemigrations` compare deux instantanés produits par
`ModelSnapshot.capture`. Cette méthode lit les déclarations Vala et la CLI lit
uniquement les deux fichiers : ni la capture ni la génération ne se connectent
à une base. La proposition couvre l’ajout de colonnes entières, texte ou
clés étrangères nullables, la création de tables pour les nouveaux modèles
ou relations `ManyToMany`, la création d’index ordinaires ou uniques sur les
tables nouvelles ou existantes et les renommages de colonnes déclarés explicitement.
Les instantanés aux formats 1 et 2 restent lisibles ; la capture utilise le
format 3 lorsqu’un index unique est déclaré. Pour le texte,
l’instantané enregistre le type, la nullabilité et la longueur maximale.

Pour établir la référence d’un projet existant, partez de la révision des
modèles qui correspond à son historique de migrations avant votre
modification. Fournissez tous les modèles du projet et, le cas échéant, les
relations `ManyToMany` en deuxième argument. Versionnez l’instantané de
référence avec les migrations. Le fichier texte liste les tables, colonnes,
relations et index par nom, avec un en-tête de format versionné. Les libellés
d’affichage et l’ordre des déclarations n’influencent pas la comparaison.
En revanche, l’ordre des colonnes **dans** un index composé fait partie de
sa définition.

L’exemple ci-dessous ajoute `tasks.notes`, un champ « Notes » facultatif, et
crée l’index `tasks_notes_idx` sur `(notes, project_id)` dans une table déjà
peuplée. Placez le code dans `exemple-taches.vala`. Les migrations 1 et 2
contiennent le SQL historique figé : modifier le modèle `tasks` ne les change
pas.

```vala
using ValaReborn;

Database open_example () throws DatabaseError {
    string? dsn = Environment.get_variable ("VR_DATABASE_URL");
    return dsn == null ? new Database.sqlite ("exemple-taches.db") : new Database.postgres (dsn);
}

int main (string[] args) {
    try {
        var projects = new Model ("projects", "Projets", {
            new TextField ("name", "Nom")
        });
        var tasks = new Model.with_fields ("tasks", "Tâches", {
            new TextField ("title", "Titre"),
            new ForeignKey ("project_id", "Projet", projects)
        });
        string command = args.length == 2 ? args[1] : "";
        if (command == "snapshot") {
            print ("%s", ModelSnapshot.capture ({ projects, tasks }));
            return 0;
        }

        Migration[] history = {
            new Migration (1,
                { "CREATE TABLE projects (id INTEGER PRIMARY KEY, name TEXT NOT NULL CHECK (length(name) BETWEEN 1 AND 200))" },
                { "CREATE TABLE projects (id BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,"
                    + " name TEXT NOT NULL CHECK (length(name) BETWEEN 1 AND 200))" }),
            new Migration (2,
                { "CREATE TABLE tasks (id INTEGER PRIMARY KEY, title TEXT NOT NULL CHECK (length(title) BETWEEN 1 AND 200),"
                    + " project_id BIGINT NOT NULL REFERENCES projects (id) ON DELETE RESTRICT)" },
                { "CREATE TABLE tasks (id BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,"
                    + " title TEXT NOT NULL CHECK (length(title) BETWEEN 1 AND 200),"
                    + " project_id BIGINT NOT NULL REFERENCES projects (id) ON DELETE RESTRICT)" })
        };
        if (command == "seed") {
            var db = open_example ();
            db.migrate (history);
            int64 project = projects.insert (db, { "Refonte" });
            db.query ("INSERT INTO tasks (title, project_id) VALUES ($1, $2)",
                { "Maquette", project.to_string () });
            return 0;
        }
        #if MIGRATION_RELUE
            if (command == "migrate" || command == "verify") {
                var db = open_example ();
                if (command == "verify") {
                    var rows = tasks.list_related (db, { "project_id.name" });
                    foreach (var row in rows)
                        print ("%s|%s|%s\n", row.get (1), row.get (4), row.get (3) ?? "NULL");
                    bool sqlite = Environment.get_variable ("VR_DATABASE_URL") == null;
                    var indexes = db.query (sqlite
                        ? "SELECT name FROM pragma_index_list('tasks') WHERE name = 'tasks_notes_idx'"
                        : "SELECT indexname FROM pg_indexes WHERE schemaname = current_schema()"
                            + " AND tablename = 'tasks' AND indexname = 'tasks_notes_idx'");
                    if (indexes.length != 1) {
                        stderr.printf ("Index tasks_notes_idx absent\n");
                        return 1;
                    }
                    print ("%s\n", indexes[0].get (0));
                    return 0;
                }
                history += migration_3 ();
                db.migrate (history);
                return 0;
            }
        #endif
        stderr.printf ("Usage : exemple-taches snapshot|seed|migrate|verify\n");
    } catch (Error error) {
        stderr.printf ("%s\n", error.message);
    }
    return 1;
}
```

Avec un paquet Debian qui fournit `Model.add_index`, définissez la commande
de compilation comme suit dans le répertoire où vous avez enregistré l’exemple :

```sh
compiler_taches() {
    valac --pkg=valareborn --pkg=gio-2.0 --pkg=libsoup-3.0 \
         --vapidir="$(pkg-config --variable=vapidir valareborn)" \
          -X -lvalareborn -X -lsqlite3 -X -lpq -X -lcrypto -X -ljson-glib-1.0 \
         -o exemple-taches exemple-taches.vala "$@"
}
```

Si vous utilisez plutôt les sources, placez l’exemple à la racine du dépôt,
compilez ValaReborn dans `build`, puis utilisez cette variante :

```sh
compiler_taches() {
    valac --vapidir=build --pkg=valareborn --pkg=gio-2.0 --pkg=libsoup-3.0 \
        -X -Ibuild -X -Lbuild -X -lvalareborn -X -lsqlite3 -X -lpq -X -lcrypto -X -ljson-glib-1.0 \
        -o exemple-taches exemple-taches.vala "$@"
}
```

Compilez l’exemple et capturez l’instantané de référence avant de modifier le
modèle. Ajoutez cet instantané au dépôt avec l’historique auquel il correspond :

```sh
compiler_taches
./exemple-taches snapshot > models.snapshot
git add models.snapshot
```

Exécutez `./exemple-taches seed` une fois pour peupler une base de test neuve
avant la migration. Par défaut, l’exemple crée le fichier SQLite
`exemple-taches.db`. Pour PostgreSQL, créez une base de test vide et exportez
son DSN (par exemple `export VR_DATABASE_URL='dbname=exemple_taches'`) avant
`seed`. Gardez la même configuration pour `migrate` et `verify`. La base de
test sert à vérifier l’application ; la génération peut s’effectuer sans base.

Dans `exemple-taches.vala`, ajoutez une virgule après `new ForeignKey (…)`
puis ajoutez ce champ à `tasks` :

```vala
new TextField.optional ("notes", "Notes", 120)
```

Après la construction de `tasks`, avant la branche `snapshot`, déclarez l’index :

```vala
tasks.add_index ("tasks_notes_idx", { "notes", "project_id" });
```

Cette déclaration ne crée aucun index, y compris lors de `Model.create_table`.
Utilisez un nom distinct des tables et des autres index de l’instantané et
indiquez une ou plusieurs colonnes du modèle sans doublon (`id` est aussi
accepté). Si les colonnes figurent déjà dans l’instantané de référence, seule
la déclaration de l’index est nécessaire.

Recompilez et capturez le nouvel état dans un **autre fichier**. Donnez à
`--version` le prochain numéro dans votre historique. Si vous travaillez
depuis les sources, remplacez `valareborn` par `./tools/valareborn` :

```sh
compiler_taches
./exemple-taches snapshot > models.next.snapshot
valareborn makemigrations models.snapshot models.next.snapshot \
    --version 3 --output migration_3.vala
diff -u models.snapshot models.next.snapshot
cat migration_3.vala
```

Relisez les deux fichiers : le nouvel instantané passe au format 2 et
enregistre `tasks.notes` (`text`, `nullable`, `120`) ainsi que `tasks_notes_idx`
avec ses deux colonnes dans l’ordre déclaré. `migration_3.vala` doit définir
`migration_3 ()` avec `new Migration.schema (3, …)` et ces opérations :

```vala
new SchemaOperation.add_nullable_text_column ("tasks", "notes", 120),
new SchemaOperation.create_index ("tasks", "tasks_notes_idx", { "notes", "project_id" })
```

La longueur maximale de 120 caractères passe du modèle à l’instantané, puis
à l’opération proposée. Après application, SQLite et PostgreSQL acceptent
`NULL` et imposent cette limite en caractères Unicode, y compris lors d’une
écriture SQL directe. Sans valeur par défaut, les tâches déjà présentes ont
`NULL` dans `notes`. La proposition place les ajouts de colonnes avant les
créations d’index, pour que chaque colonne indexée existe au moment voulu.

Une fois la proposition approuvée, compilez-la avec l’application. La
commande `migrate` de l’exemple ajoute `migration_3 ()` après les migrations
1 et 2, inchangées, puis appelle **explicitement** `db.migrate (history)`.
Sur la base de test peuplée, vérifiez que la ligne et sa relation sont
conservées et que l’index existe :

```sh
compiler_taches -D MIGRATION_RELUE migration_3.vala
./exemple-taches migrate
./exemple-taches migrate
./exemple-taches verify
```

Sur les deux moteurs, `verify` affiche `Maquette|Refonte|NULL` puis
`tasks_notes_idx`. Le second lancement de `migrate` ne réapplique aucune
migration.

Après validation, remplacez l’instantané de référence par le nouvel état et
versionnez-le avec la migration relue et la modification du modèle :

```sh
mv models.next.snapshot models.snapshot
git add models.snapshot migration_3.vala exemple-taches.vala
```

La référence versionnée servira à la prochaine comparaison. La commande ne
modifie aucun instantané et n’écrase aucun fichier de migration. Deux états
identiques ne produisent aucun fichier.

Une fois `notes` dans l’instantané de référence, sa longueur maximale peut être
modifiée avec `--change-column tasks.notes`, dans une migration dédiée à cette
seule modification.

Les suppressions de colonnes, les suppressions ou renommages de tables, les
changements non déclarés de type ou de nullabilité et les modifications,
suppressions ou renommages de relations `ManyToMany` font également échouer la
génération.
Un index renommé, supprimé ou modifié (y compris un changement d’ordre de ses
colonnes) est signalé sans produire de migration, même si d’autres ajouts
sont possibles.
Écrivez les migrations d’index partiels ou d’expression à la main.
La génération n’inspecte pas la base existante : vérifiez à la relecture que
l’index proposé ne figure pas déjà dans une migration SQL de votre historique.

#### Ajouter un index unique

Déclarez un nouveau nom d’index et une ou plusieurs colonnes :

```vala
tasks.add_unique_index ("tasks_project_title_unique", { "project_id", "title" });
```

Capturez le nouvel instantané et lancez `makemigrations` comme pour un index
ordinaire. La proposition contient `SchemaOperation.create_unique_index`.
Ici, deux projets peuvent avoir une tâche de même titre, mais un projet ne
peut pas avoir deux tâches du même titre. Comme pour les index uniques SQL
par défaut sous SQLite et PostgreSQL, une clé qui contient `NULL` ne bloque
pas une autre clé contenant `NULL`.

Avant d’appliquer la migration, cherchez d’éventuels doublons dans la base :

```sql
SELECT project_id, title, COUNT(*)
FROM tasks
GROUP BY project_id, title
HAVING COUNT(*) > 1;
```

Pour une colonne nullable, excluez les clés qui contiennent `NULL` de cette
recherche. Si des clés non nulles sont en double, la base refuse la création :
`Database.migrate` annule la transaction sans inscrire de nouvelle version.
Corrigez les données, puis relancez la migration. Pour modifier l’unicité
d’un index existant du même nom, écrivez une migration manuelle.

#### Ajouter un champ obligatoire avec une valeur par défaut

Sur une table déjà déclarée dans `models.snapshot`, ajoutez par exemple un
champ `BooleanField` nommé `archived`, puis capturez `models.next.snapshot`.
Pour initialiser à `false` les lignes existantes sur SQLite et PostgreSQL :

```sh
valareborn makemigrations models.snapshot models.next.snapshot \
    --default tasks.archived=false --version 4 --output migration_4.vala
```

`--default TABLE.COLONNE=VALEUR` peut être répété. Il accepte `true` ou
`false` pour un booléen, un entier signé sur 64 bits, ou un texte imprimable
non vide respectant la longueur du champ. Pour un texte avec des espaces,
entourez l’argument complet de guillemets. La valeur reste le `DEFAULT SQL`
pour les futures insertions SQL qui omettent la colonne ; le modèle Vala
continue d’exiger une valeur. Une clé étrangère obligatoire ou une reprise
calculée ligne par ligne demande une migration manuelle. Le contrôle
`--check` signale l’écart sans avoir besoin du paramètre `--default`.

#### Ajouter deux modèles liés

Reprenez `exemple-taches.vala` après l’application de `migration_3.vala`. La
base contient déjà le projet `Refonte` et ses tâches. Capturez l’état complet
avant de déclarer les nouveaux modèles (il correspond à `models.snapshot`
si vous avez suivi l’exemple précédent) :

```sh
compiler_taches -D MIGRATION_RELUE migration_3.vala
./exemple-taches snapshot > models.before-tables.snapshot
```

Après la déclaration de l’index `tasks_notes_idx` et avant la branche
`snapshot`, ajoutez une version et un artefact. L’artefact dépend à la fois
de la nouvelle table `releases` et de la table existante `projects` :

```vala
var releases = new Model ("releases", "Versions", {
    new TextField ("name", "Nom", 80)
});
var artifacts = new Model.with_fields ("artifacts", "Artefacts", {
    new TextField ("name", "Nom", 120),
    new ForeignKey ("release_id", "Version", releases),
    new ForeignKey ("project_id", "Projet", projects)
});
artifacts.add_index ("artifacts_project_release_idx", { "project_id", "release_id" });
```

Dans la branche `snapshot`, passez les quatre modèles à la capture :

```vala
print ("%s", ModelSnapshot.capture ({ projects, tasks, releases, artifacts }));
```

Recompilez, capturez le nouvel état, générez puis relisez la proposition :

```sh
compiler_taches -D MIGRATION_RELUE migration_3.vala
./exemple-taches snapshot > models.with-tables.snapshot
valareborn makemigrations models.before-tables.snapshot models.with-tables.snapshot \
    --version 4 --output migration_4.vala
diff -u models.before-tables.snapshot models.with-tables.snapshot
cat migration_4.vala
```

Vérifiez que `migration_4 ()` contient les opérations suivantes, dans cet
ordre :

```vala
new SchemaOperation.create_table ("releases", {
    new SchemaColumn.text ("name", 80)
}),
new SchemaOperation.create_table ("artifacts", {
    new SchemaColumn.text ("name", 120),
    new SchemaColumn.foreign_key ("project_id", "projects"),
    new SchemaColumn.foreign_key ("release_id", "releases")
}),
new SchemaOperation.create_index ("artifacts", "artifacts_project_release_idx", { "project_id", "release_id" })
```

Chaque table reçoit automatiquement sa clé primaire `id`. Les définitions
de colonnes, les clés étrangères et l’index sont inscrits dans la migration :
modifier ensuite les modèles ne la change pas. Les tables référencées sont
créées avant celles qui en dépendent ; les index viennent après toutes les
créations de tables et tous les ajouts de colonnes. En cas de cycle entre
nouvelles tables, la commande signale la chaîne de dépendances et ne produit
aucun fichier. Écrivez alors la migration à la main.

Après relecture, ajoutez `history += migration_4 ();` juste après
`history += migration_3 ();` dans la commande `migrate` de l’exemple.
Compilez les deux fichiers générés, puis appliquez l’historique à la **même
base peuplée**, sans relancer `seed` :

```sh
compiler_taches -D MIGRATION_RELUE migration_3.vala migration_4.vala
./exemple-taches migrate
./exemple-taches migrate
./exemple-taches verify
```

Les deux nouvelles tables sont initialement vides. `verify` affiche encore
`Maquette|Refonte|NULL` et `tasks_notes_idx` ; la seconde commande `migrate`
ne rejoue pas la création. Après validation, remplacez `models.snapshot` par
`models.with-tables.snapshot` et versionnez-le avec `migration_4.vala` et les
déclarations mises à jour.

#### Ajouter une clé étrangère nullable à une table peuplée

Après la migration 4, supposez qu’une tâche puisse être rattachée à une version.
Gardez `models.snapshot` comme référence et ajoutez ce champ à `tasks` :

```vala
new ForeignKey ("release_id", "Version", releases, true)
```

Dans l’exemple, déclarez `releases` avant `tasks`. Capturez le nouvel état
et relisez la proposition :

```sh
compiler_taches -D MIGRATION_RELUE migration_3.vala migration_4.vala
./exemple-taches snapshot > models.next.snapshot
valareborn makemigrations models.snapshot models.next.snapshot \
    --version 5 --output migration_5.vala
diff -u models.snapshot models.next.snapshot
cat migration_5.vala
```

Vérifiez que la migration contient
`new SchemaOperation.add_nullable_foreign_key_column ("tasks", "release_id", "releases")`.
Ajoutez `history += migration_5 ();` juste après `history += migration_4 ();`
dans la commande `migrate` et appliquez la migration explicitement :

```sh
compiler_taches -D MIGRATION_RELUE migration_3.vala migration_4.vala migration_5.vala
./exemple-taches migrate
```

`SELECT title, release_id FROM tasks;` montre que les tâches existantes sont
conservées et que leurs nouvelles valeurs sont `NULL`. Une valeur non nulle
doit pointer vers un `releases.id` existant ; une version utilisée ne peut
pas être supprimée (`ON DELETE RESTRICT`). La table cible peut aussi être créée
par la même proposition : sa création précède l’ajout de la clé étrangère.
L’ajout d’une clé étrangère obligatoire ou la modification de la cible d’une
clé existante requiert une migration manuelle. Après validation, versionnez le
nouvel instantané avec la migration et le modèle.

#### Ajouter une relation `ManyToMany`

Après la migration 5 et la mise à jour de `models.snapshot`, associez chaque
tâche à plusieurs artefacts en déclarant cette relation avant la commande
`snapshot` :

```vala
var task_artifacts = new ManyToMany ("task_artifacts", tasks, artifacts);
```

Passez la relation à la capture avec les modèles :

```vala
print ("%s", ModelSnapshot.capture ({ projects, tasks, releases, artifacts }, { task_artifacts }));
```

Capturez le nouvel état, générez la migration et relisez-la :

```sh
compiler_taches -D MIGRATION_RELUE migration_3.vala migration_4.vala migration_5.vala
./exemple-taches snapshot > models.next.snapshot
valareborn makemigrations models.snapshot models.next.snapshot \
    --version 6 --output migration_6.vala
diff -u models.snapshot models.next.snapshot
cat migration_6.vala
```

La migration contient les deux opérations suivantes :

```vala
new SchemaOperation.create_many_to_many_table ("task_artifacts", "tasks", "artifacts"),
new SchemaOperation.create_index ("task_artifacts", "task_artifacts_target_idx", { "target_id" })
```

Lorsque les tables référencées sont elles aussi nouvelles, la commande les
place avant la table de liaison. La paire `(source_id, target_id)` constitue
la clé primaire. Les deux clés étrangères suppriment la liaison en cascade
quand une tâche ou un artefact est supprimé. L’index ordinaire sur `target_id`
est créé après les tables.

Après relecture, ajoutez `history += migration_6 ();` après la migration 5
dans la commande `migrate` et appliquez explicitement la migration :

```sh
compiler_taches -D MIGRATION_RELUE migration_3.vala migration_4.vala migration_5.vala migration_6.vala
./exemple-taches migrate
```

La table `task_artifacts` est initialement vide. Les tâches et les artefacts
existants sont conservés. Versionnez le nouvel instantané avec la migration
relue et la déclaration de la relation.

#### Renommer une colonne sans perdre ses valeurs

Après la migration 6, gardez `models.snapshot` comme référence. Dans
`exemple-taches.vala`, renommez le champ `notes` en `details` en conservant
son type `TextField.optional` et sa longueur maximale de 120 caractères. Dans
la déclaration de `tasks_notes_idx`, remplacez `notes` par `details`, sans
changer le nom de l’index ni l’ordre de ses colonnes.

Capturez le nouvel état, puis indiquez le renommage avec
`--rename-column TABLE.ANCIENNE:NOUVELLE` :

```sh
compiler_taches -D MIGRATION_RELUE migration_3.vala migration_4.vala migration_5.vala migration_6.vala
./exemple-taches snapshot > models.next.snapshot
valareborn makemigrations models.snapshot models.next.snapshot \
    --rename-column tasks.notes:details --version 7 --output migration_7.vala
diff -u models.snapshot models.next.snapshot
cat migration_7.vala
```

Sans cette option, la commande signale la disparition de `tasks.notes` sans
générer de fichier. L’ancienne colonne doit figurer uniquement dans le
premier instantané et la nouvelle uniquement dans le second, avec la même
définition (type, nullabilité, longueur ou cible selon le champ). L’option peut
être répétée pour des renommages indépendants. Les chaînes de renommages,
échanges de noms et renommages de `id` ne sont pas pris en charge.

Vérifiez que `migration_7 ()` contient
`new SchemaOperation.rename_column ("tasks", "notes", "details")`.
SQLite et PostgreSQL mettent à jour l’index existant lors du renommage :
la proposition ne contient donc aucune recréation de `tasks_notes_idx`.
Renommer l’index lui-même ou réordonner ses colonnes reste à traiter
manuellement.

Après relecture, ajoutez `history += migration_7 ();` après la migration 6
dans la commande `migrate` et appliquez la migration à la même base :

```sh
compiler_taches -D MIGRATION_RELUE migration_3.vala migration_4.vala migration_5.vala \
    migration_6.vala migration_7.vala
./exemple-taches migrate
```

Sur la base peuplée, `SELECT title, details FROM tasks;` montre les valeurs
auparavant stockées dans `notes`. Vérifiez la conservation d’une valeur non
nulle en renseignant `notes` avant l’application. Après validation,
versionnez le nouvel instantané avec la migration et le modèle.

#### Supprimer une colonne, un index ou une table

Les suppressions ne sont jamais déduites automatiquement. Sans option,
`makemigrations` signale l’écart et n’écrit aucun fichier. Déclarez chaque
suppression explicitement :

```sh
valareborn makemigrations models.snapshot models.next.snapshot \
    --drop-index tasks_notes_idx \
    --drop-column tasks.notes \
    --drop-table task_artifacts \
    --version 8 --output migration_8.vala
```

- `--drop-index INDEX` supprime un index présent uniquement dans l’ancien
  instantané. Si l’index utilise une colonne supprimée, déclarez l’index en
  premier.
- `--drop-column TABLE.COLONNE` supprime une colonne ordinaire. La colonne
  `id` et une colonne renommée ne peuvent pas être supprimées avec cette
  option.
- `--drop-table TABLE` supprime une table ou une table de liaison
  `ManyToMany`. Pour une relation retirée, utilisez le nom de sa table de
  liaison. Les tables sont ordonnées pour supprimer d’abord celles qui
  référencent les autres.

Toute table, relation, colonne ou index disparu doit être déclaré. Une
déclaration en double, un élément encore présent ou un nom inconnu fait
échouer la commande. La suppression d’une table supprime aussi ses index :
n’ajoutez pas `--drop-index` pour ceux-ci. Si une table ou une relation
conservée référence une table supprimée, la commande refuse la proposition ;
supprimez aussi la table dépendante ou utilisez une migration SQL manuelle.

La migration générée exécute les index, puis les colonnes, puis les tables :

```vala
new SchemaOperation.drop_index ("tasks_notes_idx"),
new SchemaOperation.drop_column ("tasks", "notes"),
new SchemaOperation.drop_table ("task_artifacts")
```

`--check` accepte ces options et vérifie que les seules différences sont bien
celles déclarées, sans écrire de fichier. Ces opérations sont destructives :
sauvegardez la base et relisez la migration avant de l’appliquer.

#### Vérifier l’instantané en CI

Dans la CI de l’application, compilez le programme de capture avec les modèles
du commit à vérifier. Conservez `models.snapshot` comme référence versionnée
et écrivez la nouvelle capture dans un fichier distinct :

```sh
./exemple-taches snapshot > models.ci.snapshot
valareborn makemigrations models.snapshot models.ci.snapshot --check
```

Le code de sortie est `0` si les deux instantanés décrivent le même schéma.
Le moindre écart renvoie `1`. Si une migration peut être proposée, la commande
le signale sur la sortie d’erreur ; sinon, elle donne le diagnostic habituel
(par exemple une colonne supprimée ou un changement de type). Un fichier
manquant ou un instantané invalide renvoie également `1`, avec un diagnostic
distinct.

`--check` ne se connecte pas à la base, n’écrit aucun fichier et ne prend
ni `--version` ni `--output`. Pour préparer une migration, relancez la commande
sans `--check`, avec son numéro et son fichier de sortie.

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

## Requêtes composables, plans de migration et sauvegardes

`model.query()` renvoie un constructeur immuable `Query` enchaînant `filter`,
`where`, `search`, `with_membership`, `select`, `distinct`, `order` / `order_by`
(`SortOrder` multi-colonnes), `limit`, `offset`, `page(page, size)` et
exécutant `list`, `first`, `count`, `exists` ou `aggregate` (avec
`HavingFilter`). `Filter` propose aussi `Filter.not`, `Filter.compare_columns`
(y compris sur chemins de clés étrangères), `Filter.between`, `Filter.ilike`,
`Filter.in_subquery` et `Filter.exists_subquery`.

### Recherche plein texte portable (`FullTextIndex`)

Déclarez un index plein texte sur une ou plusieurs colonnes `TextField` d’un
modèle et créez-le via une migration additive réversible :

```vala
var index = new FullTextIndex (articles, "articles_fts", { "title", "body" });

database.migrate ({
    articles.create_table (1),
    index.migration (2)
});

// Recherche classée par pertinence, composable avec Filter et AccessPolicy :
var hits = articles.query ()
    .search (index, "guide serveur")
    .filter (new Filter ("published", "1"))
    .page (1, 20)
    .list (database);
```

- **SQLite** : table virtuelle `FTS5` (`content=<table>`, `content_rowid='id'`,
  `unicode61`) maintenue automatiquement par déclencheurs `INSERT`/`UPDATE`/`DELETE`,
  requêtes paramétrées `MATCH` et tri par pertinence `rank` (`bm25`). Si FTS5
  est absent du binaire SQLite, un repli paramétré `LOWER(...) LIKE ...` prend
  le relais.
- **PostgreSQL** : index d’expression `GIN` sur
  `to_tsvector('simple', coalesce(col, '') || ...)`, filtrage par
  `plainto_tsquery('simple', $1)` et tri par pertinence `ts_rank_cd`.
- **Sécurité des requêtes** : `FullTextIndex.sanitize_query (terms)` extrait
  uniquement les jetons alphanumériques et les protège contre les opérateurs
  FTS5 (`"`, `*`, `-`, `:`, `OR`, parenthèses) ainsi que toute injection SQL.
  `index.rebuild (database)` reconstruit l’index SQLite ou vérifie l’index
  PostgreSQL. Un `FullTextIndex` peut également être branché dans le
  back-office d’administration via `AdminModelPolicy.enable_search (index)`.

Pour préparer et contrôler une mise à niveau :

- `valareborn makemigrations PREVIOUS CURRENT --plan` affiche le plan
  d’opérations, sa destructivité et sa réversibilité automatique sans écrire de
  fichier ; `--reversible` génère `.with_rollback_schema (...)` pour les
  migrations non destructives et `--depends-on N` déclare les prérequis.
- `db.plan_migrations (history)` et `db.plan_rollback (history, target)`
  produisent un `MigrationPlan` en lecture seule (`format_sql()`,
  `format_summary()`).
- `db.rollback_to (history, target)` défait atomiquement les migrations
  réversibles jusqu’à `target`.
- Pour les évolutions destructives, `DatabaseBackup.capture` / `restore`
  sauvegardent et restaurent les données des modèles et relations en JSON sur
  SQLite et PostgreSQL (avec resynchronisation des séquences PostgreSQL), et
  `db.backup_sqlite (path)` crée une copie SQLite cohérente via `VACUUM INTO`.

## Tâches différées durables et stockage de médias

Ajoutez `JobQueue.migration (version)` (table `vr_jobs`) pour planifier des
tâches de fond dans la même transaction que vos données métier :

```vala
database.transaction (conn => {
    int64 id = orders.insert (conn, { reference, "0" });
    JobQueue.enqueue (conn, "confirm_order", id.to_string (),
        new JobOptions ("confirm-" + id.to_string (), 5));
});
```

L’index unique partiel `(kind, idempotency_key)` évite les doublons lors d’une
relance. Les travailleurs prennent les tâches avec `FOR UPDATE SKIP LOCKED`
sur PostgreSQL et `BEGIN IMMEDIATE` sur SQLite, réessaient avec un backoff
exponentiel borné, basculent en état `DEAD` après `max_attempts` (`retry_dead`
permet de les relancer) et exposent leurs métriques via `format_metrics (db)`.
`queue.start (db, executor)` exécute la file sans bloquer la boucle HTTP.

Ajoutez `MediaStore.migration (version)` (table `vr_media`) avec
`new LocalMediaBackend (dossier)` pour stocker des fichiers sous clés opaques
shardées avec contrôle de taille et de signatures MIME (`detect_mime`),
téléchargement privé filtré par `AccessPolicy` (`serve_download`,
`remove_authorized`) et nettoyage des fichiers orphelins (`cleanup_orphans`).

## SQL direct

Pour une requête qui traverse une relation plusieurs-à-plusieurs ou utilise une sous-requête libre, utilisez `db.query (sql, values)`. Employez les paramètres `$1`, `$2`, etc. sur les deux moteurs. Ces appels sont synchrones. Pour exécuter un travail SQL hors de la boucle serveur, utilisez `Application.run_database` avec un `DatabaseExecutor` et la connexion fournie au travail. Copiez les entrées avant de lancer le travail ; ne transférez ni le message libsoup ni une connexion ouverte au thread.
