# ValaReborn 0.15.0

## Préparation de commande

`/preparation/` assemble deux lignes réutilisables. Le constructeur Vala
reçoit les paramètres typés et un signal remonte les changements au parent.
`Component.request_render()` demande son actualisation pendant l’événement
serveur. Les interpolations WebAssembly acceptent une condition booléenne
avec deux textes littéraux, par exemple `{{ ready ? "Prête" : "En cours" }}`.

Dans `examples/accounts`, `/member/` réutilise les lignes avec une commande
par compte vérifié. Chaque modification est confirmée après commit SQL.
Un conflit recharge les valeurs et demande de réessayer manuellement.
Sans JavaScript, le formulaire conserve le contrôle de révision et HTTP 409.

## Reprise privée expérimentale

`Application.add_private_circuit` et `respond_private_page` associent un arbre
serveur stable à un chargeur `PrivateView`. La session est vérifiée à la
connexion et à chaque opération. La reprise relit SQL sur toute instance
compatible, y compris si Redis est indisponible. Aucune action en attente
n’est renvoyée. Une session révoquée est refusée à la prochaine opération.
Les instantanés Redis publics restent réservés aux pages sans effets externes.

## Mise à niveau depuis 0.14.0

La migration 2 de l’exemple crée `packing_orders`. Aucune migration globale
du framework n’est requise. `PublicAccountHttp.set_session` invalide le
cookie CSRF précédent : rechargez les formulaires après changement de session.
Actualisez le runtime et la règle Nginx `p.v1` sur toutes les instances
avant d’activer les circuits privés.

| Fichier | Usage |
| --- | --- |
| `valareborn_0.15.0_amd64.deb` | Installation sur Debian 13 amd64 |
| `valareborn-0.15.0.tar.gz` | Compilation depuis les sources |
| `valareborn-pages-0.1.9.vsix` | Extension `.vr` pour VSCodium et VS Code, version inchangée |
