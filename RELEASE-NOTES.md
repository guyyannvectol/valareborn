# ValaReborn 0.10.0

## Proposer des migrations d’index uniques

Déclarez un nouvel index avec `Model.add_unique_index`, par exemple
`tasks.add_unique_index ("tasks_project_title_unique", { "project_id", "title" })`.
`valareborn makemigrations` propose alors une opération
`SchemaOperation.create_unique_index`, sur une table existante ou nouvelle.
La capture utilise le format 3 pour les modèles qui déclarent un index
unique. Les instantanés aux formats 1 et 2 restent lisibles.

Sur SQLite et PostgreSQL, une clé non nulle en double fait échouer la
migration. La transaction est annulée sans nouvelle entrée dans
`vr_migrations` ; corrigez les doublons avant de relancer. Comme pour les
index uniques SQL par défaut, plusieurs clés contenant `NULL` sont
autorisées. L’application des migrations reste explicite : installer le
paquet ne modifie pas les bases de vos applications.

La modification de l’unicité d’un index existant du même nom se fait
encore avec une migration manuelle.

| Fichier | Usage |
| --- | --- |
| `valareborn_0.10.0_amd64.deb` | Installation sur Debian 13 amd64 ; le premier projet SSR démarre sans clone ni chaîne WebAssembly |
| `valareborn-0.10.0.tar.gz` | Compilation depuis les sources |
| `valareborn-pages-0.1.9.vsix` | Extension `.vr` pour VSCodium et VS Code, identique à celle du framework 0.9.0 |

Chaque fichier est accompagné de sa somme SHA-256 (`.sha256`).
