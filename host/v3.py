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

"""DELTA8 V3 · pilote UART et test de conformité.

Sans --port, le protocole est testé contre un modèle Python en mémoire.
Avec --port, utiliser une carte V3 déjà programmée et son interface UART B.
Les commandes remplacent les poids et les entrées volatils. --cache efface
aussi l'index du magasin de matrices et laisse actifs la seconde matrice
de test et son lot de 3 vecteurs. Aucune écriture en mémoire flash.

Exemples depuis la racine du projet
    python host/v3.py
    python host/v3.py --size 512 --cache
    python host/v3.py --port PORT_SERIE --cache
    python host/v3.py --json entree.json --show

Le fichier JSON contient deux clés. "weights" est une liste de 8 lignes
de 4 entiers entre -8 et +7. "vectors" est une liste de 1 à 512 lignes de
4 entiers entre -128 et +127. --show imprime tous les résultats vérifiés.

Protocole binaire, 1 000 000 bauds (2 000 000 avec --fast), 8N1, sans contrôle de flux. Toujours
attendre la réponse entière avant d'envoyer la commande suivante. Entiers
signés en complément à deux, mots de 16 bits en petit-boutiste.
  W + 16 octets      charge les poids, dans l'ordre des lignes. Deux poids
                     par octet, celui d'indice pair dans les 4 bits faibles.
  B ou C + N + 4N    N est codé sur 2 octets, puis viennent N vecteurs INT8.
  R ou K             recalcule le dernier lot avec les poids actifs.
  P + 16 octets      active max(0, score + biais) pour chaque ligne.
                     8 entiers INT16 de −2048 à 2047. Seuls les 12 bits
                     de poids faible sont interprétés (complément à deux).
  0x60+q + N + 4N    même lot que B, réponse D3 puis N × 8 valeurs INT8.
  0x30+q             réutilise les entrées, même format INT8. Pour q de 0 à 7,
                     plancher du score divisé par 2**q puis saturation INT8.
  Z                  remet à zéro le biais et désactive ReLU.
  F                  remet le compteur des matrices mémorisées à zéro.
  S + 16 octets      ajoute et active une matrice, même codage que W.
  H + index          active une matrice mémorisée, index sur 2 octets.
Réponses attendues, en hexadécimal
  W, P, Z, F, S, H   06 (acquittement). Indices du magasin de 0 à 8511.
  B, R               A3 puis N × 8 sorties INT16 en ordre croissant.
  C, K               C3 puis N indices sur un octet, de 0 à 7.
                     À égalité, le plus petit indice est retenu.
  15                 commande refusée. Recharger W et le lot si nécessaire.
Aucune somme de contrôle sur le fil. Ce script compare chaque réponse à
son propre calcul. Les indices seuls ne permettent pas de vérifier les scores.
"""
import argparse
import json
import struct
import time
from contextlib import nullcontext

W = [[1, 2, 3, 4], [-8, 7, -6, 5], [7, -8, 0, 0], [0, 0, 1, -1],
     [3, 0, 1, 2], [-7, -7, -7, -7], [4, -3, 2, -1], [0, 0, 0, 0]]
SAMPLES = [[12, 7, 24, 9], [12, 7, 25, 9], [0, 0, 0, 0],
           [-128, 127, -128, 127], [127, -128, 127, -128]]
ACK, NAK, SCORES, INDICES = 0x06, 0x15, 0xA3, 0xC3
CAPACITY = 8512


def validate(rows, count_min, count_max, lo, hi, name):
    if not isinstance(rows, (list, tuple)) or not count_min <= len(rows) <= count_max:
        raise ValueError(f"{name} doit contenir de {count_min} à {count_max} lignes.")
    for i, row in enumerate(rows):
        if (not isinstance(row, (list, tuple)) or len(row) != 4 or
                any(type(v) is not int or not lo <= v <= hi for v in row)):
            raise ValueError(f"{name}, ligne {i + 1} : 4 entiers de {lo} à {hi} requis.")


