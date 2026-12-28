# Braise

[English](README.md) | **Français**

Moniteur d'activité pour la barre des menus du Mac : processeur, graphismes, mémoire, données, bande passante
(descendante et montante), réception Wi-Fi, stockage, lectures/écritures, batterie, température, ventilateurs, consommation.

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
- **Clic droit** : ouvrir les réglages, quitter.
- **Wi-Fi** : la fiche liste les points d'accès à portée ; un clic en rejoint un. macOS exige pour cela l'autorisation
  de localisation (Braise ne lit pas la position). Les mots de passe retenus vont dans le trousseau.
- **Données** : la fiche montre les données reçues et envoyées depuis la dernière remise à zéro, au total et par appli, même après un redémarrage.
- **Attention** : pour les infos en pourcentage, fait clignoter le libellé et la valeur dans la barre sous ou sur un seuil ; chaque info a son sens et son pourcentage, et le rythme se règle aussi.
- **Ordre** : dans les réglages, glisser les valeurs dans l'aperçu violet.
- **Réglages** (clic droit ou roue dentée) : pour chaque info, présence dans la barre et le panneau, libellé, colonnes, valeur,
  « Icône » pour remplacer le texte du libellé par une icône au choix, « Empilé » pour placer la valeur sous le libellé ou l'icône,
  et « Teinté » pour colorer les chiffres selon leur niveau, avec le thème des graphes.
  Pour l'ensemble : rafraîchissement, largeur, densité et couleur des graphes,
  point de qualité de la liaison (signal Wi-Fi ou Internet), couleur de fond des icônes,
  séparation entre les infos (sous 16 points, elles sont réunies en une seule icône),
  mode compact (un seul fond et des textes plus courts, pour gagner de la place), langue
  (français, anglais ou celle du Mac), bulle au survol (appli la plus gourmande de chaque catégorie choisie, et point d'accès Wi-Fi courant), ouverture au démarrage.
  Si macOS masque les icônes faute de place, relancer l'app ouvre directement les réglages.

## Installer

macOS 13 ou plus récent, sur Mac Apple Silicon (M1 ou plus récent).

1. Télécharger `Braise-1.5.dmg` depuis la page [Releases](https://github.com/bobmorane83/Braise/releases), l'ouvrir et glisser Braise dans Applications.
2. Ouvrir Braise. L'app n'est pas notariée par Apple : macOS la bloque la première fois.
   Aller alors dans Réglages Système → Confidentialité et sécurité, puis cliquer sur « Ouvrir quand même ».

## Compiler

Créer l'image disque : `./paquet.sh`. Compiler seulement : `./build.sh` (Command Line Tools suffisent), puis ouvrir `build/Braise.app`.
Tester (Braise fermée, sinon la place manque dans la barre) : `build/Braise.app/Contents/MacOS/Braise --selftest`

Aucune mesure ne quitte le Mac. Seule l'option « Qualité de liaison : Internet », désactivée par défaut, envoie un ping
à 1.1.1.1 (Cloudflare) toutes les 5 secondes. Limites : le détail processeur et mémoire ne couvre que les processus
de votre session (macOS réserve les autres à l'administrateur) ; signature locale, non notarisée.

## Licence

[MIT](LICENSE)
