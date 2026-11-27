// SPDX-License-Identifier: MIT
// Include the backend to inspect ownership without exporting test-only host ABI.
#include "../../src/platform/fonts.cpp"
#include <iostream>
#include <stdexcept>
#include <filesystem>
static void check(bool condition,const char *message) {
    if(!condition)throw std::runtime_error(message);
}
static std::vector<mine_glyph> shapeText(uint64_t font,const std::u16string &text) {
    double measured=0,drawn=0;
    auto *units=reinterpret_cast<const uint16_t *>(text.data());
    int n=mine::shape(font,units,text.size(),nullptr,0,&measured);
    check(n>=0,"measure failed");std::vector<mine_glyph> glyphs(n);
    check(mine::shape(font,units,text.size(),glyphs.data(),glyphs.size(),&drawn)==n,"shape count changed");
    check(measured==drawn,"measure/draw width changed");
    double sum=0;for(auto &g:glyphs)sum+=g.xAdvance;
    check(sum==measured,"advance sum differs");return glyphs;
}
static std::vector<uint32_t> pixels(uint64_t font,const std::vector<mine_glyph> &glyphs,int scale) {
    unsigned width=420*scale,height=70*scale;
    std::vector<uint32_t> image(width*height,0xffffffff);
    mine_text_target target{image.data(),width,height,0,0,(int)width,(int)height,
                           5.0*scale,45.0*scale,(double)scale,0,0,(double)scale,0xff000000,nullptr};
    check(!mine::draw(font,glyphs.data(),glyphs.size(),&target),"draw failed");return image;
}
int main(int argc,char **argv) {
    if(argc!=3){std::cerr<<"usage: font-fallback-test NOTO_SANS_TTF NOTO_CJK_TTC\n";return 77;}
    if(!std::filesystem::is_regular_file(argv[1]) || !std::filesystem::is_regular_file(argv[2]))return 77;
    FcConfig *previous=FcConfigReference(FcConfigGetCurrent()),*config=FcConfigCreate();
    try {
        check(config && FcConfigAppFontAddFile(config,(const FcChar8 *)argv[1]) &&
              FcConfigSetCurrent(config),"private Fontconfig fixture failed");
        // Registering a font must also update an existing face which has
        // already cached a missing-glyph result, as happens in font panels.
        mine_font_info registrationInfo{};
        uint64_t existing=mine::openFont("Noto Sans",20,0,0,&registrationInfo);
        check(existing,"registration base font missing");
        auto absent=shapeText(existing,u"桌");
        check(absent.size()==1 && !absent[0].glyph,"private config unexpectedly contains CJK");
        check(mine::dataRegisterFile(argv[2])==MINE_FONT_REGISTER_OK,"CJK registration failed");
        auto registered=shapeText(existing,u"桌");
        check(registered.size()==1 && registered[0].glyph && registered[0].font_slot,
              "existing face kept a missing glyph after font registration");
        check(mine::dataUnregisterFile(argv[2])==MINE_FONT_REGISTER_IN_USE,
              "live fallback font could be unregistered");
        mine::closeFont(existing);
        check(mine::dataUnregisterFile(argv[2])==MINE_FONT_REGISTER_OK,"unused font could not be unregistered");
        check(FcConfigAppFontAddFile(config,(const FcChar8 *)argv[2]),"private CJK fixture failed");
        mine_font_info info{};uint64_t font=mine::openFont("Noto Sans",20,0,0,&info);
        check(font,"base font missing");
        auto plain=shapeText(font,u"office A\u0301");
        hb_buffer_t *buffer=hb_buffer_create();std::u16string latin=u"office A\u0301";
        hb_buffer_add_utf16(buffer,(const uint16_t *)latin.data(),latin.size(),0,latin.size());
        hb_buffer_guess_segment_properties(buffer);hb_shape(mine::faces.at(font)->primary->shaper,buffer,nullptr,0);
        unsigned count=0;auto *reference=hb_buffer_get_glyph_infos(buffer,&count);auto *positions=hb_buffer_get_glyph_positions(buffer,&count);
        check(count==plain.size() && count<latin.size(),"Latin ligature/combining glyph count changed");
        for(unsigned i=0;i<count;i++) {
            auto &g=plain[i];auto &p=positions[i];
            check(g.glyph==reference[i].codepoint && g.cluster==reference[i].cluster && !g.font_slot &&
                  g.xOffset==p.x_offset/64.0 && g.yOffset==p.y_offset/64.0 &&
                  g.xAdvance==p.x_advance/64.0 && g.yAdvance==p.y_advance/64.0,"unmissing shape changed");
        }
        hb_buffer_destroy(buffer);
        auto mixed=shapeText(font,u"office 桌面 z");unsigned fallback=0;uint32_t fallbackSlot=0;
        for(auto &g:mixed) {
            check(g.glyph,"mixed text contains notdef");
            if(g.cluster==7 || g.cluster==8){check(g.font_slot,"CJK glyph has base ownership");fallback++;fallbackSlot=g.font_slot;}
            else check(!g.font_slot,"Latin font unexpectedly replaced");
        }
        check(fallback==2,"CJK cluster offsets changed");
        // This backend keeps HarfBuzz's run direction; fallback may not reverse
        // or renumber its visual clusters. Full paragraph bidi is separate.
        auto rtl=shapeText(font,u"\u05d0\u05d1桌面");
        check(rtl.size()==4,"RTL cluster count changed");
        for(size_t i=0;i<rtl.size();i++) {
            check(rtl[i].cluster==3-i,"RTL visual cluster order changed");
            if(rtl[i].cluster>=2)check(rtl[i].glyph && rtl[i].font_slot,"RTL fallback lost face ownership");
        }
        auto &base=*mine::faces.at(font);size_t cached=base.fallback.size(),matched=base.clusterFonts.size();
        for(int i=0;i<20;i++)check(shapeText(font,u"office 桌面 z").size()==mixed.size(),"repeat shape changed");
        check(base.fallback.size()==cached && base.clusterFonts.size()==matched,"fallback cache grew on repeat");
        auto accented=shapeText(font,u"e\u0301 桌\u0301");
        for(auto &g:accented)check(g.cluster!=1 && g.cluster!=4,"combining cluster split");
        uint32_t scalar=0x20000;
        for(;scalar<0x30000;scalar++)if(FT_Get_Char_Index(base.slot(fallbackSlot)->raster,scalar))break;
        check(scalar<0x30000,"fixture lacks non-BMP CJK");
        std::u16string surrogate=u"A";scalar-=0x10000;surrogate.push_back(0xd800+(scalar>>10));surrogate.push_back(0xdc00+(scalar&1023));surrogate+=u"B";
        auto supplementary=shapeText(font,surrogate);bool found=false;
        for(auto &g:supplementary){check(g.cluster!=2,"surrogate pair split");if(g.cluster==1){check(g.glyph && g.font_slot,"non-BMP fallback missing");found=true;}}
        check(found,"non-BMP cluster absent");
        auto unknown=shapeText(font,u"\U0010ffff");
        check(unknown.size()==1 && !unknown[0].glyph && !unknown[0].font_slot,"unavailable glyph invented a substitute");
        shapeText(font,u"\U0001f9d1\u200d\U0001f52c");
        bool wholeEmoji=false;
        for(const auto &[key,slot]:base.clusterFonts)if(key.first==u"\U0001f9d1\u200d\U0001f52c")wholeEmoji=true;
        check(wholeEmoji,"ZWJ grapheme was itemized into separate fonts");
        auto one=pixels(font,mixed,1),two=pixels(font,mixed,2);auto wrong=mixed;
        for(auto &g:wrong)if(g.font_slot)g.font_slot=0;
        auto wrongPixels=pixels(font,wrong,1);
        size_t different=0,detail=0;
        for(size_t i=0;i<one.size();i++)different+=one[i]!=wrongPixels[i];
        check(different>80,"CJK did not use its own raster face");
        for(unsigned y=0;y<70;y++)for(unsigned x=0;x<420;x++) {
            size_t i=(y*2)*840+x*2;
            detail+=two[i]!=two[i+1] || two[i]!=two[i+840] || two[i]!=two[i+841];
        }
        check(detail>80,"2x drawing only enlarged pixels");
        std::vector<std::weak_ptr<mine::Typeface>> owned;
        for(auto &face:base.fallback)owned.push_back(face);
        mine::closeFont(font);check(mine::faces.empty(),"base handle leaked");
        for(auto &face:owned)check(face.expired(),"fallback face outlived its base");
        FcConfigSetCurrent(previous);FcConfigDestroy(previous);FcConfigDestroy(config);
        std::cout<<"font-fallback: Latin unchanged, CJK owners, UTF16 clusters, cached faces, notdef, 1x/2x pixels, close lifetime\n";
        return 0;
    } catch(const std::exception &error) {
        FcConfigSetCurrent(previous);FcConfigDestroy(previous);if(config)FcConfigDestroy(config);
        std::cerr<<error.what()<<'\n';return 1;
    }
}
