# ValaReborn 0.1.0-rc.7

Le guide « Premier projet » suit le parcours Debian sans clone : création
d’une application, formulaire, compteur, édition des pages `.vr` dans
VSCodium et rechargement automatique.

La documentation précise les relations prises en charge par l’ORM sur
SQLite et PostgreSQL, et décrit l’intégration vérifiée par le pilote :
initialisation des comptes, travail SQL hors de la boucle serveur,
origine publique derrière Nginx et fabrique `add_page_route` pour une
page `.vr` dont le constructeur prend une dépendance.

Le framework et le code propre de ValaReborn Pages sont sous licence MIT.
Le VSIX conserve les notices des dépendances embarquées.

Limite de cette révision : les lectures asynchrones de l’admin ouvrent
un thread et une connexion SQL par travail. Sous charge, la file bornée
peut allonger la latence et renvoyer `503` ; cette révision ne fournit
pas de garantie de débit ou de latence pour l’admin.

| Fichier | Usage |
| --- | --- |
| `valareborn_0.1.0-rc.7_amd64.deb` | Installation sur Debian 13 amd64 (version APT `0.1.0~rc.7`) |
| `valareborn-0.1.0-rc.7.tar.gz` | Compilation depuis les sources |
| `valareborn-pages-0.1.6.vsix` | Extension ValaReborn Pages pour VSCodium |

Chaque fichier est accompagné de sa somme SHA-256 (`.sha256`).
Le VSIX `0.1.6` de cette préversion GitHub est le téléchargement de référence
pour la rc.7 ; il n’est pas distribué séparément sur le site.
