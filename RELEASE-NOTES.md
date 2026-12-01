# ValaReborn 0.1.0-rc.6

Sur Linux, un serveur de développement s’arrête si son superviseur
disparaît. Au lancement suivant, `valareborn run` arrête les anciens
workers du même projet et nettoie leurs sessions, même si le projet a été
supprimé puis recréé au même chemin. Une seconde commande `run`, avec ou
sans `--no-reload`, est refusée avant Meson tant que le build est utilisé.

Dans un projet généré, remplacez `@rendermode InteractiveServer` par
`@rendermode InteractiveWebAssembly` dans `pages/counter.vr`. ValaReborn
compile et sert automatiquement le module ; le clic s’exécute dans le
navigateur. La compilation automatique prend en charge les clics et un
champ `int`. Un composant peut toujours fournir son propre module.

Sur Debian, installez `clang`, `lld` et `wasi-libc` pour compiler les pages
WebAssembly. La compilation et le rechargement des projets serveur
continuent de fonctionner sans ces outils.

| Fichier | Usage |
| --- | --- |
| `valareborn_0.1.0-rc.6_amd64.deb` | Installation sur Debian 13 amd64 (version APT `0.1.0~rc.6`) |
| `valareborn-0.1.0-rc.6.tar.gz` | Compilation depuis les sources |

Chaque fichier est accompagné de sa somme SHA-256 (`.sha256`).
