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

// Test Verilator de batch2 sur les vecteurs transmis par digits_batch2.py.
// W et ses 32 coefficients ouvrent un lot, X et ses 4 entiers ajoutent
// un vecteur. Le prochain W ou la fin du fichier déclenche le lot.
#include "Vbatch2.h"
#include "verilated.h"
#include <array>
#include <cstdint>
#include <iostream>
#include <stdexcept>
#include <string>
#include <vector>

using X=std::array<int,4>;
using W=std::array<int,32>;

static void check(bool v,const std::string& msg) {
    if (!v) throw std::runtime_error(msg);
}

struct Batch {
    Vbatch2 dut;
    std::uint64_t ticks=0, loads=0, writes=0, run_cycles=0, reads=0;
    Batch() {
        dut.relu=0; for(int i=0;i<3;++i) dut.bias[i]=0;
        dut.clk=dut.load_w=dut.push=dut.run=0;
        dut.x=dut.count=dut.rd_index=0;
        for (int i=0;i<4;++i) dut.weights[i]=0;
        dut.rst=1;
        tick();
        dut.rst=0;
        check(!dut.done && !dut.busy,"réinitialisation incorrecte");
        ticks=0; // Hors remise à zéro.
    }
    ~Batch(){ dut.final(); }
    void tick() {
        dut.clk=0; dut.eval();
        dut.clk=1; dut.eval();
        dut.clk=0; dut.eval();
        ++ticks;
    }
    void execute(const W& w,const std::vector<X>& batch) {
        const int n=static_cast<int>(batch.size());
        check(n>=1 && n<=512,"taille de lot hors de 1 à 512");
        check(!dut.busy,"lot précédent non terminé");
        for (int i=0;i<4;++i) dut.weights[i]=0;
        for (int i=0;i<32;++i) {
            check(w[i]>=-8 && w[i]<=7,"poids hors INT4");
            dut.weights[i/8]|=(std::uint32_t(w[i])&15u) << (4*(i%8));
        }
        dut.load_w=1; tick(); ++loads; dut.load_w=0;
        for (int i=0;i<4;++i) dut.weights[i]=0;
        check(!dut.busy && !dut.done,"chargement de poids incorrect");
        dut.push=1;
        for (const auto& x : batch) {
            dut.x=0;
            for (int i=0;i<4;++i) {
                check(x[i]>=-128 && x[i]<=127,"entrée hors INT8");
                dut.x|=(std::uint32_t(x[i])&255u) << (8*i);
            }
            tick(); ++writes;
            check(!dut.busy && !dut.done,"démarrage avant run");
        }
        dut.push=0; dut.x=0;
        const auto before=ticks;
        dut.count=n; dut.run=1;
        tick(); // Inclure le front d'acceptation de run.
        dut.run=0; dut.count=0;
        while (!dut.done) {
            check(dut.busy,"arrêt du moteur sans done");
            check(ticks-before<=4096,"délai du lot dépassé");
            tick();
        }
        check(!dut.busy,"busy actif au retour de done");
        const auto length=ticks-before;
        run_cycles+=length;
        // Une adresse placée avant le front fournit sa donnée après celui-ci.
        for (int k=0;k<n;++k) {
            dut.rd_index=k; tick(); ++reads;
            check(!dut.done && !dut.busy,"signal incorrect pendant la lecture");
            for (int r=0;r<8;++r) {
                int got=(dut.rd_y[r/2]>>(16*(r%2)))&65535u;
                if(got>=32768) got-=65536;
                int want=0;
                for(int j=0;j<4;++j) want+=w[4*r+j]*batch[k][j];
                if(got!=want) throw std::runtime_error("lot "+std::to_string(loads)+
                    " vecteur "+std::to_string(k)+" ligne "+std::to_string(r)+
                    " attendu "+std::to_string(want)+" reçu "+std::to_string(got));
                std::cout<<got<<' ';
            }
            // Numéro du lot et durée commune run à done, en cycles.
            std::cout<<loads<<' '<<length<<'\n';
        }
        check(ticks==loads+writes+run_cycles+reads,"cycle inexpliqué");
    }
};

int main(int argc,char** argv) try {
    Verilated::commandArgs(argc,argv);
    check(argc==1 || (argc==2 && std::string(argv[1])=="--stream"),"option attendue --stream");
    Batch b;
    W w{};
    std::vector<X> entries;
    bool has_w=false;
    char op;
    while (std::cin>>op) {
        if (op=='W') {
            if (has_w) b.execute(w,entries);
            entries.clear();
            for(int& a:w) check(bool(std::cin>>a),"W incomplet");
            has_w=true;
        } else if(op=='X') {
            check(has_w,"X avant W");
            check(entries.size()<512,"lot trop long");
            X x{};
            for(int& a:x) check(bool(std::cin>>a),"X incomplet");
            entries.push_back(x);
        } else throw std::runtime_error("commande inconnue");
    }
    check(has_w,"aucune matrice transmise");
    b.execute(w,entries);
    std::cerr<<"BATCH2 W="<<b.loads<<" PUSH="<<b.writes<<" RUN="<<b.run_cycles
             <<" READ="<<b.reads<<" TOTAL="<<b.ticks<<'\n';
    return 0;
} catch(const std::exception& e) {
    std::cerr<<"ÉCHEC / "<<e.what()<<'\n';
    return 1;
}
