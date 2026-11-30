# ValaReborn 0.1.0-rc.2

Cette candidate introduit un paquet de développement pour Debian 13 amd64.
Il fournit la CLI, la bibliothèque statique et les fichiers nécessaires pour
créer et compiler une application sans télécharger les sources du framework.

| Fichier | Usage |
| --- | --- |
| `valareborn_0.1.0-rc.2_amd64.deb` | Installation sur Debian 13 amd64 (version APT `0.1.0~rc.2`) |
| `valareborn-0.1.0-rc.2.tar.gz` | Compilation depuis les sources |

Chaque fichier est accompagné de sa somme SHA-256 (`.sha256`). Pour démarrer
avec le paquet local :

```sh
sha256sum --check valareborn_0.1.0-rc.2_amd64.deb.sha256
sudo apt install ./valareborn_0.1.0-rc.2_amd64.deb
valareborn --version
valareborn new mon-app
cd mon-app
valareborn run
```

`valareborn run` compile l’application et affiche son adresse, par défaut
<http://127.0.0.1:8080/>. La page d’accueil est rendue côté serveur et
`/formulaire/` présente un formulaire avec validation serveur. Après une
modification de `main.vala`, arrêtez et relancez le serveur. Pour utiliser un
autre port : `PORT=9000 valareborn run`.

Le paquet installe les dépendances de compilation natives via APT. La démo
WebAssembly reste disponible depuis les sources et requiert Clang, `wasm-ld` et
une libc WASI. L’application générée écoute en boucle locale et son formulaire
ne persiste pas les données.
