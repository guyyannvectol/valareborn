# ValaReborn 0.11.0

## Comparer et rechercher dans l’ORM

`Model.list_where`, `Model.list_related_where` et
`Model.list_with_memberships_where` acceptent des `Filter` en plus des
`EqualFilter` existants. Le constructeur `Filter.compare` prend un
`FilterOperator` ; `Filter.like` et `Filter.not_like` transmettent un motif
comme paramètre SQL :

```vala
var rows = tasks.list_where (db, {
    new Filter.compare ("done", FilterOperator.EQUAL, "0"),
    new Filter.compare ("project_id", FilterOperator.NOT_EQUAL, null),
    new Filter.like ("title", "M%")
}, 20, 0);
```

Les opérateurs sont `EQUAL`, `NOT_EQUAL`, `LESS`, `LESS_OR_EQUAL`, `GREATER`,
`GREATER_OR_EQUAL`, `LIKE` et `NOT_LIKE`. Les valeurs restent normalisées par
le champ : entier, booléen `"0"`/`"1"` et identifiant positif. `null` n’est
accepté qu’avec `EQUAL` et `NOT_EQUAL`, où il produit `IS NULL` ou
`IS NOT NULL`. `LIKE` et `NOT_LIKE` ne s’appliquent qu’aux champs texte. Les
variantes `_where` suivent les chemins de clés étrangères, par exemple
`new Filter.like ("project_id.name", "Ref%")`.

Les filtres restent combinés par `AND`. Pour un `OR`, une agrégation ou une
sous-requête, utilisez `db.query` avec des paramètres liés. Les signatures
`list`, `list_related` et `list_with_memberships` sont conservées.

La version 0.11.0 ne modifie pas le schéma. Une base créée avec 0.10.0
fonctionne sans nouvelle migration ; `valareborn makemigrations --check`
signale l’équivalence des instantanés.

| Fichier | Usage |
| --- | --- |
| `valareborn_0.11.0_amd64.deb` | Installation sur Debian 13 amd64 ; le premier projet SSR démarre sans clone ni chaîne WebAssembly |
| `valareborn-0.11.0.tar.gz` | Compilation depuis les sources |
| `valareborn-pages-0.1.9.vsix` | Extension `.vr` pour VSCodium et VS Code, identique à celle du framework 0.10.0 |

Chaque fichier est accompagné de sa somme SHA-256 (`.sha256`).