def pack_weights(w):
    validate(w, 8, 8, -8, 7, "weights")
    return bytes((a & 15) | ((b & 15) << 4)
                 for row in w for a, b in zip(row[::2], row[1::2]))


def pack_vectors(xs):
    validate(xs, 1, 512, -128, 127, "vectors")
    return struct.pack("<H", len(xs)) + b"".join(struct.pack("<4b", *x) for x in xs)


def evaluate(w, xs):
    return [tuple(sum(a * b for a, b in zip(row, x)) for row in w) for x in xs]


def classes(scores):
    return [row.index(max(row)) for row in scores]


class Model:
    """Décodage des octets envoyés et production des réponses hors ligne."""
    def __init__(self):
        self.w, self.xs, self.bank = None, None, []
        self.bias = None

    def respond(self, packet):
        cmd, data = packet[:1], packet[1:]
        if cmd in (b"W", b"S") and len(data) == 16:
            if cmd == b"S" and len(self.bank) >= CAPACITY:
                return bytes([NAK])
            vals = [(v ^ 8) - 8 for byte in data for v in (byte & 15, byte >> 4)]
            self.w = [vals[i:i + 4] for i in range(0, 32, 4)]
            if cmd == b"S":
                self.bank.append(self.w)
        elif cmd == b"P" and len(data) == 16:
            self.bias = tuple(((b & 4095) ^ 2048)-2048 for b in struct.unpack("<8H", data))
        elif cmd == b"Z" and not data:
            self.bias = None
        elif cmd == b"F" and not data:
            self.bank.clear()
        elif cmd == b"H" and len(data) == 2:
            i = int.from_bytes(data, "little")
            if i >= len(self.bank):
                return bytes([NAK])
            self.w = self.bank[i]
        elif cmd in (b"B", b"C", b"R", b"K") or cmd[0] >> 3 in (6,12):
            if cmd in (b"B", b"C") or cmd[0] >> 3 == 12:
                n = int.from_bytes(data[:2], "little")
                if not 1 <= n <= 512 or len(data) != 2 + n * 4:
                    return bytes([NAK])
                self.xs = list(struct.iter_unpack("<4b", data[2:]))
            elif data:
                return bytes([NAK])
            if self.w is None or not self.xs:
                return bytes([NAK])
            values = [tuple(r[0]*a + r[1]*b + r[2]*c + r[3]*d for r in self.w)
                      for a, b, c, d in self.xs]
            if self.bias is not None:
                values = [tuple(max(0,a+b) for a,b in zip(row,self.bias)) for row in values]
            if cmd[0] >> 3 in (6,12):
                quant = [max(-128,min(127,z >> (cmd[0] & 7))) for v in values for z in v]
                return bytes([0xD3])+struct.pack(f"<{len(quant)}b", *quant)
            if cmd in (b"C", b"K"):
                return bytes([INDICES]) + bytes(max(range(8), key=v.__getitem__) for v in values)
            return bytes([SCORES]) + b"".join(struct.pack("<8h", *v) for v in values)
        else:
            return bytes([NAK])
        return bytes([ACK])


