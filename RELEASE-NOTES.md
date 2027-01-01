# ValaReborn 1.10.0

> **Travaux postérieurs, non publiés.** Une correction autonome rétablit
> les valeurs de `vr_http_requests_total`. Écarter les anciennes séries
> erronées des calculs de débit. La branche de la prochaine mineure ajoute
> séparément les groupes d’administration, avec migration et activation
> facultatives. Les fichiers 1.10.0 ci-dessous restent ceux de la publication initiale.

Cette version mineure regroupe les métriques de limitation de débit, les
filtres temporels du journal d’administration et la liaison des entiers dans
les pages `.vr`. Elle inclut ValaReborn Pages 1.5.0. Aucune migration SQL
supplémentaire n’est requise depuis 1.9.0.

## Sécurité et observabilité

- `RateLimiter.allowed_total` et `rejected_total` comptent les décisions du
  processus, que le quota soit local ou partagé via Redis. Enregistrez le
  limiteur avec `registry.add_rate_limiter ("login", limiter)` pour exporter
  `vr_rate_limit_decisions_total` par portée et par décision.
- La démo accepte `VR_TRUSTED_PROXIES=loopback` ou une liste d’adresses IP
  et de préfixes CIDR séparés par des virgules. `TrustedProxies.parse`
  permet d’appliquer la même configuration dans une application. Seuls les
  pairs explicitement déclarés doivent pouvoir transmettre les en-têtes
  `X-Forwarded-For` et `X-Forwarded-Proto`.

## Journal d’administration

`AdminAudit.list` accepte trois nouveaux paramètres facultatifs : `action`
(correspondance exacte), `since` et `until` (secondes Unix inclusives).
Dans `/admin/audit/`, les filtres acceptent aussi les dates `YYYY-MM-DD` en
UTC. Les liens de pagination et les deux formes d’export CSV conservent
la sélection. Une date invalide ou un intervalle inversé donne HTTP 400.

## WebAssembly et ValaReborn Pages 1.5.0

```html
<input type="number" @bind:input="target" @bind:after="refresh">
@if (priority == "express" || ready) && packed < target
<p>Emballage prioritaire</p>
@endif
```

Le serveur et WebAssembly acceptent les entiers de `-2147483648` à
`2147483647`. Une entrée invalide conserve l’état précédent sans appeler
`@bind:after`. Pour combiner `&&` et `||`, les parenthèses sont obligatoires.
Les formats d’état existants et l’ABI `vr_text_*` sont conservés.

L’extension embarque le compilateur actualisé et gère la fermeture du flux
de `vala-language-server`, y compris quand le serveur est absent.

## Installation sur Debian 13

Téléchargez le paquet de votre architecture et son empreinte, puis exécutez :

```sh
sha256sum -c "valareborn_1.10.0_$(dpkg --print-architecture).deb.sha256"
sudo apt install "./valareborn_1.10.0_$(dpkg --print-architecture).deb"
```

Les paquets `valareborn_1.10.0_amd64.deb` et `valareborn_1.10.0_arm64.deb`,
l’archive `valareborn-1.10.0.tar.gz` et `valareborn-pages-1.5.0.vsix` sont
chacun accompagnés de leur fichier `.sha256`.
