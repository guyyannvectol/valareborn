# ValaReborn 0.16.0

## Clés stables, enfants dynamiques et cycle de vie serveur

`Mount.key` et `Mount.keyed(key, create, update)` associent une identité
stable à chaque enfant serveur d’une fratrie. `Component.get_children()`
déclare une liste dynamique réconciliée côté serveur : insertion en tête,
permutation, mise à jour de paramètres via le rappel `update` et retrait
s’appliquent sans transférer l’état ni recréer les nœuds DOM existants
(trame `children\n` dans `web/runtime.js`). Une clé invalide ou dupliquée
renvoie `RenderError.INVALID_KEY`.

`Component.on_mount()` et `Component.on_unmount()` encadrent de façon
symétrique le montage, la suppression lors d’une réconciliation et la
fermeture ou l’expiration d’un circuit. La démo expose `/lignes/` pour
vérifier l’identité DOM et `/preparation-parite/` pour contrôler la parité
HTML octet pour octet entre `InteractiveServer`, `InteractiveWebAssembly`
et `InteractiveAuto`.

## Mesure du pilote privé sur SQLite et PostgreSQL

`Application.format_private_circuit_metrics()` expose au format Prometheus
les compteurs (`connects`, `events`, `conflicts`, `rejected`) et les
histogrammes des circuits privés (durée de transaction SQL, coût de rendu
sous verrou et durée totale). La passe de rendu redondante sur les circuits
privés est supprimée et la libération `dispose_page()` est systématique.

`tests/pilot_metrics.py` (exécuté sur SQLite et PostgreSQL dans la
validation) mesure la latence séquentielle, le coût du rendu sous verrou
SQL (~8 % sur PostgreSQL, ~12 % sur SQLite), les conflits optimistes et le
rejet `1011` en saturation de l’exécuteur.

## Mise à niveau depuis 0.15.0

Aucune migration de base de données n’est requise. Les méthodes virtuelles
`on_mount()`, `on_unmount()` et `get_children()` ont des implémentations
par défaut compatibles avec les composants existants. Actualisez le runtime
embarqué pour bénéficier des trames `children\n`.

| Fichier | Usage |
| --- | --- |
| `valareborn_0.16.0_amd64.deb` | Installation sur Debian 13 amd64 |
| `valareborn-0.16.0.tar.gz` | Compilation depuis les sources |
| `valareborn-pages-0.1.9.vsix` | Extension `.vr` pour VSCodium et VS Code, version inchangée |
