// SPDX-FileCopyrightText: 2026 DELTA8 contributors
// SPDX-License-Identifier: Apache-2.0
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     https://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

// DELTA8 V3. Test sur les seules broches CLK, RX et TX de top.
// Par défaut, test court pour la simulation des cellules après synthèse.
// --full ajoute les grandes tailles de lot et un délai de réception dépassé.
// Avec -CFLAGS -DCACHE, --store remplit et vérifie les limites des 14 banques.
// Avec -CFLAGS "-DCACHE -DPOST", P, ReLU et Z sont inclus en mode rapide.
#include "Vtop.h"
#include "verilated.h"
#include <algorithm>
#include <array>
#include <deque>
#include <iostream>
#include <random>
#include <stdexcept>
#include <string>
#include <vector>

using X = std::array<int, 4>;
using W = std::array<X, 8>;
using Batch = std::vector<X>;
using std::to_string;
static void check(bool ok, const std::string &why) {
    if (!ok) throw std::runtime_error(why);
}

struct Board {
    Vtop dut;
    static constexpr int bit_time = 12; // 12 MHz et 1 Mbaud, 8N1
    std::deque<int> bytes;
    int phase = -1, timer = 0, byte = 0;
    int batches = 0, scores = 0, classes = 0, naks = 0;
#ifdef POST
    std::array<int, 8> offsets{};
    bool relu = false;
#endif
    Board() { run(1, 64); }
    ~Board() { dut.final(); }

    void run(int rx, int clocks) {
        dut.RX = rx;
        for (int i = 0; i < clocks; ++i) {
            dut.CLK = 0; dut.eval();
            dut.CLK = 1; dut.eval();
            // Écouter TX aussi pendant l'envoi du dernier octet sur RX.
            if (phase == -1) {
                if (!dut.TX) { phase = 0; timer = bit_time*3/2; byte = 0; }
            } else if (--timer == 0) {
                if (phase == 8) {
                    check(dut.TX, "Bit d'arrêt TX invalide");
                    bytes.push_back(byte);
                    phase = -1;
                } else {
                    byte |= int(dut.TX) << phase++;
                    timer = bit_time;
                }
            }
        }
    }
    void send(int b, bool stop = true) {
        run(0, bit_time);
        for (int i = 0; i < 8; ++i) run((b >> i) & 1, bit_time);
        run(stop, bit_time);
    }
    int receive() {
        for (int i = 0; i < 1200 && bytes.empty(); ++i) run(1, 1);
        check(!bytes.empty(), "Délai de réponse dépassé");
        const int b = bytes.front(); bytes.pop_front(); return b;
    }
    void expect(int expected, const std::string &what) {
        const int got = receive();
        if (got != expected)
            throw std::runtime_error(what + ", reçu " + to_string(got) +
                                     ", attendu " + to_string(expected));
    }
    void idle() {
        run(1, 145);
        check(bytes.empty() && phase == -1, "Octet UART supplémentaire");
    }
    void reject(std::initializer_list<int> command) {
        for (int b : command) send(b);
        expect(0x15, "NAK attendu");
        idle(); ++naks;
    }
    void matrix(const W &w) {
        for (const X &row : w)
            for (int k = 0; k < 4; k += 2)
                send((row[k] & 15) | ((row[k+1] & 15) << 4));
    }
    void write(const W &w) {
        send('W'); matrix(w);
        expect(6, "Acquittement des poids");
        idle();
    }
#ifdef POST
    void post(const std::array<int, 8> &values) {
        send('P');
        for (int b : values) {
            check(b >= -2048 && b <= 2047, "Biais hors de l'intervalle INT12");
            const unsigned word = unsigned(b) & 65535u;
            send(word & 255); send(word >> 8);
        }
        expect(6, "Activation biais et ReLU"); idle();
        offsets = values;
        relu = true;
    }
    void raw() {
        send('Z'); expect(6, "Retour aux scores bruts"); idle();
        offsets.fill(0);
        relu = false;
    }
#endif
#ifdef CACHE
    void clear_store() {
        send('F'); expect(6, "Remise à zéro du magasin"); idle();
    }
    void save(const W &w, bool overflow = false) {
        send('S'); matrix(w);
        expect(overflow ? 0x15 : 6, "Ajout au magasin");
        if (overflow) ++naks;
        idle();
    }
    void select_slot(int index) {
        send('H'); send(index & 255); send(index >> 8);
        expect(6, "Sélection de la matrice " + to_string(index)); idle();
    }
#endif
    void response(const W &w, const Batch &xs, bool compact) {
        expect(compact ? 0xc3 : 0xa3, "En-tête du lot");
        for (size_t i = 0; i < xs.size(); ++i) {
            std::array<int, 8> y{};
            for (int r = 0; r < 8; ++r)
                for (int j = 0; j < 4; ++j) y[r] += w[r][j] * xs[i][j];
#ifdef POST
            if (relu)
                for (int r = 0; r < 8; ++r) y[r] = std::max(0,y[r]+offsets[r]);
#endif
            if (compact) {
                // max_element retient la première occurrence, y compris si tous
                // les résultats sont négatifs ou nuls.
                int winner = int(std::max_element(y.begin(), y.end())-y.begin());
                expect(winner, "Classe du vecteur " + to_string(i));
                ++classes;
            } else {
                for (int r = 0; r < 8; ++r) {
                    const int lo = receive();
                    const int hi = receive();
                    const int value = lo + 256*hi - (hi >= 128 ? 65536 : 0);
                    if (value != y[r])
                        throw std::runtime_error("Vecteur " + to_string(i) +
                            ", ligne " + to_string(r) + ", reçu " + to_string(value) +
                            ", attendu " + to_string(y[r]));
                    ++scores;
                }
            }
        }
        idle(); ++batches;
    }
#ifdef QUANT
    void quant(int k, bool replay, const W &w, const Batch &xs) {
        send((replay?0x30:0x60)+k);
        if(!replay){
            send(xs.size()&255); send(xs.size()>>8);
            for(const X &x:xs) for(int a:x) send(a & 255);
        }
        expect(0xd3,"En-tête INT8");
        for(const X &x:xs) for(int r=0;r<8;++r){
            int sum=0;
            for(int j=0;j<4;++j) sum+=w[r][j]*x[j];
            if(relu) sum=std::max(0,sum+offsets[r]);
            const int q=(sum >= 0 ? sum/(1<<k) : -((-sum+(1<<k)-1)/(1<<k)));
            expect(std::min(127,std::max(-128,q)) & 255,"Quantification INT8");
        }
        idle();
    }
#endif
    void calc(char cmd, const W &w, const Batch &xs) {
        send(cmd);
        if (cmd == 'B' || cmd == 'C') {
            send(int(xs.size()) & 255); send(int(xs.size()) >> 8);
            for (const auto &x : xs) for (int a : x) send(a & 255);
        }
        response(w, xs, cmd == 'C' || cmd == 'K');
    }
};

