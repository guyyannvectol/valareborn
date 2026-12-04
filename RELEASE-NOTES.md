# ValaReborn 0.13.0

## Comptes utilisateurs publics

`PublicAccountStore` ajoute l’inscription, la connexion, la déconnexion,
la vérification d’adresse et la réinitialisation du mot de passe sur
SQLite et PostgreSQL. Les comptes publics ont leurs propres sessions et
n’accordent aucune permission dans l’administration.

`PublicAccountHttp` fournit les cookies de session et la vérification
CSRF pour les formulaires de l’application. Les codes de vérification et
de réinitialisation expirent et ne sont utilisables qu’une fois. Une
réinitialisation invalide toutes les sessions du compte.

L’[application de référence `.vr`](examples/accounts/README.md) montre
l’intégralité du parcours jusqu’à une page privée. Elle affiche les codes
dans le terminal pour les essais locaux ; chaque application choisit son
moyen de les remettre à l’utilisateur.

## Mise à niveau depuis 0.12.0

Aucune migration n’est obligatoire pour continuer à utiliser un projet
0.12.0. Pour ajouter les comptes publics, ajoutez
`PublicAccountStore.migration(n)` à votre historique au prochain numéro
disponible. Cette migration crée des tables distinctes et préserve les
données et les sessions d’administration existantes.

| Fichier | Usage |
| --- | --- |
| `valareborn_0.13.0_amd64.deb` | Installation sur Debian 13 amd64 ; le premier projet SSR démarre sans clone ni chaîne WebAssembly |
| `valareborn-0.13.0.tar.gz` | Compilation depuis les sources |
| `valareborn-pages-0.1.9.vsix` | Extension `.vr` pour VSCodium et VS Code, version inchangée |

Chaque fichier est accompagné de sa somme SHA-256 (`.sha256`).
