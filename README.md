# Durak — Le jeu du fou

Le **Durak** (« дурак », *le fou*) est le jeu de cartes le plus joué en Russie et dans l'ex-URSS. Il n'y a pas de gagnant mais **un perdant** : le dernier joueur qui a encore des cartes en main est le *durak*. Ce dépôt est le jeu pour Windows, fait avec **Godot 4.6** ([`godot/`](godot/)). On y joue **en ligne** entre amis, de 2 à 6 joueurs (parties publiques, ou privées avec un code à partager), par Epic Online Services, gratuit et sans serveur à héberger. Des bots complètent la table.

**Le principe :** chacun a 6 cartes, une couleur est l'**atout**. À chaque pli, un joueur en **attaque** un autre en posant une carte ; le **défenseur** doit la **couvrir** avec une carte plus forte de la même couleur, ou avec un atout. Ses voisins peuvent **rajouter** des cartes d'un rang déjà sur la table. S'il couvre tout, les cartes partent à la défausse et c'est à lui d'attaquer ; sinon, il **ramasse** toute la table. Après chaque pli, on repioche jusqu'à 6 cartes. Quand le talon est vide, celui qui n'a plus de carte sort du jeu : le dernier à en garder a perdu.

**Règles par défaut :** paquet de **52 cartes** (du 2 à l'As, l'As est toujours la plus forte), le défenseur est attaqué par **ses deux voisins**, le **transfert** est permis (tant que rien n'est couvert, le défenseur pose une carte du même rang et l'attaque passe au joueur suivant), et **deux atouts** (une carte cachée au fond du talon donne le nouvel atout quand elle est piochée). L'hôte peut changer chaque règle dans le salon. Toutes les règles, et la comparaison des sources qui les ont fixées, sont dans [REGLES.md](REGLES.md).

> Une version jouable dans un navigateur (client web, serveur Node.js et tunnel cloudflared) a servi pendant les premiers tests. Elle a été retirée : seul le jeu Godot reste, en ligne par Epic Online Services, et les règles ne sont plus écrites qu'une fois.

---

## Jouer avec des amis

### En ligne

