# ValaReborn 0.3.0

La démonstration peut tourner avec une ou deux instances derrière Nginx.
Le déploiement à deux instances partage PostgreSQL et Redis.

- Le ticket de rendu dirige le WebSocket vers l’instance qui a produit la
  page, en HTTP comme derrière un proxy HTTPS, y compris pour Auto monté
  côté serveur.
- Les groupes WebSocket (Channels) diffusent les messages entre instances via
  Redis Pub/Sub. Chaque instance garde ses circuits de rendu en mémoire :
  après l’arrêt d’une instance, recharger la page ouvre un nouveau circuit
  sur l’instance restante et réinitialise l’état interactif local.
- Le [guide de déploiement](https://valareborn.com/docs/deploiement/) explique
  les parcours mono et multi-instance, la terminaison TLS et la limite de
  circuits par processus.

Le paquet Debian permet toujours de lancer un projet SSR avec
`valareborn new` et `valareborn run`, sans clone du framework ni chaîne
WebAssembly.

Fichiers préparés pour cette version :

| Fichier | Usage |
| --- | --- |
| `valareborn_0.3.0_amd64.deb` | Installation sur Debian 13 amd64 (version APT `0.3.0`) |
| `valareborn-0.3.0.tar.gz` | Compilation depuis les sources |

Chaque fichier est accompagné de sa somme SHA-256 (`.sha256`).

ValaReborn Pages reste en 0.1.8. Réutilisez le
[VSIX publié avec ValaReborn 0.2.0](https://github.com/guyyannvectol/valareborn/releases/download/v0.2.0/valareborn-pages-0.1.8.vsix)
pour VSCodium.
