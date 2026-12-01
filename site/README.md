# Site de ValaReborn

Le site est une application ValaReborn en Vala (`site.vala`). Ses composants sont exportés par `Application.export_static` et servis par Nginx. Les chapitres sont écrits en Markdown dans `content/` et ordonnés dans `chapters.tsv`. Node.js prépare les fragments Markdown, la coloration et l’index ; le JavaScript livré au navigateur gère la recherche et la copie.

## Prévisualiser

Sous Linux, depuis `site/`, avec les dépendances natives de ValaReborn, Meson, Node.js 18+, Python 3 et `flock` :

```sh
npm ci
npm run build
npm run preview
```

Ouvrir <http://127.0.0.1:4173/>. Le dossier `dist/` est régénéré par le build.

## Publier sur le VPS

Depuis `site/`, avec les dépendances du build vérifié, `tar` et l’accès SSH au VPS :

```sh
bash deploy/update.sh
```

La publication construit les fichiers localement et envoie uniquement `dist/` dans un nouveau répertoire de `/var/www/valareborn/releases/`. Le lien `current` est remplacé après le transfert. Pour revenir à une version précédente, arrêter la tâche automatique et repointer `current` vers le répertoire voulu dans `releases/`.

## Suivre le développement du framework

La tâche planifiée appelle `bash site/deploy/update.sh`. Elle récupère `feat/release-candidate` depuis `origin` (le dépôt GitHub public) et publie le dernier commit de cette branche. `VALAREBORN_DEPLOY_REF` peut sélectionner un commit de son historique. La tâche n’avance que si le commit descend du dernier publié. Le code est construit à partir d’un instantané Git isolé. Un build ou un test en échec laisse la version en ligne en place ; le détail des erreurs est dans `~/.local/state/valareborn-site/last-build.log` (ou sous `$XDG_STATE_HOME`).

Sur le poste de publication, cette tâche OpenCode est une commande shell planifiée toutes les dix minutes. Sans nouveau commit sur GitHub, le script quitte après la récupération Git, sans compilation ni connexion au VPS. Le verrou local empêche deux mises à jour simultanées.

Le build de publication lance les tests Meson, régénère les signatures de l’API à partir de `valareborn.vapi`, et vérifie les routes, les liens, les ancres et l’index de recherche. Il requiert aussi Clang, `wasm-ld` et `wasi-libc` comme la démonstration. La révision publiée est lisible sur `/revision.txt`.

Relire les guides et les exemples Markdown lors d’un changement de comportement : la vérification automatique ne détermine pas si une explication écrite reste exacte.

Le build copie `downloads/` dans l’export. Pour mettre à jour le téléchargement
de l’extension VSCodium, construisez et testez le VSIX comme décrit dans
`editors/vscodium/`, puis ajoutez le fichier versionné à `site/downloads/`
et mettez à jour le lien dans le guide des éditeurs.

## Installer le virtual host et HTTPS

Sur le VPS actuel, le virtual host et le certificat sont déjà installés. Pour recréer l’hébergement, faites d’abord pointer le `A` de `@` vers `78.46.175.233` et le `CNAME` de `www` vers `valareborn.com.` dans la zone Amen du `.com`, sans modifier les autres entrées.

Installez uniquement le premier bloc Nginx (port 80) pour servir le challenge Let’s Encrypt avant que le certificat existe :

```sh
sed '/^}$/q' deploy/nginx.conf | ssh root@78.46.175.233 \
  'cat > /etc/nginx/sites-available/valareborn'
ssh root@78.46.175.233 '
  set -e
  install -d -m 755 /var/www/valareborn/acme/.well-known/acme-challenge
  ln -s /etc/nginx/sites-available/valareborn /etc/nginx/sites-enabled/valareborn
  nginx -t && systemctl reload nginx
'
```

Demandez le certificat, puis installez la configuration complète :

```sh
ssh root@78.46.175.233 '
  certbot certonly --webroot -w /var/www/valareborn/acme \
    --cert-name valareborn.com -d valareborn.com -d www.valareborn.com \
    --deploy-hook "systemctl reload nginx"
'
scp deploy/nginx.conf root@78.46.175.233:/etc/nginx/sites-available/valareborn
ssh root@78.46.175.233 'nginx -t && systemctl reload nginx'
```

Vérifiez les redirections et simulez le renouvellement :

```sh
curl -I https://valareborn.com/docs/
curl -I https://www.valareborn.com/docs/
ssh root@78.46.175.233 'certbot renew --cert-name valareborn.com --dry-run --no-random-sleep-on-renew'
```

Le virtual host utilise `valareborn.com` comme adresse canonique. Le domaine `.fr` est indépendant.
