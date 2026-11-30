## Lancer la boucle de développement

Le mode `dev` de la démo est prévu pour Linux, y compris un environnement Linux sous WSL 2. Sur macOS ou Windows sans environnement Linux, utilisez une VM ou une machine distante pour ce mode. Depuis le dépôt et après compilation, avec Python 3 installé :

```sh
./build/valareborn-demo dev
```

Accédez à [http://localhost:8082/mix/](http://localhost:8082/mix/). Utilisez `PORT=9000` pour changer le port. Le serveur écoute en boucle locale. Gardez une seule session `dev` par build et laissez-la piloter Meson. `Ctrl+C` arrête la session.

## Enregistrer et observer

Les onglets s’abonnent aux notifications sur un WebSocket de développement et se reconnectent en cas de coupure.

| Modification | Effet |
| --- | --- |
| `web/style.css` | La feuille est remplacée sans navigation ; les états et les connexions sont conservés. |
| Sources dans `src/`, `examples/`, autres assets dans `web/`, configuration Meson à la racine | Meson compile les cibles concernées. Le nouveau worker est publié lorsqu’il répond et la page est rechargée. |
| Erreur de compilation | La dernière version valide continue à répondre ; le diagnostic apparaît dans le terminal et dans la page. Corrigez et sauvegardez. |

## Restaurer l’état après un redémarrage

Les circuits serveur sont recréés, y compris pour Auto monté côté serveur. La base reste sur disque. Les saisies DOM qui n’ont pas été enregistrées dans le composant peuvent être perdues.

Pour un montage WebAssembly, définissez `mount.dev_state_key = "panier:v1"` avec une clé unique dans la page. `sessionStorage` conserve l’état dans le même onglet. Gardez la clé stable tant que le format reste compatible ; incrémentez la version de la clé si le format ou le sens change. Une clé dupliquée ne doit pas servir à restaurer plusieurs montages.

Testez sur `/offline/` : ajoutez un élément dans chacune des deux listes, puis modifiez une vue de `examples/local_list_logic.vala`. Les listes compatibles retrouvent leurs éléments sans échanger leur état. Modifiez la version de leur clé pour vérifier le retour à l’état initial.

## Différences avec la production

Le mode dev désinscrit le service worker de la démo. Les modules WebAssembly sont chargés sur le réseau et mémorisés pour le document, sans cache de production persistant. Un montage Auto peut utiliser un module déjà préparé dans le même document mais ne change jamais d’hôte en cours de montage.
