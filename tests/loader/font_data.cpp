// SPDX-License-Identifier: MIT -- native data/ownership/range tests, no window.
#include "../../src/platform/fonts.cpp"
#include <filesystem>
#include <algorithm>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <stdexcept>
#include <string>
#include <vector>
#include <cmath>
namespace mine {uintptr_t font_symbol(const std::string &);}
namespace {
unsigned checks=0;
void check(bool value,const char *message){++checks;if(!value)throw std::runtime_error(message);}
template<class T>T api(const char *name){auto p=mine::font_symbol(std::string("_mine_host_font_")+name);check(p,"font ABI symbol absent");return reinterpret_cast<T>(p);}
uint32_t be32(const uint8_t *p){return uint32_t(p[0])<<24|uint32_t(p[1])<<16|uint32_t(p[2])<<8|p[3];}
uint16_t be16(const uint8_t *p){return uint16_t(p[0])<<8|p[1];}
std::vector<uint8_t> readFile(const char *path){std::ifstream f(path,std::ios::binary);check(bool(f),"font fixture not readable");return {std::istreambuf_iterator<char>(f),std::istreambuf_iterator<char>()};}
std::vector<uint8_t> sfntTable(const std::vector<uint8_t> &data,uint32_t tag){
    check(data.size()>=12,"invalid authored SFNT fixture");unsigned n=be16(data.data()+4);
    check(data.size()>=12+n*16,"invalid SFNT directory");
    for(unsigned i=0;i<n;i++){const auto *p=data.data()+12+i*16;if(be32(p)!=tag)continue;uint32_t off=be32(p+8),len=be32(p+12);check(off<=data.size()&&len<=data.size()-off,"SFNT table outside file");return {data.begin()+off,data.begin()+off+len};}
    throw std::runtime_error("independent SFNT table absent");
}
void cmapCoverage(const char *path) {
    auto open=api<decltype(&mine_font_open_file)>("open_file");
    auto close=api<decltype(&mine_font_close)>("close");
    auto ranges=api<decltype(&mine_font_cmap_ranges)>("cmap_ranges");
    auto map=api<decltype(&mine_font_map_scalars)>("map_scalars");
    check(ranges(0,nullptr,0)==-1,"invalid cmap handle");
  uint64_t font=open(path,0,12);check(font!=0,"fixture open");int32_t n=ranges(font,nullptr,0);check(n>0,"coverage empty");std::vector<mine_font_cmap_range> out(n+2);std::memset(out.data(),0xa5,out.size()*sizeof(out[0]));auto untouched=out;
  check(ranges(font,out.data(),n-1)==n,"short required count");check(!std::memcmp(out.data(),untouched.data(),out.size()*sizeof(out[0])),"short output damaged");check(ranges(font,out.data(),n)==n,"exact count");check(!std::memcmp(out.data()+n,untouched.data()+n,2*sizeof(out[0])),"output guard damaged");
  hb_blob_t *blob=hb_blob_create_from_file_or_fail(path);check(blob!=nullptr,"HB fixture");hb_face_t *face=hb_face_create(blob,0);hb_blob_destroy(blob);hb_set_t *set=hb_set_create();hb_face_collect_unicodes(face,set);hb_font_t *hbfont=hb_font_create(face);hb_ot_font_set_funcs(hbfont);
  std::vector<uint32_t> expected,actual;hb_codepoint_t c=HB_SET_VALUE_INVALID,g;
  while(hb_set_next(set,&c))if(c<=0x10ffff && !(c>=0xd800&&c<=0xdfff) && hb_font_get_nominal_glyph(hbfont,c,&g)&&g)expected.push_back(c);
  for(int32_t i=0;i<n;i++){
   auto run=out[i];check(run.length>0&&uint64_t(run.first)+run.length<=0x110000,"invalid Unicode range");check(run.first<0xd800||run.first>=0xe000,"surrogate range start");check(uint64_t(run.first)+run.length<=0xd800||run.first>=0xe000,"range includes surrogate");
   if(i)check(uint64_t(out[i-1].first)+out[i-1].length<run.first,"not maximal disjoint sorted");for(uint32_t j=0;j<run.length;j++)actual.push_back(run.first+j);
  }
  check(actual==expected,"independent HB cmap mismatch");
  const uint32_t boundary[]={0,0xd7ff,0xd800,0xdfff,0xe000,0xffff,0x10000,0x1f600,0x10ffff,0x110000,0xffffffff};uint32_t glyphs[11];check(!map(font,boundary,11,glyphs),"map boundary");for(unsigned i=0;i<11;i++)check(std::binary_search(actual.begin(),actual.end(),boundary[i])==(glyphs[i]!=0),"boundary membership");
    hb_font_destroy(hbfont);hb_set_destroy(set);hb_face_destroy(face);close(font);
    check(ranges(font,nullptr,0)==-1,"closed cmap handle");
}
}
int main(int argc,char **argv){
    if(argc!=3&&argc!=4)return 77;
    for(int i=1;i<argc;i++)if(!std::filesystem::is_regular_file(argv[i]))return 77;
    try {
        for(int i=1;i<argc;i++)cmapCoverage(argv[i]);
#define API(n) auto n=api<decltype(&mine_font_##n)>(#n)
        API(catalog_create);API(catalog_count);API(catalog_info);API(catalog_string);API(catalog_destroy);
        API(open_file);API(open_memory);API(copy_face);API(face_info);API(face_string);API(table_tags);API(copy_table);
        API(map_scalars);API(glyph_name);API(glyph_with_name);API(glyph_metrics);API(glyph_outline);API(shape_with_options);
        API(variations);API(copy_variations);
#undef API
        auto close=api<decltype(&mine_font_close)>("close");auto shape=api<decltype(&mine_font_shape)>("shape");
        uint64_t missing=catalog_create(MINE_FONT_CATALOG_FAMILY,"MineDefinitelyAbsentFamily_31d891");
        check(missing&&catalog_count(missing)==0,"empty font match confused with catalog error");catalog_destroy(missing);
        check(!catalog_create(MINE_FONT_CATALOG_FILE,"/no/such/mine-font-file"),"missing font file accepted");
        uint64_t catalog=catalog_create(MINE_FONT_CATALOG_FAMILY,"Noto Sans");check(catalog&&catalog_count(catalog)>0,"Noto family catalog empty");
        bool hasBold=false;
        for(int n=0;n<catalog_count(catalog);n++) {
            struct mine_font_descriptor_info desc{};check(!catalog_info(catalog,n,&desc),"catalog descriptor missing");hasBold|=desc.weight>.23;
            int64_t length=catalog_string(catalog,n,MINE_FONT_STRING_FILE,nullptr,0);check(length>1,"catalog did not expose real font path");
            std::vector<char> bytes(length+8,'z');check(catalog_string(catalog,n,MINE_FONT_STRING_FILE,bytes.data(),length-1)==length,"short string capacity lost required count");
            check(std::all_of(bytes.begin(),bytes.end(),[](char b){return b=='z';}),"short string write damaged buffer");
            check(catalog_string(catalog,n,MINE_FONT_STRING_FILE,bytes.data(),length)==length&&bytes[length-1]==0&&bytes[length]=='z',"catalog string NUL/canary wrong");
            check(std::ifstream(bytes.data()).good(),"catalog font path is synthetic/unreadable");
        }
        check(hasBold,"catalog lost real nonregular font weights");catalog_destroy(catalog);
        auto ttc=readFile(argv[2]);check(ttc.size()>12&&!std::memcmp(ttc.data(),"ttcf",4),"second fixture must be a real TTC");uint32_t ttcCount=be32(ttc.data()+8);
        catalog=catalog_create(MINE_FONT_CATALOG_FILE,argv[2]);check(catalog&&uint32_t(catalog_count(catalog))==ttcCount,"TTC catalog face count differs from file");
        for(uint32_t n=0;n<ttcCount;n++){struct mine_font_descriptor_info desc{};check(!catalog_info(catalog,n,&desc)&&desc.face_index==n,"TTC array index disagrees with actual face index");}
        catalog_destroy(catalog);
        uint64_t file=open_file(argv[1],0,11);check(file,"real TTF could not open");
        check(variations(file,nullptr,0)==0,"static font fabricated variation axes");
        struct mine_font_face_info info{};check(!face_info(file,0,&info)&&info.ascent>0&&info.descent<0&&info.glyph_count>100&&info.units_per_em>0,"real face metadata invalid");
        int64_t familyLength=face_string(file,0,MINE_FONT_STRING_FAMILY,nullptr,0);check(familyLength>1,"face family absent");
        auto bytes=readFile(argv[1]);auto head=sfntTable(bytes,0x68656164);
        int64_t length=copy_table(file,0x68656164,nullptr,0);check(length==int64_t(head.size()),"real head table size wrong");
        std::vector<uint8_t> data(length,0x5a);check(copy_table(file,0x68656164,data.data(),length-1)==length&&std::all_of(data.begin(),data.end(),[](uint8_t x){return x==0x5a;}),"short table copy mutated buffer");
        check(copy_table(file,0x68656164,data.data(),data.size())==length&&data==head,"table bytes differ from independent SFNT parser");check(copy_table(file,0x4d494e45,nullptr,0)==-1,"missing table fabricated");
        int32_t tagCount=table_tags(file,nullptr,0);check(tagCount>0,"table tag list absent");std::vector<uint32_t> tags(tagCount);check(table_tags(file,tags.data(),tags.size())==tagCount&&std::find(tags.begin(),tags.end(),0x68656164)!=tags.end(),"real table tags omit head");
        uint64_t memory=open_memory(bytes.data(),bytes.size(),0,11);check(memory,"memory font open failed");std::fill(bytes.begin(),bytes.end(),0);
        check(copy_table(memory,0x68656164,data.data(),data.size())==length&&data==head,"memory font borrowed caller bytes");
        check(face_string(memory,0,MINE_FONT_STRING_FILE,nullptr,0)==0,"memory font invented a file path");
        uint8_t bad[64]{};check(!open_memory(bad,sizeof(bad),0,11),"malformed font returned successful handle");
        uint32_t scalars[]={'A','B',' '},glyphs[3]{};check(!map_scalars(file,scalars,3,glyphs)&&glyphs[0]&&glyphs[1]&&glyphs[2],"real cmap did not map ASCII");
        char name[128]{};check(glyph_name(file,glyphs[0],name,sizeof(name))>1&&glyph_with_name(file,name)==glyphs[0],"glyph name did not roundtrip");
        check(!glyph_with_name(file,"MineUnrealGlyphName"),"unknown glyph name fabricated");
        struct mine_font_glyph_metrics first{},second{};check(!glyph_metrics(file,glyphs,1,&first)&&first.advance_x>0&&first.width>0,"glyph metrics empty");
        uint64_t doubled=copy_face(file,0,22);check(doubled&&doubled!=file&&!glyph_metrics(doubled,glyphs,1,&second)&&std::abs(second.advance_x-2*first.advance_x)<1e-9,"font size copy was not independent/scaled");
        struct mine_font_face_info unchanged{};check(!face_info(file,0,&unchanged)&&unchanged.ascent==info.ascent,"copy changed original font size");
        int32_t outlineCount=glyph_outline(file,glyphs[1],nullptr,0);check(outlineCount>3,"real glyph outline absent");
        std::vector<mine_font_path_element> outline(outlineCount);std::memset(outline.data(),0x5a,outline.size()*sizeof(outline[0]));auto untouched=outline;
        check(glyph_outline(file,glyphs[1],outline.data(),outline.size()-1)==outlineCount&&!std::memcmp(outline.data(),untouched.data(),outline.size()*sizeof(outline[0])),"short outline copy damaged buffer");
        check(glyph_outline(file,glyphs[1],outline.data(),outline.size())==outlineCount&&outline.front().operation==MINE_FONT_PATH_MOVE&&outline.back().operation==MINE_FONT_PATH_CLOSE,"outline contour boundaries wrong");
        check(std::any_of(outline.begin(),outline.end(),[](const auto &e){return e.operation==MINE_FONT_PATH_QUADRATIC;}),"TrueType quadratic curves lost");
        std::u16string text=u"A桌e\u0301";int n=shape(file,reinterpret_cast<const uint16_t*>(text.data()),text.size(),nullptr,0,nullptr);check(n>0,"legacy shape failed");std::vector<mine_glyph> normal(n),options(n);
        check(shape(file,reinterpret_cast<const uint16_t*>(text.data()),text.size(),normal.data(),normal.size(),nullptr)==n,"legacy shape count drift");
        struct mine_font_shape_options autoOptions{};check(shape_with_options(file,reinterpret_cast<const uint16_t*>(text.data()),text.size(),0,text.size(),&autoOptions,options.data(),options.size(),nullptr)==n,"default option count changed legacy shape");
        auto plainOptions=options;
        for(auto &g:plainOptions){check(!(g.reserved&~MINE_FONT_GLYPH_UNSAFE_TO_BREAK),"unknown glyph metadata bit");g.reserved=0;}
        check(std::all_of(normal.begin(),normal.end(),[](const auto &g){return !g.reserved;})&&!std::memcmp(normal.data(),plainOptions.data(),n*sizeof(normal[0])),"new metadata changed legacy glyph data or legacy reserved0");
        bool fallback=false;for(const auto &g:options)if(g.font_slot){fallback=true;auto owned=copy_face(file,g.font_slot,0);check(owned&&face_string(owned,0,MINE_FONT_STRING_FAMILY,nullptr,0)>1,"fallback owner could not be copied");close(owned);}
        check(fallback,"CJK test did not exercise real fallback owner");
        autoOptions.flags=MINE_FONT_SHAPE_NO_FALLBACK;
        int noFallbackCount=shape_with_options(file,reinterpret_cast<const uint16_t*>(text.data()),text.size(),0,text.size(),&autoOptions,nullptr,0,nullptr);
        check(noFallbackCount>0,"primary-only shape failed");std::vector<mine_glyph> primaryOnly(noFallbackCount);
        check(shape_with_options(file,reinterpret_cast<const uint16_t*>(text.data()),text.size(),0,text.size(),&autoOptions,primaryOnly.data(),primaryOnly.size(),nullptr)==noFallbackCount&&
              std::all_of(primaryOnly.begin(),primaryOnly.end(),[](const auto &g){return g.font_slot==0;})&&
              std::any_of(primaryOnly.begin(),primaryOnly.end(),[](const auto &g){return g.glyph==0;}),"LastResort policy secretly substituted a font");
        autoOptions.flags=0;
        text=u"xxabczz";struct mine_font_shape_options rtl{MINE_FONT_DIRECTION_RTL,0,0,0,nullptr,nullptr};std::vector<mine_glyph> reverse(3);
        check(shape_with_options(file,reinterpret_cast<const uint16_t*>(text.data()),text.size(),2,3,&rtl,reverse.data(),reverse.size(),nullptr)==3&&reverse[0].cluster==4&&reverse[2].cluster==2,"forced RTL or original UTF16 span indices wrong");
        text=u"office";struct mine_font_feature noLiga{0x6c696761,0,0,UINT32_MAX};autoOptions.feature_count=1;autoOptions.features=&noLiga;
        int ligature=shape(file,reinterpret_cast<const uint16_t*>(text.data()),text.size(),nullptr,0,nullptr);
        int plain=shape_with_options(file,reinterpret_cast<const uint16_t*>(text.data()),text.size(),0,text.size(),&autoOptions,nullptr,0,nullptr);
        check(plain==6&&plain>ligature,"explicit liga feature ignored");
        text=u"سلام";struct mine_font_shape_options arabic{MINE_FONT_DIRECTION_RTL,0,0,0,nullptr,nullptr};
        int joiningCount=shape_with_options(file,reinterpret_cast<const uint16_t*>(text.data()),text.size(),0,text.size(),&arabic,nullptr,0,nullptr);
        check(joiningCount>0,"Arabic joining shape failed");std::vector<mine_glyph> joining(joiningCount);
        check(shape_with_options(file,reinterpret_cast<const uint16_t*>(text.data()),text.size(),0,text.size(),&arabic,joining.data(),joining.size(),nullptr)==joiningCount&&
              std::any_of(joining.begin(),joining.end(),[](const auto &g){return g.reserved&MINE_FONT_GLYPH_UNSAFE_TO_BREAK;}),"real Arabic unsafe-to-break metadata absent");
        if(argc==4) {
            uint64_t vf=open_file(argv[3],0,11);check(vf,"open VF fixture failed");int axisCount=variations(vf,nullptr,0);check(axisCount>0,"VF fixture has no actual axes");
            std::vector<mine_font_variation> defaults(axisCount);check(variations(vf,defaults.data(),defaults.size())==axisCount,"VF coordinates query failed");
            auto raw=readFile(argv[3]);auto fvar=sfntTable(raw,0x66766172);check(fvar.size()>16&&be16(fvar.data()+8)==axisCount,"VF axis count differs from fvar");
            int weightAxis=-1;
            for(int i=0;i<axisCount;i++) {
                auto off=be16(fvar.data()+4)+i*be16(fvar.data()+10);check(off+20<=fvar.size(),"VF axis outside fvar");
                check(defaults[i].tag==be32(fvar.data()+off)&&std::abs(defaults[i].value-int32_t(be32(fvar.data()+off+8))/65536.)<1e-9,"VF default coordinate differs from actual fvar");
                if(defaults[i].tag==0x77676874)weightAxis=i;
            }
            check(weightAxis>=0,"VF fixture needs weight axis");auto changed=defaults;changed[weightAxis].value=defaults[weightAxis].value<650?700:300;
            uint64_t varied=copy_variations(vf,changed.data(),changed.size(),0);check(varied,"immutable VF coordinate copy failed");
            std::vector<mine_font_variation> state(axisCount);check(variations(vf,state.data(),state.size())==axisCount&&state[weightAxis].value==defaults[weightAxis].value,"variation copy mutated original");
            check(variations(varied,state.data(),state.size())==axisCount&&state[weightAxis].value==changed[weightAxis].value,"variation copy ignored requested real axis");
            uint32_t w='W',gid=0;check(!map_scalars(vf,&w,1,&gid)&&gid,"VF cmap failed");
            struct mine_font_glyph_metrics originalMetric{},variedMetric{};
            check(!glyph_metrics(vf,&gid,1,&originalMetric)&&!glyph_metrics(varied,&gid,1,&variedMetric),"VF glyph metrics failed");
            int a=glyph_outline(vf,gid,nullptr,0),b=glyph_outline(varied,gid,nullptr,0);check(a>0&&b>0,"VF outlines absent");
            std::vector<mine_font_path_element> originalPath(a),variedPath(b);
            check(glyph_outline(vf,gid,originalPath.data(),a)==a&&glyph_outline(varied,gid,variedPath.data(),b)==b&&
                  (a!=b||std::memcmp(originalPath.data(),variedPath.data(),a*sizeof(originalPath[0]))),"VF coordinate change did not change actual outline");
            uint64_t restored=copy_variations(varied,defaults.data(),defaults.size(),0);check(restored,"VF default restore copy failed");
            std::vector<mine_font_path_element> restoredPath(a);check(glyph_outline(restored,gid,restoredPath.data(),a)==a&&!std::memcmp(originalPath.data(),restoredPath.data(),a*sizeof(originalPath[0])),"VF default restore outline differs");
            uint64_t resized=copy_face(varied,0,22);check(resized&&variations(resized,state.data(),state.size())==axisCount&&state[weightAxis].value==changed[weightAxis].value,"size copy lost variation coordinates");
            std::printf("font-data VF: axes=%d wght=%g->%g advance=%g->%g outline=changed restore=exact\n",axisCount,defaults[weightAxis].value,changed[weightAxis].value,originalMetric.advance_x,variedMetric.advance_x);
            close(vf);close(varied);close(restored);close(resized);
        }
        close(file);check(!glyph_metrics(memory,glyphs,1,&first)&&!glyph_metrics(doubled,glyphs,1,&second),"owned file/memory copies depended on released original");close(memory);close(doubled);
        check(face_info(file,0,&info)==-1,"closed native font handle still accepted");
        std::printf("font-data: checks=%u TTC=%u real SFNT/cmap/names/traits/memory/metrics/outlines/RTL/features/fallback=ok\n",checks,ttcCount);
        return 0;
    }catch(const std::exception &e){std::fprintf(stderr,"font-data: %s after %u checks\n",e.what(),checks);return 1;}
}
