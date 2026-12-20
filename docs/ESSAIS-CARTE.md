# Contrôle sur une iCEBreaker 1.0e

**État à la livraison — aucun essai physique réalisé.** Les simulations utilisent des signaux numériques. Pour valider le montage, il faut une carte iCEBreaker 1.0e équipée du FPGA Lattice iCE40UP5K-SG48, un câble USB de données et un ordinateur.

## Avant de commencer

1. Vérifier l’intégrité des deux binaires avec `shasum -a 256 -c results/SHA256SUMS` sur macOS ou `sha256sum -c results/SHA256SUMS` sous Linux. Les deux vérifications doivent réussir.
2. Si la carte contient un autre programme, suivre la page 5 du [dossier technique](Delta8-V3-Dossier.pdf) pour identifier la carte, lire et comparer la sauvegarde de sa mémoire flash. La programmation persistante remplace son contenu de démarrage. Ne pas continuer si la carte, la capacité ou la sauvegarde ne correspondent pas.
3. Commencer avec le binaire 12 MHz et vérifier la programmation comme indiqué dans le PDF. Fermer le moniteur série. Relever l’interface B du pont USB avec `python -m serial.tools.list_ports -v`. Les commandes suivantes supposent un port identifié sans ambiguïté. Remplacer `PORT_SERIE` par son nom.

## Exécuter les vérifications

Dans le dossier du kit avec Python et pySerial installés, lancer les lignes séparément. Ces commandes écrivent les poids et entrées volatils. L’option `--cache` efface l’index volatil avant d’essayer deux emplacements.

```sh
python host/v3.py --port PORT_SERIE --size 1
python host/v3.py --port PORT_SERIE --size 511 --cache
python host/v3.py --port PORT_SERIE --size 512 --cache
```

Attendre le message « UART V3 · réponses conformes » après chaque essai. Une exécution sans `--port` utilise un modèle en mémoire et ne valide aucune carte. Un échec, une expiration ou un écart de calcul doit être consigné. Contrôler le port, le binaire chargé et la liaison avant de reprendre.

Une fois la configuration à 12 MHz validée, charger et vérifier le fichier `board/Delta8-V3-24MHz.bin` comme indiqué aux pages 5 et 6. Relancer les trois commandes en ajoutant `--fast` à chacune pour passer à 2 Mbauds.

## Relevé à compléter par l’expérimentateur

| Configuration | 1 vecteur | 511 vecteurs | 512 vecteurs | Journal joint |
|---|---|---|---|---|
| 12 MHz · 1 Mbaud | À tester | À tester | À tester | Aucun |
| 24 MHz · 2 Mbauds | À tester | À tester | À tester | Aucun |

Consigner la date, la révision de la carte, la somme SHA-256 du fichier chargé, le système, les erreurs et les reprises. Conserver les journaux et les sauvegardes en privé, hors de l’archive de diffusion. Ces essais contrôlent les résultats par la liaison série. La mesure de consommation, de température et de fréquence réelle exige des instruments distincts.
