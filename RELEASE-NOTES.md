# ValaReborn 0.12.0

## Supprimer des colonnes, des index et des tables

`SchemaOperation` fournit `drop_index`, `drop_column` et `drop_table`.
`valareborn makemigrations` ne déduit jamais une suppression : elle doit être
déclarée avec `--drop-index`, `--drop-column` ou `--drop-table`. Sans option,
la commande signale l’écart et n’écrit aucun fichier.

```sh
valareborn makemigrations models.snapshot models.next.snapshot \
    --drop-index tasks_notes_idx \
    --drop-column tasks.notes \
    --drop-table task_artifacts \
    --version 8 --output migration_8.vala
```

Les tables de liaison `ManyToMany` se suppriment avec leur nom de table.
Les index, les colonnes puis les tables sont exécutés dans cet ordre ; les
tables sont ordonnées pour retirer d’abord celles qui en référencent d’autres.
La suppression d’une table retire aussi ses index. Une déclaration en double,
un élément encore présent ou un nom inconnu fait échouer la commande. Une
table ou une relation conservée qui référence une table supprimée doit être
traitée manuellement. `--check` accepte ces options sans écrire de fichier.

La 0.12.0 ne modifie pas le schéma par rapport à 0.11.0. Une base 0.11.0 peut
donc être mise à niveau sans migration obligatoire ; la nouvelle version
ajoute uniquement la possibilité de préparer explicitement une suppression.

| Fichier | Usage |
| --- | --- |
| `valareborn_0.12.0_amd64.deb` | Installation sur Debian 13 amd64 ; le premier projet SSR démarre sans clone ni chaîne WebAssembly |
| `valareborn-0.12.0.tar.gz` | Compilation depuis les sources |
| `valareborn-pages-0.1.9.vsix` | Extension `.vr` pour VSCodium et VS Code, identique à celle du framework 0.11.0 |

Chaque fichier est accompagné de sa somme SHA-256 (`.sha256`).
