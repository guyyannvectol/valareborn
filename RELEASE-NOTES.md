# ValaReborn 0.17.0

## Initialisation asynchrone des composants serveur

`Component.on_mount_async(Cancellable cancellable)` s’exécute de façon
asynchrone lorsqu’un composant serveur s’attache à un circuit WebSocket
actif (ou lors d’une insertion dynamique dans un circuit vivant).
`Component.request_render()` fonctionne désormais aussi en dehors d’un
événement synchrone sur un circuit actif, avec regroupement sur la boucle
principale et réconciliation des enfants dynamiques. La fermeture du circuit
ou le démontage d’un enfant annule automatiquement son `Cancellable`.

## Liaison bidirectionnelle avec validation

Les pages `.vr` serveur prennent en charge `@bind="champ"` (événement
`change`), `@bind:input="champ"` (frappe en direct) et `@bind:after="methode"`
sur `<input>` (texte et `type="checkbox"`), `<textarea>` et `<select>`.
`web/runtime.js` synchronise la sélection des `<select>`, préserve le focus
et la position du curseur lors des remplacements de vue, et autorise la
soumission d’un `<form @onsubmit="…">` sans champ `vr-payload`.

`FormData.memory()`, `FormData.set_value()` et `FormSchema.validate_field()`
permettent de réutiliser directement les règles `FormSchema` pour la
validation champ par champ et globale des composants interactifs.

## Extension maîtrisée de la syntaxe `.vr`

Les gabarits `.vr` prennent en charge les blocs conditionnels `@if` / `@else`
/ `@endif` (y compris en WebAssembly automatique pour un champ `bool` ou
`!champ`) ainsi que `@foreach element in expression` / `@endforeach` sur les
composants serveur et statiques sans `@state`. Les correspondances de sources
et la reprise en cours de saisie sont maintenues pour `valac` et l’éditeur.
La démo expose `/formulaire-interactif/` (`examples/interactive_form.vr`).

## Mise à niveau depuis 0.16.0

Aucune migration de base de données n’est requise. Les méthodes virtuelles
ajoutées (`on_mount_async`) et les helpers `FormData` / `FormSchema` sont
rétrocompatibles. Actualisez le runtime embarqué pour `@bind` et la
synchronisation des `<select>`.

| Fichier | Usage |
| --- | --- |
| `valareborn_0.17.0_amd64.deb` | Installation sur Debian 13 amd64 |
| `valareborn-0.17.0.tar.gz` | Compilation depuis les sources |
| `valareborn-pages-0.1.9.vsix` | Extension `.vr` pour VSCodium et VS Code, version inchangée |
