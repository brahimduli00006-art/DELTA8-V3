#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 DELTA8 contributors
# SPDX-License-Identifier: Apache-2.0
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     https://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

"""Reconnaissance de chiffres avec les deux couches denses sur le RTL simulé.

Exécuter depuis la racine du projet avec python tests/digits_batch2.py.
Utiliser --sim pour spécifier le chemin du simulateur batch2 compilé avec stream_batch2.cpp.
Les images 8 × 8 de sklearn.datasets.load_digits sont fournies avec scikit-learn.
"""

import argparse
import subprocess
import re

import numpy as np
from sklearn.datasets import load_digits
from sklearn.model_selection import train_test_split
from sklearn.neural_network import MLPClassifier
from threadpoolctl import threadpool_limits


def quantifier(w):
    """Une échelle par sortie, poids symétriques dans [-7, 7] au format INT4."""
    echelle = np.maximum(np.abs(w).max(axis=0), 1e-12) / 7
    return np.rint(w / echelle).clip(-7, 7).astype(np.int32), echelle


def dense(x, w, nom, sim):
    """Produit x @ w. Les lignes de x suivent l'ordre du jeu de test, sans tri."""
    n, k = x.shape
    m = w.shape[1]
    assert k == w.shape[0] and k % 4 == 0
    assert x.min() >= -128 and x.max() <= 127 and w.min() >= -8 and w.max() <= 7
    # Compléter la dernière tuile par des lignes de poids nuls.
    wp = np.pad(w, ((0, 0), (0, (-m) % 8)))
    y = np.zeros((n, wp.shape[1]), dtype=np.int32)
    requetes, tuiles = [], []
    for j in range(0, wp.shape[1], 8):
        for i in range(0, k, 4):
            poids = wp[i:i + 4, j:j + 8].T
            entrees = x[:, i:i + 4]
            tuiles.append((j, poids, entrees))
            requetes.append("W " + " ".join(map(str, poids.ravel())))
            requetes.extend("X " + " ".join(map(str, v)) for v in entrees)

    # Chaque matrice W est suivie des 360 vecteurs X à pousser dans batch2.
    # Le banc décompte les quatre phases de chaque lot, hors remise à zéro.
    proc = subprocess.run([sim, "--stream"], input="\n".join(requetes) + "\n",
                          text=True, capture_output=True, check=False)
    if proc.returncode:
        raise RuntimeError(proc.stderr)
    blocs = np.array([r.split() for r in proc.stdout.splitlines()], dtype=np.int32)
    np.testing.assert_equal(blocs.shape, (len(tuiles) * n, 10))
    rep = blocs.reshape(-1, n, 10)
    for (j, poids, entrees), reponses in zip(tuiles, rep):
        np.testing.assert_array_equal(reponses[:, :8], entrees @ poids.T)
        y[:, j:j + 8] += reponses[:, :8]
    np.testing.assert_array_equal(y[:, :m], x @ w)
    match = re.search(r"BATCH2 W=(\d+) PUSH=(\d+) RUN=(\d+) READ=(\d+) TOTAL=(\d+)", proc.stderr)
    if not match:
        raise ValueError("Le compteur de cycles manque dans la réponse du banc.")
    charges, ecritures, calcul, lectures, total = map(int, match.groups())
    nb = n * len(tuiles)
    np.testing.assert_equal((charges, ecritures, lectures), (len(tuiles), nb, nb))
    np.testing.assert_equal(total, charges + ecritures + calcul + lectures)
    np.testing.assert_array_equal(rep[:, :, 8], np.repeat(np.arange(1, charges+1)[:, None], n, axis=1))
    par_lot = rep[:, 0, 9]
    np.testing.assert_array_equal(rep[:, :, 9], np.repeat(par_lot[:, None], n, axis=1))
    np.testing.assert_equal(par_lot.sum(), calcul)
    lo, hi = int(par_lot.min()), int(par_lot.max())
    duree = str(lo) if lo == hi else f"{lo} à {hi}"
    # Recompter la V2 sur les entrées effectivement présentes. À chaque
    # changement de matrice, le premier vecteur doit être traité en direct.
    v2 = charges
    for _, _, entrees in tuiles:
        non_nul = np.count_nonzero(entrees, axis=1)
        modifie = np.count_nonzero(np.diff(entrees, axis=0), axis=1)
        colonnes = non_nul.copy()
        colonnes[1:] = np.minimum(non_nul[1:], modifie)
        v2 += n + int(np.maximum(1, colonnes).sum())  # acceptation + calcul
    print(f"{nom} | {charges} lots × {n} images | run à done inclus {duree} cycles par lot "
          f"| {calcul} cycles de calcul | {charges + calcul} avec les poids")
    return y[:, :m], np.array([charges, ecritures, calcul, lectures, total, v2], dtype=np.int64)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sim", default="build/sim_digits_batch2", help="Chemin de l’exécutable de simulation")
    args = parser.parse_args()
    x, y = load_digits(return_X_y=True)
    train, test, cible_train, cible_test = train_test_split(
        x.astype(np.int32), y, test_size=0.2, random_state=42, stratify=y)
    print(f"Digits 8 × 8, {len(train)} images pour l’entraînement, {len(test)} pour le test.")
    modele = MLPClassifier(hidden_layer_sizes=(16,), activation="relu",
                           solver="lbfgs", max_iter=1000, random_state=42)
    # Les intensités entières d'origine sont dans [0, 16].
    modele.fit(train / 16, cible_train)
    ref = modele.predict(test / 16)
    w1, s1 = quantifier(modele.coefs_[0])
    w2, s2 = quantifier(modele.coefs_[1])
    b1, b2 = modele.intercepts_

    # Calibrer l'INT8 caché sur l'entraînement exclusivement, avec les poids INT4.
    h_train = np.maximum((train @ w1) * s1 / 16 + b1, 0)
    sh = max(h_train.max(), 1e-12) / 127
    z1, st1 = dense(test, w1, "Couche 64 → 16", args.sim)
    h = np.maximum(z1 * s1 / 16 + b1, 0)
    hq = np.rint(h / sh).clip(0, 127).astype(np.int32)
    z2, st2 = dense(hq, w2, "Couche 16 → 10", args.sim)
    pred = np.argmax(z2 * s2 * sh + b2, axis=1)

    for nom, classes in [("Flottant sur CPU", ref), ("Quantifié, RTL + CPU", pred)]:
        correct = int((classes == cible_test).sum())
        print(f"{nom} : {correct}/{len(test)} corrects ({correct / len(test):.2%}).")
    matrices, ecritures, calcul, lectures, total, v2 = st1 + st2
    partiel = matrices + calcul
    print(f"{ecritures} vecteurs, {8*ecritures} résultats INT16 conformes à NumPy.")
    print(f"RTL batch2 | poids {matrices} | écritures de vecteurs {ecritures} "
          f"| run à done inclus {calcul} | lectures de résultats {lectures} | total {total} cycles.")
    print(f"Calcul avec chargement des poids, hors transferts des vecteurs et résultats "
          f"| V2 recomptée {v2} cycles | V3 mesurée en simulation {partiel} cycles.")
    print(f"À fréquence identique, rapport V2/V3 de {v2/partiel:.4f} et "
          f"réduction de {100*(1-partiel/v2):.2f} % des cycles sur ce périmètre.")
    print("Les compteurs excluent toute liaison externe, le cumul des tuiles, les biais, "
          "les échelles, ReLU et argmax.")


if __name__ == "__main__":
    with threadpool_limits(limits=1):
        main()
