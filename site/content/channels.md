## Ouvrir un groupe

Enregistrez un groupe pour relayer des messages texte entre navigateurs. `add_channel` gère l’abonnement et l’attachement des connexions :

```vala
var annonces = new ChannelGroup ("annonces");
app.add_channel ("/ws/annonces", annonces);
```

Sans Redis, la diffusion est locale au processus et inclut l’émetteur. Le groupe accepte des messages texte jusqu’à 4 096 octets et ignore les messages vides ou binaires. `annonces.close()` ferme les connexions de ce groupe ; créez un autre objet si vous souhaitez ouvrir un nouveau groupe.

## Tester dans deux onglets

Lancez la démo, puis ouvrez deux onglets sur la même origine. Dans la console de chacun :

```javascript
const socket = new WebSocket(new URL("/ws/annonces", location.href));
socket.addEventListener("open", () => console.log("Connecté"));
socket.addEventListener("message", event => console.log(event.data));
```

Après le message « Connecté » dans les deux consoles, envoyez `socket.send("Bonjour")` dans l’une. Les deux affichent le texte. Ce salon de démonstration est public, sans historique ni autorisation par compte. L’origine acceptée ne remplace pas un contrôle d’accès ; pour un protocole privé, utilisez `add_websocket` et contrôlez les droits avant d’accepter et de traiter les messages.

## Diffuser entre processus avec Redis

```vala
var redis = new RedisClient ("redis", 6379);
app.add_channel ("/ws/annonces", new ChannelGroup ("annonces", redis));
```

Les instances doivent utiliser le même Redis et le même nom de groupe. Redis Pub/Sub ne rejoue pas les messages perdus. Le client tente de rétablir l’abonnement ; le groupe peut momentanément refuser les connexions si la souscription est indisponible. Gardez Redis sur un réseau privé.

`RedisClient.cache_get` lit une valeur UTF‑8 ou renvoie `null`. `cache_set` l’écrit avec un TTL en secondes. Ce sont des opérations Vala `async` qui prennent éventuellement un `Cancellable`. Le cache et Pub/Sub sont distincts de l’état des composants serveur.
