# ValaReborn 0.2.0

Les pages déclaratives `.vr` peuvent compiler automatiquement une liste
interactive en WebAssembly à partir de `@state` et `@foreach`. Le même
composant Vala fonctionne côté serveur, dans le navigateur ou en mode Auto.

- La démo `/liste-declarative/` compare les trois modes interactifs. Le
  formulaire transmet le texte saisi et le bouton de suppression transmet
  l’identifiant de la ligne. Chaque montage a son propre état ; une transition
  refusée conserve la liste précédente.
- Dans le mode `dev` de la démo, les montages WebAssembly peuvent retrouver leur
  état si leur clé reste identique et que le module recompilé accepte cet
  état. Les montages serveur redémarrent avec leur état initial.
- ValaReborn Pages 0.1.8 ajoute la coloration, la complétion et les diagnostics
  pour les listes déclaratives dans VSCodium.

Le paquet Debian permet toujours de lancer un projet SSR avec
`valareborn new` et `valareborn run`, sans clone du framework ni chaîne
WebAssembly.

Fichiers préparés pour la version GitHub :

| Fichier | Usage |
| --- | --- |
| `valareborn_0.2.0_amd64.deb` | Installation sur Debian 13 amd64 (version APT `0.2.0`) |
| `valareborn-0.2.0.tar.gz` | Compilation depuis les sources |
| `valareborn-pages-0.1.8.vsix` | Extension ValaReborn Pages pour VSCodium |

Chaque fichier est accompagné de sa somme SHA-256 (`.sha256`).
