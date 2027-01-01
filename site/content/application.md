## Créer mon premier projet

### Installer ValaReborn sur Debian 13 (`amd64` et `arm64`)

Téléchargez le paquet `.deb` pour Debian 13 (`amd64` ou `arm64`) depuis la
[page des versions GitHub](https://github.com/guyyannvectol/valareborn/releases) :

- [ValaReborn 1.11.0 pour Debian 13 `amd64` (`.deb`)](https://github.com/guyyannvectol/valareborn/releases/download/v1.11.0/valareborn_1.11.0_amd64.deb) ([SHA-256](https://github.com/guyyannvectol/valareborn/releases/download/v1.11.0/valareborn_1.11.0_amd64.deb.sha256))
- [ValaReborn 1.11.0 pour Debian 13 `arm64` (`.deb`)](https://github.com/guyyannvectol/valareborn/releases/download/v1.11.0/valareborn_1.11.0_arm64.deb) ([SHA-256](https://github.com/guyyannvectol/valareborn/releases/download/v1.11.0/valareborn_1.11.0_arm64.deb.sha256))

Dans le dossier qui contient le paquet et son empreinte :

```sh
sha256sum -c "valareborn_1.11.0_$(dpkg --print-architecture).deb.sha256"
sudo apt update
sudo apt install "./valareborn_1.11.0_$(dpkg --print-architecture).deb"
```

Les projets existants conservent leurs droits directs. Pour activer les
[groupes administratifs](/docs/administration/), appliquez la
[migration facultative](/docs/donnees/) avant de changer de résolveur.

APT installe aussi les outils Vala et les bibliothèques nécessaires. Vous pouvez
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

### Ouvrir une page `.vr` dans VSCodium

Avec [VSCodium](https://vscodium.com/#install) déjà installé, téléchargez
le VSIX indiqué dans le [guide des éditeurs](/docs/editeurs/#pages-valareborn-vr).
Installez le fichier depuis **Extensions** → **…** → **Installer à partir de VSIX…**,
ou, depuis le dossier du projet :

```sh
codium --install-extension /chemin/vers/fichier.vsix
codium .
```

Ouvrez `pages/counter.vr`. Sans sauvegarder, essayez `Ctrl+Espace` après
`@rendermode Inte`, `<sec` ou `<button @on` pour obtenir les suggestions de
directive, de balise et d’événement. Essayez le mode `Invalide` pour voir
un diagnostic dans **Problèmes**, puis annulez vos modifications.

La coloration, les suggestions de directives et de HTML, et les diagnostics
`.vr` fonctionnent sans `vala-language-server`. Avec le paquet Debian installé,
`valac` vérifie également `@code` et `{{ … }}`. Pour obtenir des suggestions
de symboles Vala dans ces blocs, installez
[le serveur de langage Vala](/docs/editeurs/#pages-valareborn-vr).
Essayez alors `count.ab` dans le corps de `incrementer ()` : la suggestion
`abs` apparaît pendant la saisie.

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
| `main.vala` | Démarrage, fabrique `create_app ()`, déclaration des routes et validation du formulaire. |
| `tests/app_test.vala` | Tests d’intégration HTTP en Vala avec `ValaReborn.Testing.TestServer` et `TestClient`. |

Exécutez les tests Vala de l’application sans manipuler Meson :

```sh
valareborn test
# ou un test ciblé / parallélisme borné :
valareborn test app -j 1
```

Dans une page `.vr`, le bloc facultatif `@code` contient le Vala et se place
après le HTML. `{{ expression }}` insère une chaîne Vala échappée dans le texte
ou un attribut entre guillemets. Pour ajouter une page routée, déclarez
`@component`, `@page` et, selon vos besoins, `@title`, `@rendermode` et
`@prerender`. Ajoutez le fichier à la liste `pages` de `meson.build` et
appelez `NomDePage.register (app)` dans `main.vala`.
Si la page doit recevoir des données dans son constructeur, utilisez
[`@factory` avec `@page`](/docs/routage/#page-vr-avec-une-fabrique-typee).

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
