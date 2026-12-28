# Braise

Moniteur d'activité pour la barre des menus du Mac : processeur, graphismes, mémoire, réseau, bande passante
(descendante et montante), réception Wi-Fi, stockage, lectures/écritures, batterie, température, ventilateurs, consommation.

- **Clic** sur une icône : panneau avec les tuiles choisies, le détail de la mesure et les applis les plus gourmandes.
- **Clic droit** : ouvrir les réglages, quitter.
- **Wi-Fi** : la fiche liste les points d'accès à portée ; un clic en rejoint un. macOS exige pour cela l'autorisation
  de localisation (Braise ne lit pas la position). Les mots de passe retenus vont dans le trousseau.
- **Ordre** : dans les réglages, glisser les valeurs dans l'aperçu violet.
- **Réglages** (clic droit ou roue dentée) : pour chaque info, présence dans la barre et le panneau, libellé, colonnes, valeur,
  « Icône » pour remplacer le texte du libellé par une icône au choix, « Empilé » pour placer la valeur sous le libellé ou l'icône,
  et « Teinté » pour colorer les chiffres selon leur niveau, avec le thème des graphes.
  Pour l'ensemble : rafraîchissement, largeur, densité et couleur des graphes,
  point de qualité de la liaison (signal Wi-Fi ou Internet), couleur de fond des icônes,
  séparation entre les infos (sous 16 points, elles sont réunies en une seule icône), ouverture au démarrage.
  Si macOS masque les icônes faute de place, relancer l'app ouvre directement les réglages.

Compiler : `./build.sh` (Command Line Tools suffisent), puis ouvrir `build/Braise.app`.
Tester (Braise fermée, sinon la place manque dans la barre) : `build/Braise.app/Contents/MacOS/Braise --selftest`

Aucune mesure ne quitte le Mac. Seule l'option « Qualité de liaison : Internet », désactivée par défaut, envoie un ping
à 1.1.1.1 (Cloudflare) toutes les 5 secondes. Limites : le détail processeur et mémoire ne couvre que les processus
de votre session (macOS réserve les autres à l'administrateur) ; signature locale, non notarisée.
