# Braise

[English](README.md) | **Français**

Moniteur d'activité pour la barre des menus du Mac : CPU, GPU, mémoire, données, bande passante
(descendante et montante), réception Wi-Fi, stockage, lectures/écritures, batterie, température, ventilateurs, consommation et sauvegardes Time Machine.

![Le panneau de Braise ouvert sous la barre des menus](docs/panel-fr.png)

**Laisse la souris sur la barre** pour voir quelle appli consomme le plus.

![Bulle au survol avec l'appli la plus gourmande de chaque catégorie](docs/bubble-fr.png)

**Cinq thèmes de couleurs**, ou tes propres couleurs et ton propre fond.

![La barre dans cinq thèmes de couleurs](docs/themes-fr.png)

<details>
<summary><b>Voir les réglages</b> : choisis exactement ce qui s'affiche, et où</summary>

![Fenêtre de réglages de Braise](docs/settings-fr.png)

</details>

*Captures réalisées avec des données d'exemple.* **[Télécharger la dernière version](https://github.com/bobmorane83/Braise/releases/latest)**

## Fonctions

- **Clic** sur une icône : panneau avec les tuiles choisies, le détail de la mesure et les applis les plus gourmandes.
- **Clic droit** : ouvrir les réglages, les mises à jour, quitter.
- **Mises à jour** (clic droit → Mises à jour…) : affiche la version disponible et ses notes. Au choix : recherche manuelle, être prévenu
  (une recherche par jour, réglage de départ), ou installation automatique. Braise télécharge la version sur GitHub, la vérifie, se remplace et se rouvre.
- **Wi-Fi** : la fiche liste les points d'accès à portée ; un clic en rejoint un. macOS exige pour cela l'autorisation
  de localisation (Braise ne lit pas la position). Les mots de passe retenus vont dans le trousseau.
- **Données** : la fiche montre les données reçues et envoyées depuis la dernière remise à zéro, au total et par appli, même après un redémarrage.
- **Alerte** : fait clignoter le libellé et la valeur d'une info dans la barre, sous ou sur un seuil, tout de suite ou après un délai ; chaque info a son seuil dans son unité, son délai et son rythme (allumé le temps choisi, puis éteint 300 ms), et peut aussi afficher une pastille clignotante dans le panneau.
- **Batterie** : pendant la charge, une pile verte avec un éclair remplace le libellé dans la barre, et l'alerte s'arrête.
- **Time Machine** : temps écoulé depuis la dernière sauvegarde, ou avancement si une sauvegarde est en cours. La fiche montre l'étape, la quantité copiée,
  le temps restant, et chaque disque de sauvegarde : dernière sauvegarde, branché ou non, place libre et nombre de sauvegardes. **Sauvegarder maintenant** en lance une depuis le panneau. Son alerte peut prévenir après un certain nombre de jours sans sauvegarde.
- **Ordre** : dans les réglages, glisser les valeurs dans l'aperçu violet. Avec « Infos séparées », ⌘ + glisser chaque info dans la barre des menus.
- **Une configuration par écran** (Réglages → Général) : Braise retient le contenu et la présentation de la barre pour chaque écran, et change toute seule quand l'écran principal change. Un nouvel écran part des réglages en service.
- **Seulement sur l'écran principal** (Réglages → Général) : quand macOS montre la barre des menus sur plusieurs écrans, Braise reste vide sur les autres. macOS y garde sa place réservée.
- **Réglages** (clic droit ou roue dentée) : la liste montre chaque info telle qu'elle est dans la barre ; un clic ouvre sa fiche.
  On y choisit où l'afficher (barre, panneau), son libellé en texte ou en icône, son graphe, sa valeur,
  à côté ou sous le libellé, ses chiffres colorés selon leur niveau, et son alerte.
  La fiche « Général » vaut pour l'ensemble : rafraîchissement, couleur des graphes, couleur de fond des icônes,
  séparation entre les infos (sous 16 points, elles sont réunies en une seule icône),
  mode compact (un seul fond et des textes plus courts, pour gagner de la place), infos séparées
  (une icône par info, à placer où l'on veut dans la barre des menus), langue
  (français, anglais ou celle du Mac), thème de l'interface (automatique, sombre ou clair ; la barre des menus suit toujours macOS), ouverture au démarrage.
  La page « Bulle au survol » choisit les infos montrées dans la bulle, leur ordre (glisser une ligne) et le nombre d'applis de chacune, de 1 à 5. Les infos sans appli
  montrent leur valeur avec une précision, comme l'espace libre, l'autonomie ou le point d'accès Wi-Fi courant.
  Si macOS masque les icônes faute de place, relancer l'app ouvre directement les réglages.

## Installer

macOS 13 ou plus récent, sur Mac Apple Silicon ou Intel. Le même fichier convient aux deux. Sur Intel, certaines mesures (température, consommation, GPU par appli) dépendent du modèle.

1. Télécharger `Braise-1.9.dmg` depuis la page [Releases](https://github.com/bobmorane83/Braise/releases), l'ouvrir et glisser Braise dans Applications.
2. Ouvrir Braise. L'app n'est pas notariée par Apple : macOS la bloque la première fois.
   Aller alors dans Réglages Système → Confidentialité et sécurité, puis cliquer sur « Ouvrir quand même ».

## Compiler

Créer l'image disque : `./paquet.sh`. Compiler seulement : `./build.sh` (Command Line Tools suffisent), puis ouvrir `build/Braise.app`.
Tester (Braise fermée, sinon la place manque dans la barre) : `./test.sh`

Aucune mesure ne quitte le Mac. Une fois par jour, sauf en « Recherche manuelle », Braise demande à GitHub le numéro de la dernière version.
L'option « Qualité de liaison : Internet », désactivée par défaut, envoie un ping à 1.1.1.1 (Cloudflare) toutes les 15 secondes, ou 5 en cas de doute. Limites : le détail CPU et mémoire ne couvre que les processus
de votre session (macOS réserve les autres à l'administrateur) ; signature locale, non notarisée.

## Licence

[MIT](LICENSE)
