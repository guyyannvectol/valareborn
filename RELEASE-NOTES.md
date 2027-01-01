# ValaReborn 1.11.0

Cette version réunit la gestion des équipes et la correction des compteurs
HTTP. Les projets qui conservent `AuthStore (db)` n’ont aucune migration
obligatoire. Les formats d’état WebAssembly et la syntaxe `.vr` sont inchangés.

## Administration des équipes

Le superutilisateur crée et renomme les groupes, gère les membres et les
permissions et consulte la provenance de chaque droit. Une suppression
exige de retaper la clé : les attributions sont retirées, la clé reste
réservée et l’historique est conservé. Chaque changement effectif est
journalisé dans sa transaction. Une révision périmée donne HTTP 409.

Les droits directs et ceux des différents groupes se cumulent. Après
validation SQL, la prochaine résolution de session tient compte des retraits,
y compris sur une autre instance PostgreSQL. Une action déjà autorisée
peut se terminer. Les politiques par enregistrement continuent de s’appliquer.
Les comptes publics restent séparés. Il n’y a ni groupe imbriqué ni refus explicite.

## Mise à niveau

1. Sauvegardez la base et testez sa restauration. Ajoutez
   `AdminGroups.migration (version)` après les comptes et le journal avec
   corrélation. La démo utilise la migration 13 (dépendances 4, 8 et 11).
2. Déployez les binaires compatibles et migrez avec `VR_ADMIN_GROUPS=schema`
   dans la démo. Pour activer, utilisez `1` partout avant les affectations.
   Dans votre application, utilisez `AuthStore.with_groups (db)` dans tous
   les résolveurs et montez `mount_admin_groups (app, "/admin/groups/", auth)`.
3. Pour désactiver dans la démo, revenez à `schema` sur toutes les instances
   et pour les commandes `account`. Gardez les tables. Le mode `0` et les
   anciens binaires ignorent la migration 13 et refusent la base migrée.

La route JSON `/api/politique/audit/` de la démo exige désormais
`vr_admin_audit.view`, comme le journal HTML et CSV. Vérifiez les droits
des clients de supervision. La consultation et la confirmation de tâches
tiennent compte des réaffectations concurrentes.

## Observabilité et distribution

`vr_http_requests_total` exporte la valeur entière du compteur. Excluez
les séries erronées des versions précédentes des calculs de débit et des
alertes. Réservez la collecte au réseau de supervision.

Sur Debian 13, téléchargez le paquet et son empreinte dans le même dossier :

```sh
sha256sum -c "valareborn_1.11.0_$(dpkg --print-architecture).deb.sha256"
sudo apt install "./valareborn_1.11.0_$(dpkg --print-architecture).deb"
```

Les paquets `amd64` et `arm64`, l’archive `valareborn-1.11.0.tar.gz` et
le VSIX inchangé `valareborn-pages-1.5.0.vsix` ont chacun une empreinte
`.sha256`. Voir `GROUPS-VALIDATION.md` dans l’archive pour les mesures et
leurs limites.
