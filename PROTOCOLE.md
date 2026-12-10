# Protocole joueur ⇄ hôte

Le jeu de celui qui crée la partie l'**héberge** (`godot/scripts/host/`) : il est l'unique arbitre, calcule les coups légaux de chaque joueur et les lui envoie. Le joueur renvoie seulement la **clé** du coup choisi. Chaque message est un objet JSON avec un champ `t` (type).

- Le joueur de l'hôte lui parle directement, dans le même jeu (`Host.LocalConn`).
- Les autres passent par **Epic Online Services** : connexion P2P (`EOSGMultiplayerPeer`, prise `durak`), par les relais d'Epic. Un paquet EOS fait au plus 1170 octets : chaque message est découpé en morceaux de 1100 octets, précédés d'un octet (1 : dernier morceau), et recollé à l'arrivée. Toutes les 2,5 s, l'invité envoie `ping` (l'hôte répond `pong`) ; 10 s sans rien recevoir et la connexion est tenue pour perdue (reconnexion).
- **Annonce** : chaque partie hébergée est un salon EOS (seau `durak:1`) dont l'hôte est le seul membre. Attributs : `VER` (version du jeu en ligne), `CODE`, `PUB` (1 : publique, dans la liste), `HOST` (nom de l'hôte), `PLAYERS` (humains assis), `SEATS`, `STATUS` (`lobby`, `playing`, `finished`), `DECK`, `TRANSFER`. Rejoindre par code : recherche sur `CODE`, puis P2P avec le propriétaire du salon.

## Joueur → hôte

| `t` | Champs | Effet |
|---|---|---|
| `hello` | `clientId?`, `name?` | Premier message. `clientId` (8 à 64 caractères `[A-Za-z0-9_-]`) permet de retrouver sa place après une déconnexion. |
| `create` | `name`, `options?` | Crée une partie ; le créateur en est l'hôte. Refusé aux joueurs venus par Epic (on crée sa partie chez soi). |
| `join` | `code`, `name` | Rejoint une partie par son code (5 caractères, majuscules ou non). |
| `leave` | — | Quitte la partie (en cours de jeu, un bot prend la place). |
| `rename` | `name` | Change de nom. |
| `sit` | `seat` | Prend une place libre ou celle d'un bot (dans le salon), ou la place d'un bot (en cours de partie). |
| `add_bot` / `clear_seat` | `seat` | Hôte, dans le salon : ajoute un bot ou libère une place. |
| `bot_level` | `seat`, `level` (`easy`, `normal`, `hard`) | Hôte : niveau d'un bot. |
| `options` | `options` (voir plus bas, `players` compris) | Hôte, dans le salon. |
| `start` | — | Hôte : lance la partie (les places vides deviennent des bots). Sert aussi pour la revanche. |
| `to_lobby` | — | Hôte, partie terminée : retour au salon. |
| `act` | `key` | Joue le coup dont la clé figure dans `me.actions`. |
| `chat` | `text` | Message dans la discussion. |
| `ping` | `ts?` | L'hôte répond `pong`. |

## Hôte → joueur

| `t` | Contenu |
|---|---|
| `welcome` | `clientId` (à conserver), `name`, `roomCode` (ou `null`). |
| `state` | `room`, `game` (ou `null` dans le salon) et `me` (ou `null` pour un spectateur). Envoyé à chaque changement. |
| `chat` | `message: {from, seat, text, ts, system?}` |
| `chat_history` | `messages: [...]` |
| `error` | `message` (en français, à afficher tel quel). |
| `left` | On a bien quitté la partie. |
| `closed` | `message` : l'hôte a arrêté la partie (ou fermé son jeu). Retour à l'accueil, sans reconnexion. |

### `room`

```jsonc
{
  "code": "K7QX2", "status": "lobby" | "playing" | "finished",
  "options": { "players": 4, "deck": 52, "transfer": true,
               "throwIn": "neighbours", "firstBoutFive": false,
               "twoTrumps": true, "nextStart": "left_of_fool" },
  "youAreHost": true, "yourSeat": 0,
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
