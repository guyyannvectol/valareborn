# Droits d’équipe — qualification locale de la branche

Référence : démo `aba191f` conservée hors dépôt, Vala 0.56.18, GCC 14.2,
Debian 13 amd64, Ryzen 5 PRO 2500U, builds Meson debug. Le test HTTP accepte
`VR_GROUPS_PREVIOUS=/chemin/vers/ancienne-demo` pour créer les comptes,
les données et les sessions avec le binaire 1.10.0. Sans ce paramètre il
utilise la démo courante, groupes désactivés. Les deux modes vérifient
le passage par `schema` puis l’activation. Les bases PostgreSQL de test
doivent être vides, locales et distinctes.

`admin-groups` intercepte `vala_reborn_database_query` à l’édition des
liens du seul test. Avec 0, 1 et 100 groupes, une résolution valide fait
deux appels (session puis droits), un pour le superutilisateur ; deux
également en mode historique, sans introspection du schéma. Ce comptage
exclut la pagination, la provenance et le travail interne du moteur.
`groups-http` exerce les deux modes d’administration, le refus par projet,
la recherche, le CSV, les actions groupées, les sessions, l’audit et
l’API. Sur PostgreSQL, deux processus partagent la base : deux POST de
même révision donnent un succès et un conflit ; retrait et vérification
ont lieu sur des instances différentes avec le même cookie utilisateur.

## Banc SQLite

```sh
python3 -B tests/groups_benchmark.py /chemin/vers/ancienne-demo build/valareborn-demo
```

Même session et mêmes données métier : un compte, un projet, une tâche,
un droit direct également accordé par chaque groupe. Cinq séries par cas,
ordre tournant, nouveau processus, 100 requêtes de chauffe puis 1 000 GET
séquentiels authentifiés sur `/api/politique/taches/`, connexion persistante.
Médianes des p95 en µs et des RSS finales en Kio, min–max entre séries :

| Cas | p95 | RSS |
|---|---:|---:|
| 1.10.0 | 891 (610–1115) | 14400 (14276–14528) |
| Désactivé | 820 (694–1024) | 14496 (14444–14668) |
| 0 groupe | 786 (712–1166) | 14488 (14384–14572) |
| 1 groupe | 1000 (815–1033) | 14492 (14468–14592) |
| 100 groupes | 1201 (902–1216) | 14584 (14364–14632) |

Deux essais préliminaires avaient signalé +25 % et +31 % de p95 sans
groupes. Après passage aux requêtes littérales constantes, la médiane
est à −7,9 % et, avec `--reverse`, +3,7 % (850 → 881 µs ; RSS 14336 →
14452 Kio). La dispersion ne permet pas d’attribuer cet écart au code.
Avec `taskset -c 3 prlimit --as=943718400` devant la commande, p95 de
554, 546, 596, 601 et 612 µs respectivement ; RSS de 14412, 14568,
14452, 14428 et 14464 Kio. La limite de 900 Mio concerne l’espace
d’adressage de chaque processus, pas la mémoire physique d’une machine
dédiée. Aucun seuil de 5 % franchi de façon reproductible à option
désactivée sur le dernier binaire. Les 100 appartenances augmentent
le coût du traitement malgré un nombre constant de requêtes.

Ces mesures incluent le client et l’ordonnancement local. Elles ne couvrent
ni débit concurrent, ni grands catalogues de droits distincts, ni p95
PostgreSQL ou ARM. Refaire le banc sur hôte dédié avant décision de capacité.
