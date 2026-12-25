# Comptes utilisateurs — application de référence

Depuis la racine du dépôt, sur une machine disposant des dépendances du
framework serveur :

```sh
meson setup build-comptes -Ddemo=disabled -Dtests=enabled
meson compile -C build-comptes valareborn-accounts
build-comptes/valareborn-accounts
```

Ouvrez <http://127.0.0.1:8080/>. Inscrivez-vous avec `camille@example.test`
et un mot de passe d’au moins 12 caractères, puis connectez-vous. Demandez
un code de vérification et recopiez celui qui apparaît dans le terminal.
L’espace privé est alors accessible. Déconnectez-vous, demandez un code
depuis « Mot de passe oublié » et réinitialisez votre mot de passe. Les
sessions ouvertes avant la réinitialisation ne donnent plus accès à l’espace
privé.

L’exemple n’écoute que sur la boucle locale et crée `accounts.sqlite3` dans
le répertoire courant. `PORT` permet de choisir le port ;
`VR_ACCOUNTS_POSTGRES` peut désigner une base PostgreSQL vide réservée à
l’exemple. Les codes affichés dans le terminal simulent une boîte de
réception de développement.

## Reprendre une préparation de commande

Chaque adresse vérifiée dispose d’une commande de trois carnets et deux
stylos. Ouvrez `/member/` dans deux onglets. Cliquez sur « Emballer » dans
le premier, puis dans le second. Le second affiche un conflit et les valeurs
enregistrées. Vérifiez-les avant de cliquer à nouveau. Le total et les deux
lignes changent ensemble après validation de la transaction. Sans JavaScript,
le formulaire HTTP protégé par CSRF conserve le même contrôle (HTTP 409).
La migration 2
de l’exemple crée `packing_orders`. Le serveur déduit le propriétaire de la
session et vérifie la version dans la requête SQL d’écriture.

Redémarrez le serveur sur le même port avec la même base. L’onglet se
reconnecte et une session valide retrouve la dernière commande enregistrée.
Si la réponse s’est perdue, vérifiez l’état avant toute nouvelle tentative :
l’écriture a pu aboutir. Une erreur SQL ou une file saturée ferme la connexion
(1011), puis le navigateur réessaie la lecture avec un délai croissant.
Une session révoquée ou expirée est refusée à la connexion ou à la prochaine
action (1008). Un onglet inactif peut encore afficher le dernier rendu.

## Contrat du circuit privé expérimental

`add_private_circuit("packing-v1", db, executor, load_private_order)` associe
un nom versionné à un chargeur. Après avoir contrôlé l’accès HTTP, utilisez
`respond_private_page` avec le même nom. Le ticket contient un aléa et une
signature liée au cookie de session ; gardez les URL WebSocket hors des logs.
L’origine, le cookie puis la session SQL vérifiée sont contrôlés à la reprise.
Le ticket ne donne à lui seul aucun droit. Chaque action utilise un jeton
à usage unique propre à la connexion. Le navigateur n’envoie qu’une action
à la fois. Il ne rejoue jamais une écriture.

Le chargeur construit un `PrivateView` avec un arbre `Mount`, une révision
et une fonction d’enregistrement. Il tourne dans `DatabaseExecutor`, dans
une transaction qui verrouille la session et le compte. Le chargeur doit
filtrer les données par compte et contrôler les droits métier. Le rendu et
les gestionnaires Vala travaillent sur des objets neufs, sans accès à libsoup
ni effets externes. La sauvegarde vérifie la révision, l’incrémente pour chaque
mutation et lève `DatabaseError` en cas d’échec. Après écriture, le chargeur
relit les valeurs. Seules les vues serveur sont renvoyées, après commit.
Gardez le même ordre de montage et changez le nom versionné si la structure
ou les événements changent. Les éléments statiques ne sont pas actualisés.

Toutes les instances partagent le schéma, les comptes et les commandes
(PostgreSQL recommandé en déploiement distribué). La reprise privée ne
consulte jamais Redis : une panne Redis laisse ce parcours disponible si SQL
répond. La reprise publique par instantanés conserve ses propres règles.
Ce protocole ne couvre ni les paiements ni les effets externes nécessitant
une clé d’idempotence durable.

## Remettre les codes par e-mail

Avec un relais local compatible sendmail déjà configuré :

```sh
VR_ACCOUNTS_SENDMAIL=/usr/sbin/sendmail \
VR_ACCOUNTS_MAIL_FROM=comptes@example.org \
build-comptes/valareborn-accounts
```

Le relais reçoit le message sur son entrée standard. Avec ces deux variables,
la démo n’affiche plus les codes dans le terminal. `PublicAccountMailer`
fournit les méthodes asynchrones `send_verification` et `send_reset` ; le
succès indique que le relais a accepté le message.

## Intégrer les comptes dans une application

- Ajoutez `PublicAccountStore.migration(n)` à votre historique de migrations
  existant, avec le prochain numéro `n`. Les comptes et cookies publics sont
  indépendants de ceux de `AdminAuth`.
- Utilisez `PublicAccountStore` sur la connexion fournie par
  `Application.run_database`, comme dans [`main.vala`](main.vala). `sign_in`
  renvoie un jeton de session ; `find_session` renvoie une identité, ou
  `null` si la session a expiré, a été fermée ou a été invalidée. Une session
  dure huit heures. Contrôlez `email_verified` sur les routes qui l’exigent.
- `PublicAccountHttp` fournit le cookie de session, les en-têtes pour les
  réponses privées et le contrôle CSRF. Mettez `form_token` dans un champ
  caché `csrf`, puis utilisez `read_form` sur chaque POST. Derrière un proxy
  TLS, donnez l’origine HTTPS publique à `Application.listen` pour que les
  cookies soient `Secure` et que la vérification d’origine utilise la bonne
  URL.
- Pour la vérification, `issue_verification` émet un code valable 24 h
  pour l’adresse du compte connecté. `verify_email` exige une session de ce
  compte. `issue_reset` n’émet de code que pour une adresse vérifiée ; le
  code vaut 30 minutes. `reset_password` le consomme en une fois et invalide
  toutes les sessions de ce compte. Lors d’un renvoi, un nouveau code remplace
  l’ancien, avec un délai de 60 secondes entre deux émissions.
- L’application choisit comment remettre les codes : relais local comme
  dans l’exemple, ou un fournisseur d’e-mail de son choix. Pour une demande de
  réinitialisation, affichez le même message que l’adresse soit connue ou
  inconnue. La limitation de débit des routes relève de l’application ou
  du proxy.

Les adresses sont ramenées en minuscules selon la politique ASCII du
framework. Les comptes publics n’accordent aucune permission dans
l’administration.
