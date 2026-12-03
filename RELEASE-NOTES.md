# ValaReborn 0.9.0

## Ajouter un champ obligatoire à une table peuplée

`valareborn makemigrations --default TABLE.COLONNE=VALEUR` propose l’ajout
d’un champ texte, entier ou booléen obligatoire sur SQLite et PostgreSQL.
La valeur renseigne les lignes existantes et reste le défaut SQL des
insertions qui omettent la colonne. Comme pour les autres propositions,
relisez la migration, inscrivez-la dans l’historique puis appliquez-la
explicitement avec `Database.migrate`. L’installation du paquet ne
modifie pas les bases de vos applications.

## Déclarer plusieurs champs en WebAssembly

Une page `.vr` sans `@state` peut déclarer plusieurs champs `int` et en
afficher les valeurs avec `{{ champ.to_string () }}`. Les composants qui
utilisent un seul entier conservent leur format d’état. Avec plusieurs
champs, un renommage ou un changement d’ordre rend l’ancien état
incompatible et le composant repart de son état initial.

## ValaReborn Pages 0.1.9

`valaReborn.valaPackages` rend disponibles les paquets Vala supplémentaires
dans les diagnostics et la complétion d’une page `.vr`.
`valaReborn.diagnosticSources` inclut les sources `.vala` et `.vr` du
projet dans les diagnostics. La page active est analysée avec son tampon ;
les sources associées sont lues sur disque.

| Fichier | Usage |
| --- | --- |
| `valareborn_0.9.0_amd64.deb` | Installation sur Debian 13 amd64 ; `valareborn new` et `valareborn run` démarrent un premier projet SSR sans clone ni chaîne WebAssembly |
| `valareborn-0.9.0.tar.gz` | Compilation depuis les sources |
| `valareborn-pages-0.1.9.vsix` | Extension `.vr` pour VSCodium et VS Code |

Chaque fichier est accompagné de sa somme SHA-256 (`.sha256`).