1. Lance `Durak.exe` (le jeu exporté, voir plus bas), ou ouvre `godot/project.godot` dans **Godot 4.6** et lance le projet (F5).
2. Entre ton nom, puis :
   - **Créer une partie** : elle est **publique** (dans la liste des parties, tout le monde peut la rejoindre), sauf si tu coches **« Partie privée »** (seuls ceux qui ont le code entrent). Le salon affiche le code à donner aux amis (bouton « Copier »), et l'hôte peut changer d'avis (case « Partie privée » du salon) ;
   - **Rejoindre** : tape le code reçu (5 caractères), ou clique sur « Rejoindre » dans la liste des **parties publiques** (elle s'actualise toute seule). Une partie déjà commencée se **regarde** (bouton « Regarder ») : on peut y prendre la place d'un bot.
3. Garde le jeu ouvert pendant la partie : c'est lui qui l'héberge. Si l'hôte quitte, la partie s'arrête pour tout le monde : les autres joueurs sont prévenus et reviennent à l'accueil.

Le jeu en ligne passe par **Epic Online Services** (EOS), gratuit : connexion anonyme (un identifiant d'appareil, sans compte ni mot de passe), liste des parties (un salon EOS par partie, qui sert d'annonce), et messages entre les joueurs en **P2P**, toujours par les relais d'Epic : aucun joueur ne voit l'adresse IP des autres. Rien à installer ni à ouvrir dans le pare-feu. Une partie qui vient d'être créée met quelques secondes à apparaître chez Epic : la recherche par code réessaie pendant ce temps.

Chaque PC a son identifiant chez Epic, gardé d'un lancement à l'autre. Deux jeux ouverts sur le même PC peuvent jouer ensemble (le second prend un identifiant à part), mais une heure au plus : au renouvellement de la connexion, Epic redonne aux deux le même identifiant. Pour jouer entre amis, chacun sur son PC.

Sans connexion à Epic (identifiants absents, pas d'Internet), on peut quand même créer une partie et jouer contre des bots ; l'accueil et le salon disent que personne ne peut rejoindre.

**Menu** : touche **Échap** ou bouton « Menu » en partie et au salon : continuer, options, règles, crédits, quitter la partie, quitter le jeu. La partie continue pendant que le menu est ouvert. **Crédits** : auteur, cartes, sons, Godot, Epic Online Services et l'extension EOSG.

**Son** : petits effets (cartes posées, pioche, mélange, défausse, à toi de jouer, victoire, défaite, coup refusé), sons libres de Kenney.

**Options** (accueil, menu ; les choix sont retenus) : **volume du son** (curseur, à 70 % au premier lancement), couper le son, **taille des cartes** (petites, moyennes par défaut, grandes ou très grandes ; au-delà de 14 cartes, la main passe sur deux rangées), **tri de la main** (par couleur ou par force, les atouts toujours à droite) et plein écran.

### Préparer le jeu (une fois, après avoir cloné le dépôt)

Le jeu en ligne a besoin de deux choses qui ne sont pas dans git :

1. **L'extension EOSG** (Epic Online Services pour Godot, de 3ddelano, licence MIT), avec le SDK d'Epic : `powershell -ExecutionPolicy Bypass -File tools\installer-eos.ps1`. Le script télécharge la version 3.0.0, vérifie son empreinte SHA-256 et l'installe dans `godot/addons/epic-online-services-godot/`.
2. **Les identifiants du jeu** chez Epic : copier `godot/scripts/online/eos_credentials.example.gd` en `eos_credentials.gd` et le remplir depuis le portail développeur d'Epic (produit « Durak » : Product ID, Sandbox ID, Deployment ID ; un client qui permet la connexion anonyme, les salons et le P2P ; une clé de chiffrement de 64 caractères hexadécimaux, tirée au hasard). **Ce fichier ne doit jamais être publié** (il est ignoré par git). Pas besoin d'activer *Epic Account Services*.

Sans eux, le jeu marche toujours, contre des bots seulement.

### Le jeu exporté (dossier `build/Durak/`)

Dans Godot, **Projet > Exporter…**, préréglage **« Windows Desktop »**, puis **Exporter le projet**. On obtient le dossier `build/Durak/` : `Durak.exe` (le jeu, avec les images des cartes et les sons) et les trois DLL du jeu en ligne (`libeosg…dll`, `EOSSDK-Win64-Shipping.dll`, `xaudio2_9redist.dll`), à garder **à côté de l'exe**. C'est ce dossier qu'on donne aux joueurs (dans un zip). La même chose en ligne de commande :

```powershell
& "C:\chemin\vers\Godot_v4.6-stable_win64_console.exe" --headless --path godot --export-release "Windows Desktop" ../build/Durak/Durak.exe
```

L'icône du jeu est `godot/icon.svg` (fenêtre) et `godot/icon.ico` (l'exe). Il faut les modèles d'export de Godot 4.6, à installer une fois depuis le menu **Éditeur** de Godot, ainsi que l'extension EOSG et les identifiants (voir plus haut) : l'exe contient les identifiants du jeu chez Epic, comme tout jeu qui utilise Epic Online Services. L'exe n'est pas signé : au premier lancement, Windows peut afficher « Windows a protégé votre ordinateur » ; cliquer sur « Informations complémentaires » puis « Exécuter quand même ». Après une modification du jeu, il faut refaire l'export.

> Les parties sont gardées en mémoire par le jeu qui héberge : elles sont perdues s'il s'arrête.

## Parties

- Créer une partie donne un **code à 5 caractères** (ex. `K7QX2`). La partie est publique (dans la liste) ou privée (le code seulement).
- **2 à 6 places**. Dans le salon, chacun clique **« S'asseoir »** sur une place libre. L'hôte peut mettre des bots ; au lancement, les places vides sont prises par des bots. On peut donc jouer seul contre des bots, ou entre amis avec des bots pour compléter.
- **Niveau des bots**, réglable bot par bot par l'hôte : **facile**, **moyen** (par défaut) ou **fort**. Un bot ne voit que sa main, la table et le nombre de cartes de chacun, jamais les cartes des autres ni l'ordre du talon.
- **Règles de la table** (choisies par l'hôte dans le salon, chacune expliquée en une phrase) :
  - **paquet** : 52 cartes (par défaut), 36 cartes (du 6), ou 24 cartes (du 9, à 2 ou 3 joueurs) ;
  - **qui attaque le défenseur** : ses deux voisins (par défaut) ou tous les autres joueurs ;
  - **transfert** (oui par défaut) ;
  - **5 cartes au plus au premier pli** (non par défaut) ;
  - **deux atouts** (oui par défaut) ;
  - **qui attaque aux parties suivantes** : le voisin de gauche du durak (par défaut), le voisin de droite (on attaque le durak), ou toujours le plus petit atout.
- **Fin d'attaque toujours validée** : un pli ne se termine jamais sans que chaque attaquant humain ait cliqué **« J'ai fini d'attaquer »** (ou « J'ai fini de donner » quand le défenseur ramasse). Rien n'est jamais joué à ta place. Après 20 secondes, un petit son et le bouton qui pulse le rappellent ; les bots valident seuls.
- Un **compteur de durak** par place est tenu d'une partie à l'autre. Le durak distribue la revanche.
- **Déconnexion** : le jeu se reconnecte tout seul. La place attend son joueur 30 secondes, puis un pilote automatique joue jusqu'à son retour. En ligne, une coupure est vue en 10 secondes environ.
- **Quitter** : un invité rend sa place (un bot la prend si la partie est en cours) ; l'hôte arrête la partie pour tout le monde.
- Il y a une discussion (chat) dans le salon et pendant la partie.

Pendant la partie, on clique une carte de sa main : les cartes jouables ont un contour doré, les autres sont estompées. En attaque, la carte est posée. En défense, si elle peut couvrir plusieurs cartes de la table, celles-ci s'illuminent : on clique celle à couvrir. Si elle permet aussi de transférer, un emplacement « Transférer à … » apparaît sur la table. Survoler une carte montre ce qu'elle peut couvrir. Recliquer la carte (ou Échap) annule le choix. **« Je prends »** ramasse la table.

L'**atout** a sa propre zone en bas à gauche du tapis, à part du talon : avec deux atouts, elle signale la carte cachée, puis le changement d'atout quand elle est piochée. La colonne de droite montre les joueurs (rôle et nombre de cartes), le déroulement des derniers coups et la discussion.

## Cartes

Cartes « Vector Playing Cards » de Byron Knoll (domaine public), converties en PNG dans `godot/assets/cards/` ; le dos (`tools/cards/back.svg`) est propre au jeu. Pour les régénérer : `pip install resvg-py`, puis `python tools/render_cards.py <dossier des SVG> godot/assets/cards 240`. Sons : Kenney (CC0). Détail dans [CREDITS.md](CREDITS.md).

## Organisation du code

```
godot/                 jeu Godot 4.6 (GDScript, interface construite en code)
  scripts/main.gd      écrans accueil / salon / partie, menu, options
  scripts/card_view.gd une carte (texture lissée, contour, survol)
  scripts/net.gd       connexion à la partie : directe (partie hébergée ici) ou P2P par Epic
  scripts/host/        hébergement d'une partie : moteur de règles (engine.gd), bots (bot.gd),
                       parties et places (rooms.gd, room.gd), hébergement dans le jeu (host.gd)
  scripts/online/      jeu en ligne par Epic Online Services : connexion, annonces des
                       parties, messages en P2P (identifiants : eos_credentials.gd, hors git)
  scripts/journal.gd   journal de diagnostic (user://journal/ : connexion, coupures, erreurs ;
                       jamais de nom, de discussion ni d'identifiant)
  assets/              images des cartes et sons
  addons/              EOSG, installée par tools/installer-eos.ps1 (hors git)
  tests/               règles, bots et salons (rules_check.gd)
tools/                 installation d'EOSG, conversion des cartes SVG en PNG, dos des cartes
REGLES.md              sources comparées et règles retenues
PROTOCOLE.md           messages échangés entre le jeu qui héberge et les joueurs
CREDITS.md             auteurs des cartes, des sons et des bibliothèques
```

Le jeu qui héberge calcule les coups légaux et arbitre tout. Les autres jeux ne font qu'afficher l'état et proposer les coups reçus : on ne peut pas tricher en modifiant son jeu.

## Tests

- **Règles, bots et salons** (`godot/tests/rules_check.gd`, 19 tests, une trentaine de secondes) : couvrir, rajouts, limites du pli, transfert, deux atouts, validation de fin d'attaque, centaines de parties complètes entre bots avec toutes les options (conservation des cartes, jamais de partie bloquée), salon (invité, hôte, options, pilote automatique, reconnexion) :

  ```powershell
  & "C:\chemin\Godot_v4.6-stable_win64_console.exe" --headless --path godot --script res://tests/rules_check.gd
  ```

- **Partie automatique** : une fenêtre s'ouvre, joue une partie entière contre des bots par les mêmes fonctions que la souris, enregistre des captures et se ferme :

  ```powershell
  & "C:\chemin\Godot_v4.6-stable_win64_console.exe" --path godot -- --autotest --players=4 --bot-delay=300 --shots=captures
  ```

  Options : `--players=2..6`, `--options=podkidnoy,all,deck36,oneTrump,firstBoutFive` (écarts aux règles par défaut), `--take` (le testeur prend tout, pour voir une très grosse main), `--cards=0..3` (taille des cartes), `--sort=rank` (main triée par force), `--home` (capture de l'accueil seulement), `--fresh-id` (nouvel identifiant de joueur ; plusieurs fenêtres du jeu ouvertes sur le même PC en prennent déjà chacune un), `--eos-cache=nom` (cache EOS et identifiant Epic à part, pour deux jeux en ligne sur le même PC).

- **Jeu en ligne** (il faut Internet, l'extension EOSG et les identifiants) : deux jeux sur le même PC. Le premier crée et annonce la partie, attend un invité et écrit le code (`[autotest] partie en ligne : CODE`), à donner au second :

  ```powershell
  & "C:\chemin\Godot_v4.6-stable_win64_console.exe" --path godot -- --autotest --online --guests=1 --players=3
  ```

  ```powershell
  & "C:\chemin\Godot_v4.6-stable_win64_console.exe" --path godot -- --autotest --join=CODE --eos-cache=invite --name=Invite
  ```

  Options : `--private` (partie privée), `--leave-lobby` (l'hôte quitte son salon annoncé : il doit revenir à l'accueil sans laisser d'annonce chez Epic), `--soak=SECONDES` (endurance : revanches enchaînées, mémoire et connexion toutes les 30 s), `--force-renew` (coupe la connexion à Epic toutes les 30 s : elle doit se renouveler sans gêner la partie), `--force-cut` (avec `--force-renew`, chez l'invité : 12 s de silence juste après chaque renouvellement, il doit se reconnecter), `--speed=2` (accélère le jeu, pas les délais d'Epic). Pour le vrai renouvellement d'Epic au bout d'une heure : hôte et invité avec `--soak=4200`, **sur deux PC différents**. Epic ne garde qu'un identifiant d'appareil par session Windows : deux jeux sur le même PC finissent par avoir le même identifiant chez Epic au premier renouvellement (au bout d'une heure), et ne peuvent plus jouer ensemble.
