## Tester pendant le développement

Pour votre propre application, ajoutez les tests à votre projet Meson et exécutez `meson test -C build --print-errorlogs`. Vérifiez aussi le parcours dans un navigateur : le code serveur, le runtime et le cache WebAssembly ne s’exécutent pas dans le même environnement.

Dans le dépôt de ValaReborn, configurez la démo et les tests selon votre [installation](/docs/installation/), puis :

```sh
meson compile -C build
meson test -C build --print-errorlogs
```

Les tests Meson couvrent notamment le rendu, les modèles, l’application autonome et, si la démo est activée, les formulaires et les lectures asynchrones de l’administration. Par défaut, un test réussi n’atteste pas que le déploiement Compose ou toutes les variantes PostgreSQL et Chromium ont été exécutés.

## Valider une version du framework

Sur Linux, avec un compte non root, depuis le dépôt Git :

```sh
python3 tools/validate-release.py
```

La commande valide les fichiers suivis de `HEAD` dans un checkout temporaire. Commitez les changements à valider avant de la lancer. Utilisez un historique Git non superficiel contenant le commit de référence `67852a1` pour le scénario de migration de l’administration.

Préparez la chaîne de compilation de la démo, PostgreSQL avec ses outils serveur et client, Redis, Node.js ≥ 20 avec npm et les [dépendances Chromium de Playwright](https://playwright.dev/docs/browsers#install-system-dependencies). Préparez aussi Docker ou Podman avec Compose pour la vérification du déploiement, et l’accès au registre npm, au téléchargement Chromium et aux images de conteneurs. Le script lance ses propres services de test et n’a pas besoin des identifiants d’une base de production.

La validation couvre l’application autonome, SQLite et PostgreSQL, la migration d’une ancienne base, Redis entre deux instances, les parcours Chromium, le site de documentation et la pile Compose derrière Nginx. Les résultats sont affichés comme `RÉUSSI`, `ÉCHOUÉ` ou `IGNORÉ`. En local sans moteur de conteneurs, `--allow-missing-compose` autorise cette seule omission ; une version à distribuer doit passer sans cette option.

Pour vérifier uniquement l’archive candidate et l’application qu’elle permet de générer, préparez l’archive depuis le checkout, puis lancez :

```sh
bash tools/package-release.sh dist
(cd dist && sha256sum -c valareborn-0.1.0-rc.1.tar.gz.sha256)
python3 tools/validate-release.py --archive dist/valareborn-0.1.0-rc.1.tar.gz
```

Cette vérification utilise les dépendances serveur et ne requiert ni WebAssembly ni services externes.

Le job Debian de la CI construit également le `.deb`, puis exécute
`python3 tools/validate-release.py --deb /chemin/vers/paquet.deb` en root
dans un conteneur Debian 13 vierge avec Python 3. Seuls le paquet et les
scripts de test sont accessibles. Ce parcours vérifie l’installation,
le premier démarrage, l’accueil SSR, le formulaire, le conflit de port et
la recompilation après une modification.

## Vérifier un comportement dans le navigateur

Pour isoler un problème sans lancer toute la validation, ouvrez la démo et vérifiez le parcours concerné :

- **Serveur interactif** : cliquez sur un compteur, puis contrôlez l’upgrade WebSocket `/_vr/socket` et les messages dans l’onglet Réseau.
- **WebAssembly et Auto** : observez le chargement des modules `.wasm` et comparez un premier montage à un montage après mise en cache.
- **Hors connexion** : ouvrez `/offline/`, attendez l’activation du service worker, puis rechargez en mode hors ligne.
- **Administration et tests PostgreSQL** : utilisez une base de test isolée. Ne lancez pas les scénarios de migration sur une base qui contient de vraies données.
