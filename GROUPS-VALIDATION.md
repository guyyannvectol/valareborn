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

## Qualification 1.11.0 — quatre clients concurrents

Démo de référence conservée (`aba191f`) et démo `97d643f`, mêmes paramètres
debug et machine ci-dessus. Deux comptes, deux projets et deux tâches ;
une seule tâche visible par Alice, contrôlée à chaque réponse. Même session
dans les copies de la base par scénario. Le cas « distincts » ajoute 100
permissions différentes au droit direct ; les autres groupes répètent ce droit.
La route HTTP utilise la connexion synchrone de la démo : cette mesure
inclut l’attente dans la boucle serveur et ne mesure pas le débit du pool.

```sh
taskset -c 3 python3 -B tests/groups_benchmark.py /chemin/ancienne-demo build/valareborn-demo
taskset -c 3 python3 -B tests/groups_benchmark.py /chemin/ancienne-demo build/valareborn-demo --postgres
```

Reprendre chaque commande avec `--reverse`. Adapter le numéro de CPU à
l’hôte. PostgreSQL 17.12 utilise un cluster temporaire sur socket Unix.
Deux ordres tournants de cinq séries, chaque fois un serveur neuf, 100 GET
de chauffe puis 1 000 GET sur quatre connexions persistantes. Médiane
(minimum–maximum) des dix séries, sans autre compilation ou suite locale.
CPU en ms du seul processus démo sur les 1 000 GET (résolution 10 ms),
RSS finale en Kio, latences en µs. PostgreSQL et le client partagent le
CPU ; leurs propres RSS et temps CPU sont exclus. Aucune limite physique
de 900 Mio vérifiée.

| Base | Cas | p50 | p95 | p99 | RSS | CPU |
|---|---|---:|---:|---:|---:|---:|
| SQLite | 1.10.0 | 1938 (1892–1989) | 3121 (3012–3392) | 3715 (3554–4346) | 14434 (14304–14520) | 330 (320–340) |
| SQLite | désactivé | 1931 (1847–2074) | 3089 (3004–3754) | 3801 (3542–4616) | 14534 (14368–14676) | 330 (310–370) |
| SQLite | 0 | 2011 (1966–2175) | 3164 (3038–4111) | 3830 (3708–5530) | 14472 (14404–14708) | 350 (340–400) |
| SQLite | 1 | 2024 (1995–2514) | 3369 (3142–4171) | 4085 (3721–4877) | 14514 (14356–14688) | 360 (350–430) |
| SQLite | 100 | 2215 (2151–2271) | 3501 (3428–3820) | 4304 (4031–5116) | 14466 (14368–14628) | 400 (380–410) |
| SQLite | distincts | 2805 (2735–2925) | 4325 (4190–5036) | 5256 (4997–6263) | 14620 (14432–14784) | 555 (540–590) |
| PG17 | 1.10.0 | 3771 (3700–3806) | 5308 (5210–6102) | 5871 (5446–6907) | 13334 (13188–13456) | 295 (280–300) |
| PG17 | désactivé | 3797 (3693–3958) | 5421 (5141–6177) | 5959 (5417–6623) | 13304 (13168–13564) | 300 (280–310) |
| PG17 | 0 | 4118 (4029–4357) | 5861 (5515–6858) | 6352 (5779–7696) | 13382 (13276–13520) | 300 (280–320) |
| PG17 | 1 | 4211 (4102–4398) | 5912 (5628–7120) | 6236 (5961–8272) | 13374 (13232–13564) | 300 (290–330) |
| PG17 | 100 | 4558 (4420–4698) | 6407 (5906–7383) | 6849 (6289–8580) | 13304 (13236–13480) | 305 (290–330) |
| PG17 | distincts | 5291 (5212–5391) | 7132 (6878–8215) | 7669 (7266–8565) | 13458 (13240–13560) | 420 (400–430) |

**Investigation du seuil.** En présence d’autres travaux locaux, le p95
désactivé a atteint +5,6 % sur SQLite et, sur une autre passe, +22,8 %
sur PostgreSQL (référence très dispersée, 3 802–20 755 µs). Au calme,
les deux ordres donnent ensemble −1,0 % et +2,1 % respectivement ; RSS
+0,7 % et −0,2 %. L’ordre inversé seul atteint encore +6,1 % sur SQLite.
Contrôle ciblé sur le même CPU : dix cycles référence/courant/courant/référence,
20 séries par binaire, même base SQLite sans groupes. P95 3 056 (2 903–3 258)
contre 3 049 (2 975–3 122) µs, médiane des rapports appariés +0,9 %,
RSS médiane 14 482 contre 14 522 Kio. Le chemin désactivé conserve les
deux requêtes historiques. Pas de dépassement reproductible sur le contrôle
apparié, ni de gain établi.

`EXPLAIN QUERY PLAN` SQLite utilise les index couvrants des droits directs,
de `vr_admin_member_groups` et des permissions par groupe, avec arbre
temporaire pour `UNION`. Après `ANALYZE`, PostgreSQL choisit des parcours
séquentiels, une jointure par hachage et `HashAggregate` sur ces très petites
tables. Refaire les plans avec la cardinalité et la sélectivité du déploiement.
Les droits distincts augmentent le travail SQL et le nombre d’objets en Vala.

## Banc SQLite historique avant finalisation

```sh
git show cbb6732:tests/groups_benchmark.py > /tmp/vr-banc-historique.py
PYTHONPATH=tests python3 -B /tmp/vr-banc-historique.py /chemin/vers/ancienne-demo build/valareborn-demo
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
