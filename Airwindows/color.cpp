#include "DeEss.h"
#include "Pressure5.h"
#include "ToTape6.h"
#include <cstdio>
#include <cstdlib>
#include <algorithm>
#include <cmath>

int main(int argc, char **argv) {
    if (argc != 6) return 2;
    FILE *in = std::fopen(argv[1], "rb");
    FILE *out = std::fopen(argv[2], "wb");
    if (!in || !out) return 3;
    float strength[3];
    for (int i = 0; i < 3; ++i) {
        strength[i] = std::strtof(argv[i+3], nullptr);
        if (!std::isfinite(strength[i]) || strength[i] < 0 || strength[i] > 1) return 2;
    }
    AirwinConsolidatedBase::defaultSampleRate = 48000;
    airwinconsolidated::DeEss::DeEss ess(0);
    airwinconsolidated::Pressure5::Pressure5 comp(0);
    airwinconsolidated::ToTape6::ToTape6 tape(0);
    ess.setParameter(0, .47f); ess.setParameter(1, .12f); ess.setParameter(2, .55f);
    comp.setParameter(0, .23f); comp.setParameter(1, .35f);
    // Keep time modulation off for a vocal take that must also align to the camera.
    tape.setParameter(1, .38f); tape.setParameter(2, .28f); tape.setParameter(3, 0.f);
    AirwinConsolidatedBase* chain[] = {&ess,&comp,&tape};
    constexpr int block = 1024;
    float mono[block], left[block], right[block], wetL[block], wetR[block];
    float *from[] = {left,right}, *to[] = {wetL,wetR};
    for (;;) {
        const size_t n = std::fread(mono,sizeof(float),block,in);
        if (!n) break;
        std::copy_n(mono,n,left); std::copy_n(mono,n,right);
        for (int k=0; k<3; ++k) {
            if (strength[k] <= 0) continue;
            chain[k]->processReplacing(from,to,static_cast<int>(n));
            for (size_t i=0; i<n; ++i) {
                left[i] += strength[k]*(wetL[i]-left[i]);
                right[i] += strength[k]*(wetR[i]-right[i]);
            }
        }
        for (size_t i=0;i<n;++i) {
            mono[i]=(left[i]+right[i])*.5f;
            if (!std::isfinite(mono[i])) return 5;
        }
        if (std::fwrite(mono,sizeof(float),n,out) != n) return 4;
    }
    int error=std::ferror(in);
    std::fclose(in);
    return (std::fclose(out) || error) ? 4 : 0;
}
