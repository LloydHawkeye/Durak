# Durak entre amis

Le **Durak** (« le fou »), le jeu de cartes russe, à jouer en ligne avec des amis : parties privées par code, de 2 à 6 joueurs, des bots pour compléter la table. Deux versions qui jouent ensemble à la même table :

- **web** ([`web/`](web/)) : on joue dans le navigateur, rien à installer ;
- **Godot 4.6** ([`godot/`](godot/)) : le même jeu dans une fenêtre, qui se connecte au même serveur.

Le serveur Node ([`server/`](server/)) arbitre tout (règles, bots, salons). Pour jouer par Internet, il ouvre un tunnel **cloudflared** gratuit, sans compte : il donne un lien à envoyer aux amis.

Les règles, et la comparaison des sources qui les ont fixées, sont dans [REGLES.md](REGLES.md).

> Phase de test entre amis. Une fois le jeu au point, la version web et le tunnel seront retirés : il ne restera que le jeu Godot, en ligne par Epic Online Services, comme pour le Tock.

---

## Jouer

Il faut **Node.js 18 ou plus récent** sur le PC qui héberge, et **cloudflared** pour jouer par Internet (`winget install --id Cloudflare.cloudflared`).

### Par Internet

1. Double-clic sur **`jouer-en-ligne.bat`** (la première fois, il installe la dépendance du serveur). Le navigateur s'ouvre et la fenêtre affiche le lien public, du genre `https://mot-mot-mot.trycloudflare.com`.
2. Entre ton nom, **Créer une partie**. Le salon donne le **lien à envoyer** (`…/?room=CODE`) : bouton « Copier ».
3. Tes amis ouvrent le lien dans leur navigateur. Ou, dans le jeu Godot, ils collent ce lien dans le champ **Serveur** de l'accueil : le code se remplit tout seul, puis **Rejoindre**.
4. Garde la fenêtre du serveur ouverte pendant la partie : la fermer arrête tout. Le lien change à chaque lancement.

### Sur le même Wi-Fi

**`jouer-en-local.bat`** : la fenêtre affiche l'adresse du réseau local (`http://192.168.x.x:3000`). Les autres l'ouvrent dans leur navigateur, ou la mettent dans le champ Serveur du jeu Godot.

### Le jeu Godot

Ouvre `godot/project.godot` dans **Godot 4.6** et lance le projet (F5). Le champ **Serveur** accepte `localhost:3000`, une adresse `ws://…/ws`, ou directement le lien reçu (`https://….trycloudflare.com/?room=CODE`).

## La partie

- **Salon** : 2 à 6 places. Chacun clique « S'asseoir » ; l'hôte peut mettre des bots (facile, moyen, fort) et choisit les **règles de la table** : nombre de places, paquet (24, 36 ou 52 cartes), Podkidnoy (à rajouts) ou Perevodnoy (à transfert), qui peut rajouter, 5 cartes au premier pli, échange du 6 d'atout, équipes, qui attaque aux parties suivantes. Au lancement, les places vides sont prises par des bots.
- **Jouer** : clique une carte pour attaquer ou rajouter (les cartes jouables ont un contour doré, les autres sont estompées). En défense, clique la carte qui couvre ; si elle peut couvrir plusieurs cartes de la table, celles-ci s'illuminent : clique celle à couvrir. Recliquer la carte (ou Échap) annule. Survoler une carte montre ce qu'elle peut couvrir.
- **Je prends** ramasse la table. **Passer** dit qu'on ne rajoute plus rien ; si on ne fait rien, on passe tout seul au bout de 12 secondes (compte à rebours sur le bouton). Un joueur qui n'a rien à rajouter passe automatiquement.
- **Transfert** (Perevodnoy) : un emplacement « Transférer à … » apparaît sur la table quand la carte choisie le permet.
- Un **compteur de durak** par place est tenu d'une partie à l'autre. Le durak distribue la revanche.
- **Déconnexion** : la place attend 30 secondes, puis un pilote automatique joue jusqu'au retour du joueur (il retrouve sa place en rouvrant le lien). En cours de partie, un spectateur peut prendre la place d'un bot.
- Discussion dans le salon et pendant la partie.

## Organisation du code

```
server/            serveur Node.js (seule dépendance : ws)
  src/engine.js    règles du Durak : coups légaux, pli, pioche, fin de partie
  src/bot.js       bots (3 niveaux) : ne voient que leur main et la table
  src/rooms.js     salons, places, bots en temps réel, reconnexion, pilote automatique
  src/server.js    HTTP (client web) + WebSocket /ws
  src/online.js    serveur + tunnel cloudflared (jouer-en-ligne.bat)
  test/            règles (dont 1 800 parties entre bots) et réseau
web/               client web, sans étape de construction
godot/             client Godot 4.6 (GDScript, interface construite en code)
tools/             conversion des cartes SVG en PNG, dos des cartes
REGLES.md          sources comparées et règles retenues
PROTOCOLE.md       messages échangés entre le serveur et les jeux
CREDITS.md         auteurs des cartes et des sons
```

## Tests

```powershell
cd server; npm install; npm test
```

Le jeu Godot se teste tout seul contre le serveur local (une fenêtre s'ouvre, joue une partie entière par les mêmes fonctions que la souris, enregistre des captures et se ferme) :

```powershell
& "C:\chemin\Godot_v4.6-stable_win64_console.exe" --path godot -- --autotest --players=4 --shots=captures
```

Options : `--players=2..6`, `--options=perevodnoy,teams,trumpExchange,firstBoutFive,showTransfer`, `--join=CODE` (rejoint une partie créée ailleurs, par exemple dans le navigateur, pour tester le jeu croisé web + Godot), `--server=…`.

## Cartes et sons

Cartes « Vector Playing Cards » (domaine public), sons Kenney (CC0) : voir [CREDITS.md](CREDITS.md). Pour régénérer les PNG des cartes (dans `web/assets/cards/`, à recopier dans `godot/assets/cards/`) : `pip install resvg-py`, puis `python tools/render_cards.py <dossier des SVG> web/assets/cards 240`.
