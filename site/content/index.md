## Qu’est-ce que ValaReborn ?

ValaReborn est un framework web en développement, écrit en Vala. Une application enregistre des routes et produit des arbres de composants. Pour chaque arbre, le framework sert du HTML, garde l’état interactif sur le serveur ou exécute un module WebAssembly dans le navigateur.

Vala est compilé en C par `valac`. Le serveur utilise GLib et libsoup. Le navigateur charge le runtime JavaScript fourni par le framework pour gérer le DOM, les WebSockets et WebAssembly. Le compteur de démonstration n’a pas de JavaScript applicatif à écrire.

## Par où commencer ?

1. [Créer votre premier projet](/docs/application/) à partir de la candidate publique sur GitHub.
2. [Adapter l’installation à votre système](/docs/installation/), [configurer votre éditeur](/docs/editeurs/) et [écrire un premier composant](/docs/premier-composant/).
3. [Comparer les modes de rendu](/docs/rendu/), [tester l’application](/docs/validation/) et [préparer le déploiement](/docs/deploiement/).

Pour une application avec des données, continuer avec [les modèles SQL et les migrations](/docs/donnees/), puis [l’administration](/docs/administration/). Pour des messages entre clients, voir [Channels et Redis](/docs/channels/).

## Périmètre du framework

- **Vues :** HTML renvoyé par les composants, prérendu, navigation assistée et export. Les composants sont assemblés en Vala.
- **Interactivité :** circuits serveur en mémoire, ou modules WebAssembly compilés pour une interface d’exécution dédiée. Les objets GObject du serveur ne sont pas compilés automatiquement vers le navigateur.
- **Données :** CRUD, filtres d’égalité, clés étrangères directes, relations plusieurs-à-plusieurs et migrations sur SQLite ou PostgreSQL.
- **Administration :** formulaires générés, comptes, permissions par modèle et sessions. Un exécuteur peut déplacer les lectures et la vérification des mots de passe sur des threads de travail.
- **Temps réel :** groupes WebSocket locaux ou reliés par Redis Pub/Sub. Redis ne partage pas les circuits de rendu entre les processus.

Ce site utilise ValaReborn : ses composants Vala, disponibles dans le [code source du site](https://github.com/guyyannvectol/valareborn/tree/feat/release-candidate/site), sont exportés en pages statiques. Le projet fournit une bibliothèque statique Meson, un générateur de projet et une démonstration. La [référence API](/docs/api/) expose les signatures de la révision utilisée pour construire ce site.
