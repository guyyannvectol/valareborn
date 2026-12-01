# ValaReborn

- ValaReborn vise les outils intégrés de Django et les composants de Blazor.
  La logique applicative s’écrit en Vala ; le JavaScript embarqué est le pont
  vers le navigateur. Les nouvelles applications montrent des pages
  déclaratives `.vr` (HTML et logique Vala), pas du HTML assemblé dans `main.vala`.
- Préserver les quatre modes `Static`, `InteractiveServer`,
  `InteractiveWebAssembly` et `InteractiveAuto` : choix global, par route et par
  composant, héritage, validation des sous-arbres et prérendu configurable.
  Auto ne change pas d’hôte tant que l’instance reste montée. Préserver la
  navigation améliorée, l’export statique et la PWA hors ligne.
- `valareborn run` doit recharger automatiquement les nouveaux projets après
  sauvegarde d’une page `.vr` ou d’un fichier Vala et laisser la dernière
  version valide servir en cas d’erreur. Les onglets sont notifiés par
  WebSocket, sans polling HTTP. Distinguer rechargement du navigateur,
  redémarrage du serveur et conservation de l’état ; ne pas promettre un
  remplacement à chaud du code natif. Préserver la mise à jour CSS sans
  perdre l’état et la restauration des états WebAssembly compatibles dans
  le mode `dev` de la démo.
- Le parcours Debian pour un premier projet est : installer le `.deb`,
  `valareborn new mon-app`, `cd mon-app`, `valareborn run`. Aucun clone ni
  `subprojects/` manuel pour ce parcours ; aucun outillage WebAssembly pour
  un projet SSR. Préserver le parcours source pour les projets existants.
- Préserver les migrations et données SQLite/PostgreSQL, l’ORM, les
  formulaires, sessions, permissions et la protection CSRF de l’admin, le
  cache Redis, Channels et le déploiement Compose/Nginx.
- Vérifier les changements du démarrage avec un projet généré et, pour les
  modifications du paquet, avec le `.deb` dans une Debian 13 vierge sans
  sources disponibles. Ne documenter comme publié que ce qui est
  effectivement téléchargeable ; ne pas déplacer les tags existants.
