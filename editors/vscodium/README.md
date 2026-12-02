# ValaReborn Pages

Ouvrez les fichiers `.vr` d’un projet ValaReborn pour obtenir la coloration
des directives, du HTML et du Vala, des suggestions et des diagnostics
sur le texte en cours d’édition.
La directive `@factory` est proposée dans l’en-tête ; elle s’utilise avec
`@page` et ne prend pas de valeur.
L’extension propose aussi `@state` dans l’en-tête et `@foreach` dans le
balisage des pages qui déclarent une collection.
Dans le balisage, tapez `div` et acceptez la suggestion Emmet pour insérer
`<div></div>`. La complétion HTML inclut les attributs `data-vr-*`.
Dans `@code`, l’éditeur ferme les accolades, parenthèses, crochets et
guillemets à la frappe et indente le corps du bloc avec Entrée.
L’extension requiert Python 3. Avec le paquet Debian ValaReborn installé,
elle utilise également `valac` pour vérifier le Vala des pages. Installez
`vala-language-server` pour les suggestions dans `@code` et `{{ … }}`.

Voir le [guide des éditeurs](https://valareborn.com/docs/editeurs/).

## Vérification depuis les sources

Après `npm ci`, `npm test` vérifie les diagnostics et leurs positions.
Les cas `valac` utilisent la VAPI du paquet ValaReborn si elle est installée.
Pour tester le `.vsix` dans un VSCodium graphique avec ce paquet installé :

```sh
npm run test:codium -- /chemin/vers/valareborn-pages-0.1.8.vsix
VR_TEST_VLS=1 npm run test:codium -- /chemin/vers/valareborn-pages-0.1.8.vsix
```

Le deuxième test vérifie aussi la complétion Vala et requiert
`vala-language-server` dans le `PATH`. Les tests utilisent un profil VSCodium
temporaire. Pour une installation différente de Debian, les variables `CODIUM`
et `CODIUM_EXECUTABLE` désignent respectivement la commande `codium` et le
binaire graphique.
