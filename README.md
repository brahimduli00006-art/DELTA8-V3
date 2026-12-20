# DELTA8 V3 • Prototype d’accélérateur IA pour carte iCEBreaker 1.0e

**Édition sous licences libres · 20 décembre 2026.** Le circuit a été simulé, synthétisé et routé. Les [essais sur carte](docs/ESSAIS-CARTE.md) restent à réaliser. La conception et la documentation ont été réalisées avec assistance de l’IA.

## Réutilisation

| Partie du kit | Licence des contributions DELTA8 |
|---|---|
| Circuit Verilog, plans, modèles 3D, configurations et résultats | [CERN-OHL-P-2.0](LICENSES/CERN-OHL-P-2.0.txt) |
| Pilote Python, scripts, logiciels de test et guides en texte | [Apache-2.0](LICENSES/Apache-2.0.txt) |

Ces licences permettent notamment l’usage commercial. Chaque licence concerne les éléments indiqués. Les parties de tiers conservent leurs conditions. Voir [le périmètre exact](LICENSE), [les attributions](NOTICE) et [la revue des éléments tiers](THIRD_PARTY.md).

Pour redistribuer le kit, garder les licences et les avis correspondants avec les fichiers. Pour les sources matérielles modifiées et redistribuées, signaler la date et la nature des changements. Pour les logiciels modifiés et redistribués, signaler clairement les fichiers modifiés. Les avis des sources Verilog et du brochage sont placés dans les fichiers voisins portant le suffixe `.license` pour conserver les numéros de ligne utilisés par les outils.

## Prise en main

Le projet cible le **FPGA Lattice iCE40UP5K-SG48**. Pour commencer, ouvrir le PDF dans `docs/`. La page 3 montre le placement dans le FPGA. Le marquage DELTA8 de la maquette est illustratif. Lancer les commandes depuis la racine décompressée `Delta8-V3`.

## Voir et tester sans carte

- Sur iPhone ou iPad, essayer `modeles/Delta8-V3.usdz` dans Fichiers. Le fichier GLB est prévu pour les visionneuses 3D et Blender. La dimension nominale de la maquette est de 7 × 7 × 0,90 mm. Ce modèle extérieur ne sert pas d’empreinte pour un circuit imprimé.
- Avec Python 3, lancer `python3 host/v3.py --size 512 --cache`. Le mode hors ligne confronte les trames à un modèle Python. Pour simuler aussi les composants, utiliser les bancs décrits plus loin.
- Pour tester un autre lot de données, lancer `python3 host/v3.py --json host/exemple.json --show`. Le pilote contient le protocole et le format des trames dans sa documentation d’en-tête.

## Choisir sa configuration

Les deux versions partagent les 32 poids INT4 et deux voies de traitement. Les résultats INT16 des ordres B et R sont exacts pour tous les opérandes de ce format quand le mode activation est désactivé. Le bloc ne calcule pas à lui seul un réseau complet. Les modèles doivent être décomposés en petits produits matriciels.

| Binaire dans board | Horloge de travail | UART 8N1 | Commande du pilote après programmation |
|---|---|---|---|
| Delta8-V3.bin | 12 MHz, oscillateur de la carte | 1 Mbaud | `python host/v3.py --port PORT_SERIE --size 512 --cache` |
| Delta8-V3-24MHz.bin | 24 MHz, PLL à partir de 12 MHz | 2 Mbauds | `python host/v3.py --port PORT_SERIE --size 512 --cache --fast` |

Commencer à 12 MHz pour le premier essai physique. Les deux binaires remplacent le programme de démarrage si on écrit la mémoire flash. Vérifier la révision de la carte, sauvegarder et comparer la flash **avant** toute écriture, comme indiqué en page 5. Pour essayer la variante à 24 MHz, utiliser le second fichier aux deux commandes de l’étape 4 et ajouter `--fast` à l’essai. Ne pas changer la fréquence de l’oscillateur de la carte. Aucun outil dans le kit ne programme automatiquement la carte.

Les scripts avec `--cache` remettent à zéro l’index des matrices volatiles. Le protocole attend une seule commande en cours et ne comprend pas de CRC. Un ordre P reste actif jusqu’à Z ou à la réinitialisation. Les poids et les lots restent en mémoire pour calculer sur les mêmes entrées tant qu’ils ne sont pas remplacés. En cas de perte de synchronisation, attendre la fin de l’envoi, réinitialiser le montage puis recharger les données et les poids. Un lot incomplet expiré rend nécessaire le rechargement explicite des poids.

## Architecture

