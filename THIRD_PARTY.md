# DELTA8 V3 • Origine des composants

Revue du 20 décembre 2026, sur la copie de distribution. Les liens indiquent les sources de référence. Les textes des licences et les avis sont également fournis hors ligne dans [LICENSES](LICENSES/) et [NOTICE](NOTICE).

## Composants fournis

| Élément du kit | Origine vérifiée | Traitement retenu |
|---|---|---|
| `board/icebreaker.pcf` | [Exemple iCEBreaker de Project IceStorm](https://github.com/YosysHQ/icestorm/blob/main/examples/icebreaker/icebreaker.pcf) | Les affectations CLK 35, RX 6 et TX 9 sont conservées. Les autres broches et l’option `-nowarn` ont été retirées. [Avis ISC](board/icebreaker.pcf.license) fourni à côté du fichier. |
| `implementation/synthese-12MHz.json` et `synthese-24MHz.json` | [Yosys](https://github.com/YosysHQ/yosys/blob/main/COPYING) via YoWASP. Fichiers de bibliothèque `ice40/cells_sim.v`, `ice40/abc9_model.v` et `abc9_model.v` | Les déclarations de bibliothèque conservent la licence ISC. Le contenu original de conception relève de CERN-OHL-P-2.0. Conserver les deux mentions. |
| Implantation, journaux, fichiers ASC et binaires pour FPGA | [nextpnr](https://github.com/YosysHQ/nextpnr/blob/main/COPYING) et [IceStorm](https://github.com/YosysHQ/icestorm/blob/main/COPYING) | Les fichiers générés décrivent le circuit DELTA8. Les exécutables de ces outils ne sont pas joints. Leurs avis figurent dans NOTICE par souci de traçabilité. |
| Dossier PDF | Sous-ensembles de [Space Grotesk](https://github.com/floriankarsten/space-grotesk), [IBM Plex Sans](https://github.com/IBM/plex) et [DejaVu Sans Mono](https://github.com/dejavu-fonts/dejavu-fonts/blob/master/LICENSE) | Les deux premières familles utilisent la SIL OFL 1.1. DejaVu reprend la licence Bitstream Vera, avec les modifications DejaVu dans le domaine public. Voir les textes joints et les crédits dans NOTICE. |
| Modèles GLB, USDZ et rendu PNG | Géométrie générée pour DELTA8, lettrage d’après Space Grotesk et [DM Mono](https://github.com/googlefonts/dm-mono) | Les contours ont été utilisés pour le marquage. La [FAQ officielle OFL](https://openfontlicense.org/ofl-faq/) explique cette utilisation. Aucun fichier de police autonome ni modèle externe n’est fourni. |

## Ressources que les tests utilisent séparément

- Les dépendances sont référencées par version dans [requirements.txt](requirements.txt). Les outils de simulation et de synthèse, les paquets Python, leurs exécutables et leurs distributions sources s’installent séparément. Si une future version les embarque, vérifier les licences de ces distributions.
- Le test Digits appelle [scikit-learn](https://scikit-learn.org/stable/modules/generated/sklearn.datasets.load_digits.html). Il répartit localement 1 797 images en 1 437 images d’entraînement et 360 images de test. L’archive contient les scripts et les résultats agrégés. Les données et le réseau entraîné ne sont pas inclus.
- Référence du jeu de données — E. Alpaydin et C. Kaynak (1998), [Optical Recognition of Handwritten Digits](https://doi.org/10.24432/C50P49), UCI Machine Learning Repository, [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).

## Périmètre de la revue

Les sources, contraintes, sorties de synthèse, dépendances déclarées, polices et modèles du kit ont été examinés. La conception et sa documentation ont été réalisées avec l’aide de l’IA. L’examen porte sur les éléments identifiables de cette distribution. Il ne garantit ni l’originalité de chaque ligne ni l’absence de droits de tiers non repérés. Il ne couvre pas une recherche de brevets ou de disponibilité de marque.

Le nom DELTA8 sur le boîtier est illustratif. Les références à Lattice, iCEBreaker, Apache et au CERN identifient le matériel, les outils ou leurs licences. Aucun partenariat ni agrément n’est revendiqué.

## Textes de référence

- [Apache Software Foundation, Apache License 2.0](https://www.apache.org/licenses/LICENSE-2.0.txt) — [copie jointe](LICENSES/Apache-2.0.txt).
- [CERN, version 2 permissive](https://cern-ohl.web.cern.ch/) — [texte source](https://ohwr.org/cern_ohl_p_v2.txt) et [copie jointe](LICENSES/CERN-OHL-P-2.0.txt).
- [ISC](LICENSES/ISC.txt), [SIL OFL 1.1](LICENSES/OFL-1.1.txt) et [Bitstream Vera](LICENSES/Bitstream-Vera.txt) — voir aussi [les attributions](NOTICE).