#ifdef CACHE
// La première ligne code l'indice sur 4 demi-octets. Les autres distinguent
// les erreurs de câblage ou d'adressage dans les mots suivants de la matrice.
static W signature(int index) {
    W w{};
    for (int r = 0; r < 8; ++r) {
        const unsigned n = (unsigned(index)*unsigned(2*r+1) + 7919u*r) & 65535;
        for (int j = 0; j < 4; ++j) {
            int v = int((n >> (4*j)) & 15);
            w[r][j] = v < 8 ? v : v-16;
        }
    }
    return w;
}

static void test_store(Board &b, const W &w, const W &ties, bool fill) {
    // Les quatre vecteurs de base lisent tous les coefficients sans ambiguïté.
    const Batch basis = {{1,0,0,0},{0,1,0,0},{0,0,1,0},{0,0,0,1}};
    b.clear_store(); b.reject({'H',0,0});
    b.save(w); b.calc('B',w,basis);
    b.save(ties); b.calc('R',ties,basis);
    b.select_slot(0); b.calc('R',w,basis);
    b.reject({'H',2,0}); b.reject({'H',255,255});
    b.calc('K',w,basis);
    b.write(signature(91)); // W ne remplace pas le contenu du magasin.
    b.select_slot(1); b.calc('R',ties,basis);
    b.clear_store(); b.reject({'H',0,0}); b.calc('R',ties,basis);
    b.save(w); b.select_slot(0); b.calc('R',w,basis);

    if (!fill) return;
    b.clear_store();
    for (int i = 0; i < 8512; ++i) b.save(signature(i));
    b.save(signature(8512),true);
    b.reject({'H',8512 & 255,8512 >> 8});
    b.calc('R',signature(8511),basis);
    int checked = 0;
    for (int bank = 0; bank < 14; ++bank) {
        const int start = bank < 4 ? 2048*bank : 8192 + 32*(bank-4);
        const int length = bank < 4 ? 2048 : 32;
        for (int index : {start, start+length/2, start+length-1}) {
            b.select_slot(index);
            b.calc('R',signature(index),basis);
            ++checked;
        }
    }
    b.clear_store(); b.reject({'H',0,0}); b.save(ties);
    b.select_slot(0); b.calc('R',ties,basis);
    std::cout << "Magasin OK | 8512 ajouts | " << checked
              << " relectures ciblées sur 14 banques | saturation et réemploi\n";
}
#endif

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    try {
        bool full = false;
#ifdef CACHE
        bool fill = false;
#endif
        for (int i = 1; i < argc; ++i) {
#ifdef CACHE
            if (std::string(argv[i]) == "--store" || std::string(argv[i]) == "--cache-full") {
                fill = true; continue;
            }
#endif
            check(std::string(argv[i]) == "--full", "Argument inconnu");
            full = true;
        }
        Board b;
        const W w = {{{1,2,3,4}, {-8,7,-6,5}, {7,-8,0,0}, {0,0,1,-1},
                      {3,0,1,2}, {-8,-8,-8,-8}, {4,-3,2,-1}, {7,7,7,7}}};
        const X a = {127,-128,65,-85};
        const X lo = {-128,-128,-128,-128}, hi = {127,127,127,127};
        const Batch odd = {lo, hi, {0,0,0,0}, a, {-2,1,-1,4}};
        b.reject({'?'}); b.reject({'R'}); b.reject({'K'});
        b.reject({'B',1,0}); // Pas de matrice.
        b.write(w); b.reject({'R'}); // Pas d'entrées.
        b.reject({'C',0,0}); b.reject({'B',1,2}); b.reject({'C',255,255});
        b.calc('B',w,{a});
        b.calc('K',w,{a});
        b.calc('C',w,{lo,hi});
        b.calc('R',w,{lo,hi});
        b.calc('B',w,odd);
        b.calc('K',w,odd);

        // Deux maxima ex aequo aux indices 2 et 6 pour une entrée positive.
        // Toutes les sorties de cette entrée sont strictement négatives.
        W ties = {{{-8,0,0,0},{-7,0,0,0},{-1,0,0,0},{-3,0,0,0},
                   {-6,0,0,0},{-5,0,0,0},{-1,0,0,0},{-2,0,0,0}}};
        b.write(ties);
        b.calc('K',ties,odd); // W conserve le lot précédent.
        b.calc('R',ties,odd);
        b.send('W'); b.send(42,false); b.idle(); // Arrêt invalide, pas de commit.
        b.calc('K',ties,odd);

        // Réception interrompue après une entrée. Un chargement explicite
        // des poids réinitialise l'index de remplissage des RAM.
        b.send('B'); b.send(2); b.send(0);
        for (int j=0; j<4; ++j) b.send(j);
        b.send(123,false); b.idle();
        b.reject({'R'}); b.reject({'C',1,0});
        b.write(w); b.calc('C',w,odd);
#ifdef POST
        // Le vecteur lo et la ligne 5 donnent 4096 + 2047 = 6143.
        // Les deux voies doivent conserver les biais d'un lot à l'autre.
        b.post({-2048, -1, 0, 1, 256, 2047, -257, -2047});
        b.calc('R',w,odd);
        b.calc('K',w,odd);
#ifdef QUANT
        b.quant(0,false,w,{hi,lo});b.quant(6,true,w,{hi,lo});
#endif
        b.calc('B',w,{hi,lo});
        b.calc('C',w,odd);
        // Remplacer les huit biais. Le vecteur nul donne huit ex aequo
        // après ReLU, la classe attendue est alors 0.
        b.post({-2048,-2048,-2048,-2048,-2048,-2048,-2048,-2048});
        b.send('P'); b.send(44); b.send(0,false); b.idle();
        b.calc('R',w,odd); // Une trame incomplète ne change pas les biais.
        b.calc('K',w,odd);
        b.raw();
        b.calc('R',w,odd); // Vérifier aussi le retour des scores négatifs.
        b.calc('K',w,odd);
        std::cout << "Post-traitement OK | P et Z | biais INT12, ReLU, scores et classes\n";
#endif

#ifdef QUANT
        for (int k=0;k<8;++k){
            b.quant(k,false,w,{hi,lo,{-3,4,2,1},{0,0,0,0},{-1,-1,-1,-1}});
            b.quant(k,true,w,{hi,lo,{-3,4,2,1},{0,0,0,0},{-1,-1,-1,-1}});
        }
        b.calc('B',w,odd);
        std::cout << "INT8 OK | 18 lots | 672 valeurs | 8 décalages, saturation et rejeu" << std::endl;
#endif
        if (full) {
            b.send('W'); b.send(1); b.run(1,1060000); b.idle();
            b.calc('K',w,odd);
            std::mt19937 rng(908172);
            for (int n : {511,512}) {
                Batch many(n);
                for (X &x : many) for (int &a0 : x) a0 = int(rng() & 255)-128;
                b.calc(n == 511 ? 'C' : 'B',w,many);
                b.calc(n == 511 ? 'R' : 'K',w,many);
            }
        }
#ifdef CACHE
        test_store(b,w,ties,fill);
#endif
        std::cout << "UART V3 OK | " << b.batches << " lots | " << b.scores
                  << " scores INT16 | " << b.classes << " classes | "
                  << b.naks << " NAK | " << (full ? "étendu" : "rapide") << '\n';
        return 0;
    } catch (const std::exception &e) {
        std::cerr << "Échec UART V3 : " << e.what() << '\n';
        return 1;
    }
}
