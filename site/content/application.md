## Créer mon premier projet

### Installer ValaReborn sur Debian 13 (amd64)

[Télécharger ValaReborn 0.1.0-rc.7 pour Debian 13 amd64 (.deb)](https://github.com/guyyannvectol/valareborn/releases/download/v0.1.0-rc.7/valareborn_0.1.0-rc.7_amd64.deb).

Dans le dossier qui contient le paquet téléchargé :

```sh
sudo apt update
sudo apt install ./valareborn_0.1.0-rc.7_amd64.deb
```

APT installe les outils Vala et les bibliothèques nécessaires. Vous pouvez
créer votre projet dans le dossier de votre choix.

Vous utilisez un autre système ou une autre architecture ? Consultez le
[guide d’installation avancé](/docs/installation/).

### Créer et lancer l’application

```sh
valareborn new mon-app
cd mon-app
valareborn run
```

Ouvrez l’adresse affichée dans le terminal, normalement
[http://127.0.0.1:8080/](http://127.0.0.1:8080/). Le serveur rend la page
**Bienvenue dans ValaReborn**. Essayez **Ouvrir le formulaire** : entrez
`Camille`, puis cliquez sur **Envoyer** pour voir **Bonjour, Camille !**.
Revenez à l’accueil, ouvrez le compteur et cliquez sur **Incrémenter** :
le compteur passe de 0 à 1.

Le serveur écoute uniquement sur votre machine. Sur Linux, `valareborn run`
nettoie les anciens serveurs de développement orphelins du même projet.
Si un autre service occupe le port, essayez `PORT=9000 valareborn run`.

Pour éditer `pages/counter.vr` dans VSCodium, installez
[l’extension ValaReborn Pages](/docs/editeurs/#pages-valareborn-vr) et ouvrez
le dossier du projet. Dans la page, essayez `Ctrl+Espace` après
`@rendermode Inte` pour voir les suggestions de mode de rendu.

### Modifier l’accueil sans arrêter `run`

Gardez `valareborn run` et l’onglet de l’accueil ouverts. Dans
`pages/home.vr`, remplacez la ligne du titre par :

```html
<h1>Bonjour depuis mon-app</h1>
```

Sauvegardez le fichier : ValaReborn recompile l’application, redémarre le
serveur et recharge automatiquement l’onglet. Si la compilation échoue,
la dernière version valide reste accessible et le diagnostic apparaît
dans le terminal et dans l’onglet. Corrigez l’erreur et sauvegardez pour
retrouver le rechargement. L’état serveur en mémoire, comme la valeur du
compteur, est réinitialisé à chaque redémarrage.

### Où sont le HTML et le Vala ?

| Fichier | Rôle |
| --- | --- |
| `pages/home.vr` | HTML de l’accueil, rendu côté serveur. |
| `pages/counter.vr` | Compteur interactif : le bouton `@onclick="incrementer"` appelle une méthode Vala. |
| `pages/form.vr` | HTML et logique Vala pour afficher le formulaire et ses résultats. |
| `main.vala` | Démarrage, déclaration des routes et validation du formulaire. |

Dans une page `.vr`, le bloc facultatif `@code` contient le Vala et se place
après le HTML. `{{ expression }}` insère une chaîne Vala échappée dans le texte
ou un attribut entre guillemets. Pour ajouter une page routée, déclarez
`@component`, `@page` et, selon vos besoins, `@title`, `@rendermode` et
`@prerender`. Ajoutez le fichier à la liste `pages` de `meson.build` et
appelez `NomDePage.register (app)` dans `main.vala`.

Pour passer le compteur au mode WebAssembly, suivez
[l’exemple du premier composant](/docs/premier-composant/#executer-le-compteur-dans-le-navigateur).
Le build génère le module automatiquement pour les pages compatibles.

### Continuer avec un projet créé avec rc.2

Après la mise à jour du paquet, lancez `valareborn run` depuis votre projet
existant. Ses fichiers restent intacts : l’accueil est toujours dans
`Home.render()` dans `main.vala`. Pour voir une modification, arrêtez `run`
avec `Ctrl+C`, modifiez le fichier, relancez `valareborn run`, puis rechargez
la page. Le modèle généré avec rc.3 inclut les pages `.vr` et le rechargement
automatique ; créez un projet dans un nouveau dossier pour l’essayer.
