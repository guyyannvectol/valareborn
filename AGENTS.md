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
- Respecter strictement SemVer 2.0.0 et éviter l’inflation de versions mineures :
  - `PATCH` (`1.x.y`) : uniquement corrections de bogues/sécurité, refactors
    internes, migrations de tests ou documentation, **sans aucun ajout d’API
    publique (`valareborn.vapi`), de syntaxe `.vr` ni de sous-commande CLI**.
  - `MINOR` (`1.y.0`) : ajouts rétrocompatibles d’API publique, de syntaxe `.vr`
    ou de sous-commandes CLI. **Regrouper** les ajouts liés dans un jalon
    cohérent et substantiel sur `main` avant de tagger une nouvelle mineure, au
    lieu de publier une version `1.y.0` pour chaque petite évolution isolée.
  - `MAJOR` (`2.0.0`) : uniquement pour une rupture de compatibilité. Ne jamais
    réécrire ni déplacer un tag déjà publié.
- Pour toute modification prête à livrer, vérifier le changement, commiter
  les fichiers concernés et pousser sur `origin`. Si la livraison nécessite
  une publication ou un déploiement, exécuter le processus prévu par le dépôt,
  attendre sa validation et vérifier le résultat public. En cas de blocage,
  indiquer l’étape exacte qui n’a pas abouti. Exclure les modifications
  locales hors sujet du commit.
- Pour toute modification de la complétion `.vr`, couvrir le cas régressif dans
  les tests de l’extension. Les diagnostics de compilation restent stricts ;
  la complétion HTML et Vala doit fonctionner pendant la saisie, notamment
  avec une directive, une interpolation ou un bloc `@code` encore incomplet.
  Garder les tests et les sources corrigées dans la révision à publier.
- Avant de publier un VSIX, exécuter `npm test` dans `editors/vscodium` et
  tester le fichier construit dans VSCodium avec et sans `VR_TEST_VLS=1`
  (`npm run test:codium -- /chemin/vers/le.vsix`). Tester avec `valac`, la
  VAPI du paquet Debian et `vala-language-server` installés pour le parcours
  VLS. La CI vérifie aussi le contenu du VSIX avant publication. Une mise à
  jour sur GitHub ne déploie pas le site : si le guide ou son téléchargement
  change, publier la branche `feat/release-candidate` et vérifier la page et
  le fichier depuis `https://valareborn.com`.
