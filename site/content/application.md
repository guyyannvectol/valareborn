## Créer mon premier projet

### Installer ValaReborn sur Debian 13 (amd64)

[Télécharger le paquet ValaReborn 0.1.0-rc.2 pour Debian 13 amd64 (.deb)](https://github.com/guyyannvectol/valareborn/releases/download/v0.1.0-rc.2/valareborn_0.1.0-rc.2_amd64.deb).

Ouvrez un terminal dans le dossier qui contient le fichier téléchargé et lancez :

```sh
sudo apt update
sudo apt install ./valareborn_0.1.0-rc.2_amd64.deb
```

APT installe aussi les outils Vala et les bibliothèques nécessaires. Vous pouvez
ensuite créer votre projet dans le dossier de votre choix.

Vous utilisez un autre système ou une autre architecture ? Consultez le
[guide d’installation avancé](/docs/installation/).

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

### Modifier la page d’accueil avec le paquet `0.1.0-rc.2`

Arrêtez le serveur avec `Ctrl+C`. Dans `mon-app/main.vala`, cherchez
`Home.render()` et modifiez le texte **Bienvenue dans ValaReborn**. Le même
fichier contient la route et le traitement du formulaire.

Depuis `mon-app`, relancez `valareborn run` et rechargez la page dans votre
navigateur. La commande réutilise le dossier `build/` et recompile les
fichiers qui ont changé.

### Pages `.vr` et rechargement automatique (version de développement)

Les nouveaux projets générés par la version de développement placent leur
HTML dans `pages/`, avec la logique Vala dans un bloc `@code` si nécessaire :

| Fichier | Rôle |
| --- | --- |
| `pages/home.vr` | Accueil rendu en SSR statique. |
| `pages/counter.vr` | Compteur rendu en mode serveur interactif. |
| `pages/form.vr` | Vue du formulaire, alimentée par le traitement HTTP. |
| `main.vala` | Démarrage, déclaration des routes et validation du formulaire. |

Lancez `valareborn run`, ouvrez la page, puis modifiez le titre dans
`pages/home.vr`. L’onglet se recharge à la sauvegarde. Une erreur laisse
la version précédente répondre et apparaît dans le terminal et dans
l’onglet. Le serveur redémarre à chaque nouveau build valide : le
compteur serveur repart de zéro.

Une page routée déclare `@component`, `@page`, éventuellement `@title`,
`@rendermode` et `@prerender true` ou `@prerender false`. Déclarez le fichier
dans la liste `pages` de `meson.build` et appelez `NomDePage.register (app)`
dans `main.vala`. `{{ expression }}` insère une chaîne Vala échappée dans
le texte ou un attribut HTML entre guillemets. Le bloc facultatif `@code`
se place après le HTML. Cette syntaxe compile des composants serveurs ;
les modes WebAssembly et Auto nécessitent toujours un module navigateur
compatible enregistré séparément.
