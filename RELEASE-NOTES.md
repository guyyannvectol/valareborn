# ValaReborn 0.1.0-rc.4

Le compteur généré par `valareborn new` lie son bouton directement à une
méthode Vala avec `@onclick="incrementer"`. Les formulaires interactifs
peuvent utiliser `@onsubmit="enregistrer"` pour transmettre le texte du champ
`vr-payload` à une méthode Vala. Les pages existantes utilisant
`data-vr-event` et `dispatch` restent compatibles.

ValaReborn Pages propose les deux attributs dans VS Code et VSCodium et
signale les références à des méthodes inconnues lorsque `valac` et les
bindings ValaReborn sont installés.

| Fichier | Usage |
| --- | --- |
| `valareborn_0.1.0-rc.4_amd64.deb` | Installation sur Debian 13 amd64 (version APT `0.1.0~rc.4`) |
| `valareborn-0.1.0-rc.4.tar.gz` | Compilation depuis les sources |
| `valareborn-pages-0.1.4.vsix` | Extension VS Code et VSCodium |

Chaque fichier est accompagné de sa somme SHA-256 (`.sha256`). Pour démarrer
avec le paquet local :

```sh
sha256sum --check valareborn_0.1.0-rc.4_amd64.deb.sha256
sudo apt install ./valareborn_0.1.0-rc.4_amd64.deb
valareborn --version
valareborn new mon-app
cd mon-app
valareborn run
```

`valareborn run` compile l’application et affiche son adresse, par défaut
<http://127.0.0.1:8080/>. Dans un nouveau projet, modifiez `pages/home.vr` ou
`main.vala` et sauvegardez. Lorsqu’une compilation produit un nouvel
exécutable, le serveur redémarre et les onglets ouverts se rechargent après
notification par WebSocket. L’état en mémoire du compteur est réinitialisé
au redémarrage. En cas d’erreur de compilation, la dernière version valide
continue de servir les pages.

Pour désactiver la surveillance : `valareborn run --no-reload`. Pour changer
de port : `PORT=9000 valareborn run`. Les projets générés par l’ancienne
version démarrent sans rechargement automatique.

Le paquet fournit la CLI, la bibliothèque statique et les outils nécessaires
au démarrage sans les sources du framework ni outillage WebAssembly. APT
installe les dépendances de compilation natives. La démo WebAssembly reste
disponible depuis les sources et requiert Clang, `wasm-ld` et une libc WASI.
L’application générée écoute en boucle locale et son formulaire ne persiste
pas les données.