class Delta8:
    """Pilote synchrone. Passer un port pyserial ouvert ou None pour tester."""
    def __init__(self, port=None):
        self.port = port
        self.model = Model() if port is None else None
        self.n = self.stored = 0
        self.has_weights = False
        self.known_bank = port is None

    def exchange(self, packet, header=ACK, size=0):
        cmd = packet[:1].decode("ascii")
        if self.port is None:
            reply = self.model.respond(packet)
        else:
            if self.port.write(packet) != len(packet):
                raise RuntimeError(f"{cmd} : envoi incomplet.")
            reply = self.port.read(1)
            if reply == bytes([header]) and size:
                reply += self.port.read(size)
        if not reply:
            raise RuntimeError(f"{cmd} : aucune réponse. Vérifier le port et le binaire V3.")
        if reply[0] == NAK:
            raise RuntimeError(f"{cmd} : commande refusée (0x15). Vérifier la version et l’état.")
        if reply[0] != header or len(reply) != size + 1:
            raise RuntimeError(f"{cmd} : en-tête 0x{reply[0]:02X}, {len(reply)} octets reçus, "
                               f"attendu 0x{header:02X} et {size + 1} octets au total.")
        return reply[1:]

    def weights(self, w):
        self.exchange(b"W" + pack_weights(w))
        self.has_weights = True

    def activation(self, bias=None):
        """Avec 8 biais, activer ReLU. Sans argument, revenir aux sorties brutes."""
        if bias is None:
            self.exchange(b"Z")
        else:
            if len(bias)!=8 or any(type(b) is not int or b < -2048 or b > 2047 for b in bias):
                raise ValueError("Huit biais signés de −2048 à 2047 requis.")
            self.exchange(b"P"+struct.pack("<8h", *bias))

    def clear(self):
        self.exchange(b"F")
        self.stored = 0
        self.known_bank = True

    def store(self, w):
        if not self.known_bank:
            raise ValueError("Appeler clear() pour initialiser le magasin de la carte.")
        if self.stored >= CAPACITY:
            raise ValueError("Magasin plein.")
        self.exchange(b"S" + pack_weights(w))
        self.has_weights = True
        self.stored += 1
        return self.stored - 1

    def select(self, index):
        if type(index) is not int or not 0 <= index < self.stored:
            raise ValueError("Indice de matrice non chargé par ce pilote.")
        self.exchange(b"H" + struct.pack("<H", index))

    def quantize(self, xs=None, q=0):
        """Renvoie les 8 scores décalés de q bits puis limités à l’intervalle INT8."""
        if not self.has_weights or (xs is None and self.n==0):
            raise ValueError("Charger les poids et un lot.")
        if type(q) is not int or not 0<=q<=7:
            raise ValueError("Décalage entier de 0 à 7 requis.")
        if xs is None:
            packet=bytes([0x30+q])
            n=self.n
        else:
            packet=bytes([0x60+q])+pack_vectors(xs)
            n=len(xs)
        self.n=0
        out=list(struct.iter_unpack("<8b", self.exchange(packet,0xD3,8*n)))
        self.n=n
        return out

    def compute(self, xs=None, indices=False):
        """xs=None réutilise le dernier lot. Retourne scores ou indices."""
        if not self.has_weights:
            raise ValueError("Charger les poids avant tout calcul.")
        if xs is None:
            if not self.n:
                raise ValueError("Transmettre un premier lot avant de le réutiliser.")
            packet = b"K" if indices else b"R"
            n = self.n
        else:
            packet = (b"C" if indices else b"B") + pack_vectors(xs)
            n = len(xs)
        self.n = 0
        if indices:
            out = list(self.exchange(packet, INDICES, n))
            if any(i > 7 for i in out):
                raise RuntimeError("Indice de sortie impossible.")
        else:
            out = list(struct.iter_unpack("<8h", self.exchange(packet, SCORES, 16 * n)))
        self.n = n
        return out


def check(label, got, expected):
    if len(got) != len(expected):
        raise RuntimeError(f"{label} : nombre de réponses incorrect.")
    for i, (a, b) in enumerate(zip(got, expected)):
        if a != b:
            raise RuntimeError(f"{label}, vecteur {i} : reçu {a}, attendu {b}.")
    print(f"{label} · {len(expected)} vecteur(s) conformes")


