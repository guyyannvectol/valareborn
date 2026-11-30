# ValaReborn 0.1.0-rc.1

Première candidate distribuable en archive source : `valareborn-0.1.0-rc.1.tar.gz`
et `valareborn-0.1.0-rc.1.tar.gz.sha256`. Voir le
[parcours d’installation](README.md#installer-depuis-larchive-source).

- CLI `valareborn new` : accueil SSR et formulaire HTML avec validation côté serveur.
- Framework : composants SSR, interactifs serveur et WebAssembly/Auto, routes HTTP
  et middleware, export statique et PWA.
- Démonstration : ORM relationnel SQLite/PostgreSQL, administration avec comptes
  et permissions, groupes WebSocket avec diffusion Redis facultative.

**Prérequis.** Référence : Debian 13. Pour le serveur : Python 3, Vala, compilateur C,
Meson ≥ 1.2, Ninja, `pkg-config`, GLib ≥ 2.70, libsoup 3, SQLite, libpq et
OpenSSL ≥ 3. La démo WebAssembly ajoute Clang, `wasm-ld` et une libc WASI.

**Limites.** Distribution source, sans binaire précompilé. L’application générée
écoute en boucle locale et son formulaire ne persiste pas les données. Les circuits
de rendu restent en mémoire d’une instance. Compose/Nginx doit être vérifié
séparément avec un moteur de conteneurs opérationnel.
