## Exporter la démonstration

```sh
./build/valareborn-demo export dist
python3 -m http.server 8081 --bind 127.0.0.1 --directory dist
```

Ouvrez [http://localhost:8081/a-propos/](http://localhost:8081/a-propos/) ou [http://localhost:8081/offline/](http://localhost:8081/offline/). Servez les fichiers à la racine d’une origine : les liens et les assets du framework utilisent des chemins absolus.

## Rendre ses routes exportables

Donnez à `add_page` un chemin normalisé se terminant par `/` (ou `/`) et `exportable: true` via le dernier argument. Appelez `app.export_static (directory)`. Une route devient un `index.html` dans le bon sous-dossier, et les assets enregistrés sont copiés à leurs chemins.

Un montage SSR ou WebAssembly est accepté. Serveur interactif et Auto nécessitent un serveur et font échouer l’export. Le résultat n’exécute aucun handler HTTP, aucune administration ni aucun Channel. Exportez dans un dossier neuf pour ne pas conserver de fichiers d’une version précédente. Sur l’hébergement, servez `.wasm` avec le type `application/wasm`.

## Activer la PWA

Passez `app.pwa = true` et ajoutez `/manifest.webmanifest`, `/sw.js` et les icônes référencées par le manifeste. Le runtime enregistre `/sw.js` sur une origine compatible (HTTPS ou `localhost`). Personnalisez `web/sw.js` : la stratégie de cache appartient à votre application.

Le service worker de la démo prépare `/offline/`, les ressources du runtime et les modules référencés par la page. Il essaye le réseau et utilise le cache en cas d’échec pour les ressources prévues. Il ne rend pas disponible toute l’application et ne sauvegarde pas l’état interactif.

## Vérifier hors connexion

1. Ouvrez `/offline/` et attendez que le service worker contrôle la page.
2. Activez le mode hors connexion dans les outils de développement et rechargez.
3. Incrémentez le compteur et ajoutez un élément à une liste. Un nouveau montage repart de son état initial.

Utilisez une origine distincte pour chaque application de test. En mode `dev`, la démo désinscrit son service worker et ne valide pas le comportement hors ligne.
