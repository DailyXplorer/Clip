# Clip

Historique du presse-papiers dans la barre des menus de macOS. Clip garde les derniers textes, images et fichiers copiés, et recolle l'un d'eux d'un clic dans l'app où tu étais.

## Prérequis

- macOS 14 Sonoma ou plus récent.
- Xcode, avec ton certificat Apple Development (équipe `YOUR_TEAM_ID`).
- XcodeGen : `brew install xcodegen`.

## Installer ou mettre à jour

Dans le dossier du projet :

```sh
make install
```

La commande compile Clip en Release, remplace `/Applications/Clip.app`, puis relance Clip. Si une version de Clip tourne, elle est d'abord arrêtée.

## Premier lancement

L'icône de Clip apparaît dans la barre des menus. Clip n'a pas d'icône dans le Dock.

1. Ouvre le menu de Clip. Si un bandeau orange demande l'autorisation de **coller**, clique sur « Open Settings », puis active Clip dans Réglages Système > Confidentialité et sécurité > Accessibilité. Sans elle, un clic copie l'élément sans le coller : tu fais ⌘V toi-même.
2. Si un bandeau demande l'autorisation de **lire le presse-papiers** (macOS 15.4 et plus), clique sur « Open Settings », puis choisis « Toujours autoriser » pour Clip. Sans elle, l'historique reste vide.
3. Au premier collage d'un fichier rangé dans Documents, Bureau ou Téléchargements, macOS demande l'accès à ce dossier. Accepte, sinon le fichier n'est pas collé.

## Utilisation

- **Ouvrir ou fermer** : clic sur l'icône. Le menu se ferme aussi quand une autre app passe au premier plan.
- **Coller** : clic sur un élément. Le texte est collé sans mise en forme. L'élément remonte en tête.
- **Chercher** : tape directement, le champ de recherche apparaît. La recherche ignore la casse et les accents, et porte sur les textes et les noms de fichiers. Échap vide la recherche, un second Échap ferme le menu.
- **Supprimer un élément** : survole-le, puis ⌘⌫. S'il est encore dans le presse-papiers, il en est retiré aussi.
- **Tout effacer** (corbeille, « Clear all ») : premier clic, la corbeille passe au rouge pendant 3 secondes (« Click again to clear all »). Second clic : l'historique, ses fichiers sur le disque et le presse-papiers sont vidés.
- **Réglages** (engrenage, « Settings ») : nombre d'éléments gardés (« Items kept », 5 à 100, 20 par défaut), « Launch at login », et « Quit Clip » (bouton marche/arrêt).

Chaque ligne montre l'icône de l'app d'où vient la copie. Un texte qui n'est qu'un code couleur (`#RGB`, `#RGBA`, `#RRGGBB` ou `#RRGGBBAA`) affiche une pastille de cette couleur.

## Données

Tout est dans `~/Library/Application Support/com.example.Clip/` :

- `history.json` : la liste, avec les textes et les chemins des fichiers.
- `data/` : les images et les autres contenus, un dossier par élément.
- `unreadable-<date>/`, seulement si `history.json` n'a pas pu être lu en entier (fichier abîmé, ou écrit par une version plus récente) : Clip y range l'ancien fichier et les contenus qu'il était seul à lister, sans jamais les effacer. Il garde les éléments qu'il a pu lire. « Clear all » supprime aussi ce dossier.

Ce dossier est exclu des sauvegardes Time Machine faites depuis que Clip pose cette exclusion : elles ne contiennent pas l'historique, et une restauration depuis l'une d'elles ne le ramène pas. Les sauvegardes faites avant gardent l'historique de cette époque, même après « Clear all ».

Pour un fichier copié, Clip garde seulement son chemin. Si le fichier est déplacé ou supprimé, le coller ne donne plus rien. Clip n'envoie rien sur le réseau et n'écrit aucun contenu copié dans les journaux.

## Désinstaller

1. Dans le menu de Clip, désactive « Launch at login », puis clique sur « Quit Clip » (bouton marche/arrêt, dans les réglages).
2. Supprime `/Applications/Clip.app` et le dossier `~/Library/Application Support/com.example.Clip/`.
3. Retire Clip de Réglages Système > Confidentialité et sécurité > Accessibilité.

## Développement

- `make app` : compile en Release dans `build/`. Le build échoue au moindre warning.
- `make test` : lance tous les tests. `make test ONLY=nomDuTest` lance un test de `HistoryTests`, `ONLY=Suite/nomDuTest` un test d'une autre suite. Sépare plusieurs tests par des virgules.
- Le projet Xcode est généré depuis `project.yml` par XcodeGen, à chaque `make`.

## Licences

Icônes [Phosphor](https://phosphoricons.com) (MIT) et police DM Sans (SIL OFL 1.1). Les textes des licences sont dans `Licenses/`.