def test(device, w, xs, cache, show):
    scores = evaluate(w, xs)
    winners = classes(scores)
    device.activation()
    device.weights(w)
    check("W puis B", device.compute(xs), scores)
    check("R", device.compute(), scores)
    check("C", device.compute(xs, indices=True), winners)
    check("K", device.compute(indices=True), winners)
    bias = (-2048, 2047, 1, -1, 0, 250, -255, 64)
    device.activation(bias)
    relu = [tuple(max(a+b,0) for a,b in zip(row,bias)) for row in scores]
    check("P puis R", device.compute(), relu)
    check("P puis K", device.compute(indices=True), classes(relu))
    device.activation()
    check("Z puis R", device.compute(), scores)
    for q in (0,3,7):
        expected = [tuple(max(-128,min(127,x >> q)) for x in row) for row in scores]
        check(f"INT8 q={q}",device.quantize(xs if not q else None,q),expected)
    if cache:
        # Un jeu non nul fixe garantit une différence même si l'utilisateur
        # a fourni des vecteurs tous nuls ou une matrice uniforme.
        a = [[-8, -8, -8, -8] for _ in range(8)]
        b = [[i-4, 0, 0, 0] for i in range(8)]
        probe = [[1, 1, 1, 1], [-128, -128, -128, -128], [0, 0, 0, 0]]
        device.clear()
        i = device.store(a)
        check("F puis S[0] et B", device.compute(probe), evaluate(a, probe))
        j = device.store(b)
        check("S[1] puis R", device.compute(), evaluate(b, probe))
        device.select(i)
        check("H[0] puis R", device.compute(), evaluate(a, probe))
        device.select(j)
        check("H[1] puis K", device.compute(indices=True), classes(evaluate(b, probe)))
        print("Magasin testé sur deux emplacements.")
    if show:
        print(json.dumps({"scores": scores, "indices": winners}, ensure_ascii=False))


def main():
    p = argparse.ArgumentParser(description="DELTA8 V3 · contrôle hors ligne ou UART 1 Mbaud.")
    p.add_argument("--fast",action="store_true",help="Variante PLL à 24 MHz, liaison 2 Mbauds")
    p.add_argument("--port", help="Port série B de la carte V3 déjà programmée")
    p.add_argument("--cache", action="store_true", help="Tester F, S et H. Efface l’index volatil.")
    p.add_argument("--show", action="store_true", help="Afficher les scores et les indices")
    g = p.add_mutually_exclusive_group()
    g.add_argument("--json", metavar="FICHIER", help="Objet JSON avec weights et vectors")
    g.add_argument("--size", type=int, metavar="N", help="Taille du lot de démonstration, 1 à 512")
    args = p.parse_args()
    try:
        if args.json:
            with open(args.json, encoding="utf-8") as f:
                data = json.load(f)
            if not isinstance(data, dict) or not {"weights", "vectors"} <= data.keys():
                raise ValueError("Fichier JSON attendu avec weights et vectors.")
            w, xs = data["weights"], data["vectors"]
        else:
            n = args.size if args.size is not None else len(SAMPLES)
            if not 1 <= n <= 512:
                raise ValueError("La taille du lot doit être comprise entre 1 et 512.")
            w = W
            xs = [SAMPLES[i] if i < len(SAMPLES) else
                  [((i*(11 + 2*j) + i//256 + 31*j) % 256) - 128 for j in range(4)]
                  for i in range(n)]
        pack_vectors(xs)
        pack_weights(w)
        if args.port:
            import serial
            connection = serial.Serial(args.port, 2_000_000 if args.fast else 1_000_000, timeout=5, write_timeout=5)
        else:
            connection = nullcontext()
        with connection as port:
            if port is not None:
                time.sleep(0.2)
                port.reset_input_buffer()
            test(Delta8(port), w, xs, args.cache, args.show)
        print("UART V3 · réponses conformes" if args.port else
              "HORS LIGNE · modèle Python conforme, aucun test matériel")
    except (ImportError, OSError, RuntimeError, ValueError) as e:
        p.error(str(e))


if __name__ == "__main__":
    main()
