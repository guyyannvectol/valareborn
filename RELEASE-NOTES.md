# ValaReborn 0.1.0-rc.9

Les écritures des formulaires d’administration et la déconnexion utilisent
désormais le pool SQL dans la démo, comme les listes et la connexion.

Quand la file SQL est pleine, un formulaire de modèle refusé avant exécution
renvoie `503` et conserve les champs et les relations. Le bouton **Réessayer**
permet une nouvelle soumission manuelle après le délai `Retry-After`. Les
contrôles de session, de permissions et de CSRF s’appliquent à chaque
soumission ; l’écriture du modèle et de ses relations reste atomique.
Aucun `POST` n’est rejoué automatiquement.

Fichiers de la préversion GitHub :

| Fichier | Usage |
| --- | --- |
| `valareborn_0.1.0-rc.9_amd64.deb` | Installation sur Debian 13 amd64 (version APT `0.1.0~rc.9`) |
| `valareborn-0.1.0-rc.9.tar.gz` | Compilation depuis les sources |
| `valareborn-pages-0.1.7.vsix` | Extension ValaReborn Pages pour VSCodium, même version que dans la rc.8 |

Chaque fichier est accompagné de sa somme SHA-256 (`.sha256`).
