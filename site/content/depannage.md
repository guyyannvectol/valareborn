## Le build ne trouve pas un outil ou une bibliothèque

Vérifiez `valac --version`, `meson --version` et `pkg-config --modversion gio-2.0 libsoup-3.0 sqlite3 libpq libcrypto json-glib-1.0`. Une bibliothèque d’exécution seule ne fournit pas ses en-têtes de développement. Si Clang ne trouve pas les en-têtes WASI ou si le linker ne trouve pas `libc`, vérifiez `wasi-libc` et `wasi_sysroot`. Voir [les dépendances](/docs/installation/).

## La page répond mais le bouton ne fonctionne pas

- Vérifiez le mode du `Mount`, `data-vr-event` et le retour de `dispatch` ou `dispatch_payload`. `STATIC` ne traite pas les événements.
- En mode serveur, inspectez l’upgrade `/_vr/socket` dans le navigateur. Il doit répondre `101`. Un `403` peut indiquer une mauvaise origine, et un rechargement recrée le ticket de montage.
- Si le composant WebAssembly ne se monte pas, vérifiez son chemin, le MIME `application/wasm`, les exports et l’absence d’imports. Pour la variante texte, l’état initial doit passer `vr_text_validate`.

## L’export est refusé ou incomplet

Vérifiez que la route est marquée exportable, que son chemin se termine par `/` et qu’elle ne contient ni serveur interactif ni Auto. Un export réussi peut ne pas inclure les autres routes : servez uniquement les chemins générés et n’ajoutez pas de redirection générale vers une page inexistante.

## L’admin refuse la connexion ou une action

Vérifiez que `account bootstrap` et `serve` utilisent la même base. Derrière un proxy, comparez `VR_ORIGIN` à l’URL exacte affichée dans le navigateur et vérifiez le `Host` transmis. En cas de refus sur un formulaire, rechargez pour obtenir un jeton valide, puis vérifiez les droits `.view` et ceux de l’action. Vérifiez également `.view` sur le modèle cible si une liste de suggestions reste vide.

## La connexion de groupe se ferme

Une fermeture `1013` peut signaler un groupe indisponible ou occupé. Vérifiez que Redis répond et que les processus utilisent le même serveur et le même nom de groupe. En cas de rupture, le client doit rouvrir sa connexion ; Pub/Sub ne rejoue pas les messages manqués.

## Le mode hors connexion ne démarre pas

Testez en `serve` ou sur l’export, sur localhost ou en HTTPS. Vérifiez dans l’onglet Application du navigateur que `/sw.js` est actif et que `/offline/` et les URL de modules versionnées sont en cache. Si nécessaire, réinstallez le service worker sur votre origine de test.
