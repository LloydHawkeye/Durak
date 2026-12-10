# Protocole client ⇄ serveur

Une connexion WebSocket sur `/ws` (ex. `ws://localhost:3000/ws`, ou `wss://xxx.trycloudflare.com/ws` par le tunnel). Chaque message est un objet JSON avec un champ `t` (type). Le serveur est l'unique arbitre : il calcule les coups légaux de chaque joueur et les lui envoie. Le client renvoie seulement la **clé** du coup choisi. Le client web et le client Godot parlent exactement ce protocole.

## Client → serveur

| `t` | Champs | Effet |
|---|---|---|
| `hello` | `clientId?`, `name?` | Premier message. `clientId` (8 à 64 caractères `[A-Za-z0-9_-]`) permet de retrouver sa place après une déconnexion. |
| `create` | `name`, `options?` | Crée une partie privée ; le créateur en est l'hôte. |
| `join` | `code`, `name` | Rejoint une partie par son code (5 caractères, majuscules ou non). |
| `leave` | — | Quitte la partie (en cours de jeu, un bot prend la place). |
| `rename` | `name` | Change de nom. |
| `go_online` | — | Ouvre l'accès Internet (tunnel Cloudflare). Réservé aux connexions directes depuis le PC qui héberge le serveur. L'état arrive dans `room.tunnel`, le lien dans `room.publicUrl`. |
| `sit` | `seat` | Prend une place libre ou celle d'un bot (dans le salon), ou la place d'un bot (en cours de partie). |
| `add_bot` / `clear_seat` | `seat` | Hôte, dans le salon : ajoute un bot ou libère une place. |
| `bot_level` | `seat`, `level` (`easy`, `normal`, `hard`) | Hôte : niveau d'un bot. |
| `options` | `options` (voir plus bas, `players` compris) | Hôte, dans le salon. |
| `start` | — | Hôte : lance la partie (les places vides deviennent des bots). Sert aussi pour la revanche. |
| `to_lobby` | — | Hôte, partie terminée : retour au salon. |
| `act` | `key` | Joue le coup dont la clé figure dans `me.actions`. |
| `chat` | `text` | Message dans la discussion. |
| `ping` | `ts?` | Le serveur répond `pong`. |

## Serveur → client

| `t` | Contenu |
|---|---|
| `welcome` | `clientId` (à conserver), `name`, `roomCode` (ou `null`), `publicUrl` (adresse du tunnel ou `null`). |
| `state` | `room`, `game` (ou `null` dans le salon) et `me` (ou `null` pour un spectateur). Envoyé à chaque changement. |
| `chat` | `message: {from, seat, text, ts, system?}` |
| `chat_history` | `messages: [...]` |
| `error` | `message` (en français, à afficher tel quel). |
| `left` | On a bien quitté la partie. |

### `room`

```jsonc
{
  "code": "K7QX2", "status": "lobby" | "playing" | "finished",
  "options": { "players": 4, "deck": 52, "transfer": true,
               "throwIn": "neighbours", "firstBoutFive": false,
               "twoTrumps": true, "nextStart": "left_of_fool" },
  "youAreHost": true, "yourSeat": 0,
  "publicUrl": "https://xxx.trycloudflare.com" | null, "lanUrls": ["http://192.168.1.20:3000"],
  "tunnel": { "state": "starting" | "on" | "error", "message": "…" | null } | null,   // accès Internet
  "gamesPlayed": 2,
  "seats": [ { "kind": "human" | "bot" | "empty", "name": "Olga", "connected": true,
               "isYou": true, "isHost": true, "autopilot": false, "level": "normal", "fools": 1 } ],
  "spectators": ["Igor"]
}
```

### `game` (public)

```jsonc
{
  "version": 42,                       // +1 à chaque coup
  "phase": "play" | "over",
  "players": 4, "options": { ... },
  "dealer": 1, "attacker": 2, "defender": 3, "lead": 2,
  "trump": { "card": "10D", "suit": "D", "inTalon": true,
             "hiddenPending": false,     // deux atouts : une carte cachée attend au fond du talon
             "firstSuit": "D" },         // atout du début (différent de suit après le changement)
  "talonCount": 11, "discardCount": 8,
  "handCounts": [6, 6, 4, 7], "out": [false, false, false, false],
  "table": [ { "a": "9S", "d": "QS", "by": 2 }, { "a": "9H", "d": null, "by": 0 } ],
  "taking": false,                     // le défenseur a dit « Je prends »
  "passed": [false, true, false, false],
  "attackers": [0, 2],                 // les attaquants du pli (badge « attaque ») : l'attaquant principal et l'autre voisin
  "throwers": [0, 2],                  // qui peut poser maintenant (seul l'attaquant principal tant que la table est vide)
  "pending": [3],                      // qui doit encore agir pour que le pli avance (les humains
                                       // valident toujours la fin de leur attaque : action « pass »)
  "limit": 6, "boutNo": 5,
  "reveal": { "seat": 2, "card": "6D" } | null,   // plus petit atout montré pour commencer
  "loser": null, "draw": false,
  "events": [ ... ],                   // ce qui vient de se passer (pour animer)
  "log": [ { "seat": 2, "text": "Olga couvre 9♠ avec Dame♠." } ]
}
```

Événements : `deal {dealer, trump}` · `attack {seat, card}` · `beat {seat, card, index}` · `transfer {seat, card, to}` · `taking {seat}` · `pass {seat}` · `take {seat, count}` · `discard {seat, count}` · `draw {seat, count}` · `trump_change {seat, card, same}` (same : la carte cachée est de la couleur de l'atout, qui ne change pas) · `out {seat}` · `over {loser, draw}`.

### `me` (privé)

```jsonc
{
  "seat": 0,
  "hand": ["7S", "QS", "9H", "6D", "KD"],     // triée, atouts à la fin
  "actions": [
    { "key": "attack|7S", "type": "attack", "card": "7S", "label": "Rajouter 7♠" },
    { "key": "beat|1|KD", "type": "beat", "card": "KD", "index": 1, "label": "Couvrir 9♥ avec Roi♦" },
    { "key": "transfer|9D", "type": "transfer", "card": "9D", "to": 1, "label": "Transférer à Ivan avec 9♦" },
    { "key": "take", "type": "take" },
    { "key": "pass", "type": "pass", "label": "J'ai fini d'attaquer" }
  ]
}
```

Les cartes sont notées `rang + couleur` : rangs `2 … 10 J Q K A`, couleurs `S` (pique), `H` (cœur), `D` (carreau), `C` (trèfle).

## HTTP

- `GET /` : le client web (`?room=CODE` rejoint directement la partie).
- `GET /health` : renvoie `ok`.