- `rtl/v3core.v` traite les vecteurs pairs. Chaque bloc SB_MAC16 réalise deux produits signés indépendants. La logique calcule les seize autres produits de cette voie.
- `rtl/v3logic.v` traite les vecteurs impairs avec 32 produits en logique. Un poids se décompose en deux chiffres en base 4, celui de rang supérieur étant signé. Les multiples d’une même entrée sont partagés entre les huit sorties.
- `rtl/batch2.v` gère le chargement de 1 à 512 vecteurs, le traitement parallèle et la restitution dans l’ordre. Après amorçage, deux vecteurs sont acceptés à chaque cycle tant qu’ils sont disponibles. Chaque voie a une latence de trois cycles. Une taille impaire laisse une seule voie utile au dernier départ. Les sorties à chaque front ne prouvent pas une utilisation permanente en présence d’attentes série.
- La plage d’un produit signé est comprise entre −1 016 et 1 024. Les quatre produits donnent de −4 064 à 4 096. Le biais de −2 048 à 2 047 est ajouté puis ReLU conserve la partie positive, de 0 à 6 143. Les 14 bits internes suffisent, avec extension de signe vers 16 bits. La réduction facultative à 8 bits décale puis sature. Elle peut perdre de la précision.
- `rtl/coeff_store.v` affecte 4 SPRAM de 16 384 × 16 bits et 10 blocs EBR de 256 × 16 bits au magasin. Les 68 096 mots de 16 bits logent 8 512 matrices, soit 272 384 poids INT4. Les 20 autres EBR servent aux vecteurs et résultats. Un emplacement réservé peut rester vide ou inactif.
- `rtl/top.v` gère la liaison. `rtl/top24.v` ajoute une PLL reliée à l’entrée de la broche 35 et synchronise son verrouillage. En rétroaction simple, 12 MHz × (63 + 1) / (0 + 1) / 2⁵ = 24 MHz et le VCO fonctionne à 768 MHz. Chaque bit dure douze cycles de l’horloge interne dans les deux configurations.

## Reproduire les contrôles sous Linux x86-64

Utiliser Python 3.12, un compilateur C++20 et GNU Make. Les versions de référence figurent dans requirements.txt. La compilation et le routage des variantes les plus remplies peuvent prendre plusieurs minutes.

```sh
sha256sum -c MANIFEST.sha256
python3 -m venv .venv
. .venv/bin/activate
python -m pip install -r requirements.txt
sh tests/core.sh
sh tests/run_digits_batch2.sh
sh tests/uart.sh rtl expert
sh tests/uart_link.sh
sh tests/liaison.sh
sh board/rebuild12.sh
sh tests/uart.sh gates expert
sh board/build.sh fast 7 router1
cmp board/Delta8-V3-24MHz.bin build/fast.bin
sh tests/pll.sh
python board/positions.py fast
```

Sur macOS, `shasum -a 256 -c MANIFEST.sha256` permet de contrôler l’archive. Vérifier le manifeste juste après extraction, avant les essais qui régénèrent des rapports.

La révision initiale 12 MHz de l’enveloppe, conservée sous `board/top12.v`, permet de restituer les mêmes noms internes de cellules avant l’ajout conditionnel de la PLL. Utiliser uniquement les sources choisies par chaque script. La commande Yosys `synth_ice40` laisse intacts les DSP déclarés explicitement. Le projet emploie les modèles de cellules iCE40 de Yosys pour la simulation après synthèse. Pour la variante 24 MHz, le banc remplace exclusivement la PLL par une horloge idéale et un signal de verrouillage simulé. Le fonctionnement analogique, les délais réels, le débit USB, la température et la puissance ne sont pas validés.

## Évaluer les gains

Dans `results/`, les essais du cœur, du pilote, de la liaison, de la classification et des cellules sont séparés. `tests/reference_v2/` contient la référence nécessaire à la comparaison. Les 360 images de Digits restent dans leur ordre de test. Le gain en cycles inclut la mise à jour des poids et exclut les transactions USB. Le cumul entre sous-matrices du réseau 64 → 16 → 10, l’ajout des biais, les conversions d’échelle et le classement du réseau restent sur l’ordinateur dans cet essai pour garder la même référence V2. Les fonctions intégrées de post-traitement sont contrôlées séparément.

Le test `liaison.sh` simule l’horloge, RX et TX uniquement. Il envoie la même matrice et les mêmes 512 vecteurs aux deux versions, puis vérifie les 4 096 résultats. L’hôte simulé repart deux cycles après le dernier bit d’arrêt. La V3 combine le regroupement par lots et un débit série supérieur. Le gain de ce test inclut ces deux changements.

Les modèles 3D et les rapports représentent un projet de FPGA. La carte d’implantation est une carte de sites programmables. Aucun plan de masques, fichier GDSII ou essai sur silicium dédié n’est fourni.
