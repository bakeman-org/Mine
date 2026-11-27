// SPDX-License-Identifier: MIT -- owned CPU format/rate conversion using pinned LGPL swresample.
extern "C" {
#include <libswresample/swresample.h>
#include <libavutil/channel_layout.h>
#include <libavutil/rational.h>
}
#include <cmath>
#include <cstdlib>
#include <climits>
#include <cstdint>
extern "C" int mine_sa_resample(const float *input,uint32_t frames,double rate,float **output,uint32_t *count){
 if(!input||!frames||!output||!count||!std::isfinite(rate)||rate<1||rate>384000)return 1;
 *output=nullptr;*count=0;AVRational ratio=av_d2q(16000.0/rate,INT_MAX);if(ratio.num<=0||ratio.den<=0)return 1;
 AVChannelLayout mono=AV_CHANNEL_LAYOUT_MONO;SwrContext *ctx=nullptr;
 if(swr_alloc_set_opts2(&ctx,&mono,AV_SAMPLE_FMT_FLT,ratio.num,&mono,AV_SAMPLE_FMT_FLT,ratio.den,0,nullptr)<0||swr_init(ctx)<0){swr_free(&ctx);return 2;}
 int capacity=swr_get_out_samples(ctx,int(frames));if(capacity<=0){swr_free(&ctx);return 2;}
 float *data=static_cast<float *>(std::malloc(size_t(capacity)*sizeof(float)));if(!data){swr_free(&ctx);return 3;}
 const uint8_t *source=reinterpret_cast<const uint8_t *>(input);uint8_t *dest=reinterpret_cast<uint8_t *>(data);
 int used=swr_convert(ctx,&dest,capacity,&source,int(frames));
 if(used<0){std::free(data);swr_free(&ctx);return 2;}
 while(used<capacity){dest=reinterpret_cast<uint8_t *>(data+used);int n=swr_convert(ctx,&dest,capacity-used,nullptr,0);if(n<0){std::free(data);swr_free(&ctx);return 2;}if(!n)break;used+=n;}
 swr_free(&ctx);*output=data;*count=used;return 0;
}
extern "C" void mine_sa_free(void *p){std::free(p);}
