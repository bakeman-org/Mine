/* SPDX-License-Identifier: MIT -- common existing Mine normalized/OpenType convention. */
#pragma once
static inline double mine_font_opentype_weight(double normalized) {
    const double source[]={-.8,-.6,-.4,0,.23,.3,.4,.56,.62,1};
    const double target[]={100,200,300,400,500,600,700,800,900,1000};
    if(normalized<=source[0])return target[0];
    for(unsigned i=1;i<10;i++)if(normalized<=source[i])
        return target[i-1]+(target[i]-target[i-1])*(normalized-source[i-1])/(source[i]-source[i-1]);
    return target[9];
}
