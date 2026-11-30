## Créer mon premier projet

### Installer ValaReborn sur Debian 13

Si vous avez déjà un paquet `.deb` ValaReborn pour votre architecture, ouvrez un
terminal dans le dossier qui le contient et installez-le avec :

```sh
sudo apt install ./<paquet>.deb
```

Remplacez `<paquet>.deb` par le nom du fichier. APT installe aussi les outils
Vala et les bibliothèques nécessaires. Le projet serveur utilise la bibliothèque
installée et ne demande aucun outil WebAssembly.

Vous n’avez pas de paquet local ? Consultez le
[guide d’installation avancé](/docs/installation/) pour le construire ou utiliser les sources.

### Créer et lancer l’application

Dans votre dossier de travail :

```sh
valareborn new mon-app
cd mon-app
valareborn run
```

Ouvrez l’adresse affichée dans le terminal, normalement
[http://127.0.0.1:8080/](http://127.0.0.1:8080/). La page affiche
**Bienvenue dans ValaReborn**. Cliquez sur **Ouvrir le formulaire**, saisissez
`Camille`, puis cliquez sur **Envoyer** : la page affiche **Bonjour, Camille !**.

Le serveur écoute uniquement sur votre machine. Si le port est occupé,
essayez `PORT=9000 valareborn run`.

### Modifier la page d’accueil

Arrêtez le serveur avec `Ctrl+C`. Dans `mon-app/main.vala`, cherchez
`Home.render()` et modifiez le texte **Bienvenue dans ValaReborn**. Le même
fichier contient la route et le traitement du formulaire.

Depuis `mon-app`, relancez `valareborn run` et rechargez la page dans votre
navigateur. La commande réutilise le dossier `build/` et recompile les
fichiers qui ont changé.
