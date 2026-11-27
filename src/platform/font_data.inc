// SPDX-License-Identifier: MIT
// Included inside fonts.cpp's private namespace; shares its FT library, mutex,
// immutable Face/Typeface ownership and fallback machinery.

struct DataDescriptor {
    mine_font_descriptor_info info{};
    std::string strings[5];
};
struct DataCatalog { std::vector<DataDescriptor> descriptors; };
uint64_t catalogSerial=0;
std::unordered_map<uint64_t,std::unique_ptr<DataCatalog>> catalogs;

template<class T,class F>T fontDataGuard(T failure,F &&body) {
    try {return body();} catch(...) {return failure;}
}
bool fontDataLibrary() {return library || !FT_Init_FreeType(&library);}
double normalizedWeight(double weight) {
    // Real OpenType usWeightClass -> conventional normalized CoreText trait.
    constexpr double source[]={100,200,300,400,500,600,700,800,900,1000};
    constexpr double target[]={-.8,-.6,-.4,0,.23,.3,.4,.56,.62,1};
    if(weight<=source[0])return target[0];
    for(unsigned i=1;i<10;i++)if(weight<=source[i])
        return target[i-1]+(target[i]-target[i-1])*(weight-source[i-1])/(source[i]-source[i-1]);
    return target[9];
}
std::string patternString(FcPattern *p,const char *property) {
    FcChar8 *s=nullptr;return FcPatternGetString(p,property,0,&s)==FcResultMatch&&s?
        reinterpret_cast<const char*>(s):"";
}
// Fontconfig compares listed family names case-insensitively and skips ASCII spaces.
std::string catalogFamilyKey(const FcChar8 *name) {
    std::unique_ptr<FcChar8,decltype(&FcStrFree)> folded(FcStrDowncase(name),FcStrFree);
    if (!folded) throw std::bad_alloc();
    std::string key(reinterpret_cast<const char *>(folded.get()));
    key.erase(std::remove(key.begin(),key.end(),' '),key.end());
    return key;
}
// Fontconfig owns the source sets and may replace them. Keep referenced
// patterns in source order, so replacement, reordering and registration are
// visible even when a new set has the same size or reuses its predecessor's address.
struct FacePatternIndex {
    FontSet snapshot{nullptr,FcFontSetDestroy};
    std::map<std::pair<std::string,int>,FcPattern *> byFile;

    using FamilyMap = std::unordered_map<std::string,std::vector<FcPattern *>>;
    std::unique_ptr<FamilyMap> byFamily;

    // Retain every localized name. Leave list projection, language selection,
    // de-duplication and final ordering to Fontconfig over the original subset.
    FcFontSet *listFamily(FcConfig *config, const FcChar8 *family, FcPattern *pattern, FcObjectSet *fields) {
        if (!byFamily) {
            auto index = std::make_unique<FamilyMap>();
            for (int n=0; n<snapshot->nfont; ++n) {
                FcPattern *font=snapshot->fonts[n];
                FcChar8 *name=nullptr;
                for (int k=0; FcPatternGetString(font,FC_FAMILY,k,&name)==FcResultMatch; ++k) {
                    auto &items=(*index)[catalogFamilyKey(name)];
                    if (items.empty() || items.back()!=font) items.push_back(font);
                }
            }
            byFamily=std::move(index);
        }
        auto found=byFamily->find(catalogFamilyKey(family));
        FcFontSet subset{};
        if (found!=byFamily->end()) {
            subset.nfont=subset.sfont=int(found->second.size());
            subset.fonts=found->second.data();
        }
        FcFontSet *borrowed=&subset;
        return FcFontSetList(config,&borrowed,1,pattern,fields);
    }

    bool matches(const FontSets &fonts) const {
        if (!snapshot) return false;
        size_t offset=0;
        for (int i=0;i<fonts.count;++i) {
            const FcFontSet &set=*fonts.sets[i];
            if (size_t(set.nfont)>size_t(snapshot->nfont)-offset ||
                (set.nfont && !std::equal(set.fonts,set.fonts+set.nfont,snapshot->fonts+offset)))
                return false;
            offset+=set.nfont;
        }
        return offset==size_t(snapshot->nfont);
    }
    void rebuild(const FontSets &fonts) {
        FacePatternIndex next;
        next.snapshot.reset(FcFontSetCreate());
        if (!next.snapshot) throw std::bad_alloc();
        for (int i=0;i<fonts.count;++i) {
            const FcFontSet &set=*fonts.sets[i];
            for (int n=0;n<set.nfont;++n) {
                FcPattern *pattern=set.fonts[n];
                FcPatternReference(pattern);
                if (!FcFontSetAdd(next.snapshot.get(),pattern)) {
                    FcPatternDestroy(pattern);
                    throw std::bad_alloc();
                }
                FcChar8 *path=nullptr;
                int faceIndex=0;
                if (FcPatternGetString(pattern,FC_FILE,0,&path)==FcResultMatch && path &&
                    FcPatternGetInteger(pattern,FC_INDEX,0,&faceIndex)==FcResultMatch)
                    next.byFile.try_emplace({reinterpret_cast<const char *>(path),faceIndex},pattern);
            }
        }
        *this=std::move(next);
    }
};
FacePatternIndex &currentFacePatterns(const FontSets &fonts) {
    static FacePatternIndex lookup; // All callers hold fontMutex.
    if(!lookup.matches(fonts))lookup.rebuild(fonts);
    return lookup;
}
FcPattern *indexedFacePattern(const std::string &file,int64_t index) {
    if(file.empty() || index<INT_MIN || index>INT_MAX)return nullptr;
    FontSets fonts(fontConfig());
    if(!fonts.valid)return nullptr;
    const auto &lookup=currentFacePatterns(fonts);
    auto found=lookup.byFile.find({file,int(index)});
    return found==lookup.byFile.end()?nullptr:found->second;
}
DataDescriptor patternDescriptor(FcPattern *p) {
    DataDescriptor d;int index=0,weight=FC_WEIGHT_REGULAR,slant=FC_SLANT_ROMAN;
    FcPatternGetInteger(p,FC_INDEX,0,&index);d.info.face_index=index;
    FcPatternGetInteger(p,FC_WEIGHT,0,&weight);FcPatternGetInteger(p,FC_SLANT,0,&slant);
    d.info.weight=normalizedWeight(FcWeightToOpenType(weight));
    d.info.slant=slant==FC_SLANT_ROMAN?0:slant==FC_SLANT_ITALIC?.2:.3;
    d.info.traits=(weight>=FC_WEIGHT_BOLD?MINE_FONT_BOLD:0)|(slant!=FC_SLANT_ROMAN?MINE_FONT_ITALIC:0);
    d.strings[MINE_FONT_STRING_FILE]=patternString(p,FC_FILE);
    d.strings[MINE_FONT_STRING_FAMILY]=patternString(p,FC_FAMILY);
    d.strings[MINE_FONT_STRING_DISPLAY_NAME]=patternString(p,FC_FULLNAME);
    d.strings[MINE_FONT_STRING_POSTSCRIPT_NAME]=patternString(p,FC_POSTSCRIPT_NAME);
    d.strings[MINE_FONT_STRING_STYLE]=patternString(p,FC_STYLE);
    if(d.strings[MINE_FONT_STRING_DISPLAY_NAME].empty()) {
        d.strings[MINE_FONT_STRING_DISPLAY_NAME]=d.strings[MINE_FONT_STRING_FAMILY];
        if(!d.strings[MINE_FONT_STRING_STYLE].empty())d.strings[MINE_FONT_STRING_DISPLAY_NAME]+=" "+d.strings[MINE_FONT_STRING_STYLE];
    }
    return d;
}
DataDescriptor faceDescriptor(FT_Face face,const std::string &file,int64_t index) {
    DataDescriptor d;
    // Fontconfig's metadata query can select a named instance on the borrowed
    // FT_Face. Preserve the caller's immutable design coordinates around it;
    // otherwise reading metadata changes both glyphs and reported weight.
    VariationAxes savedAxes;std::vector<FT_Fixed> savedCoordinates;
    if(FT_HAS_MULTIPLE_MASTERS(face)&&!FT_Get_MM_Var(face,&savedAxes.axes)) {
        savedCoordinates.resize(savedAxes.axes->num_axis);
        if(FT_Get_Var_Design_Coordinates(face,savedCoordinates.size(),savedCoordinates.data()))savedCoordinates.clear();
    }
    // File catalogs only expose names/traits. Fontconfig already indexed those
    // fields for installed and registered faces; querying the FT_Face again
    // also rebuilds its entire character set and walks every variable instance.
    // Keep the full query for unindexed files and in-memory application fonts.
    if(FcPattern *indexed=indexedFacePattern(file,index))d=patternDescriptor(indexed);
    else {
        FcPattern *p=FcFreeTypeQueryFace(face,reinterpret_cast<const FcChar8*>(file.c_str()),unsigned(index),nullptr);
        if(!savedCoordinates.empty())FT_Set_Var_Design_Coordinates(face,savedCoordinates.size(),savedCoordinates.data());
        if(p) {d=patternDescriptor(p);FcPatternDestroy(p);}
    }
    d.info.face_index=index;d.strings[MINE_FONT_STRING_FILE]=file;
    if(d.strings[MINE_FONT_STRING_FAMILY].empty()&&face->family_name)d.strings[MINE_FONT_STRING_FAMILY]=face->family_name;
    if(d.strings[MINE_FONT_STRING_STYLE].empty()&&face->style_name)d.strings[MINE_FONT_STRING_STYLE]=face->style_name;
    if(const char *name=FT_Get_Postscript_Name(face))d.strings[MINE_FONT_STRING_POSTSCRIPT_NAME]=name;
    d.info.traits=(face->style_flags&FT_STYLE_FLAG_ITALIC?MINE_FONT_ITALIC:0)|
                  (face->style_flags&FT_STYLE_FLAG_BOLD?MINE_FONT_BOLD:0);
    if(auto *os2=static_cast<TT_OS2*>(FT_Get_Sfnt_Table(face,ft_sfnt_os2));os2&&os2->usWeightClass)
        d.info.weight=normalizedWeight(os2->usWeightClass);
    double angle=0;
    if(auto *post=static_cast<TT_Postscript*>(FT_Get_Sfnt_Table(face,ft_sfnt_post)))angle=post->italicAngle/65536.;
    else {PS_FontInfoRec ps{};if(!FT_Get_PS_Font_Info(face,&ps))angle=ps.italic_angle;}
    if(angle)d.info.slant=std::clamp(std::tan(-angle*.01745329251994329577),-1.,1.);
    if(FT_HAS_MULTIPLE_MASTERS(face)) {
        VariationAxes axes;
        if(!FT_Get_MM_Var(face,&axes.axes)) {
            std::vector<FT_Fixed> values(axes.axes->num_axis);
            if(!FT_Get_Var_Design_Coordinates(face,values.size(),values.data()))for(size_t n=0;n<values.size();n++) {
                double value=values[n]/65536.;uint32_t tag=axes.axes->axis[n].tag;
                if(tag==HB_TAG('w','g','h','t')){d.info.weight=normalizedWeight(value);d.info.traits=(d.info.traits&~MINE_FONT_BOLD)|(value>=700?MINE_FONT_BOLD:0);}
                if(tag==HB_TAG('s','l','n','t'))d.info.slant=std::clamp(std::tan(-value*.01745329251994329577),-1.,1.);
                if(tag==HB_TAG('i','t','a','l')&&value)d.info.slant=std::max(d.info.slant,.2);
            }
        }
    }
    return d;
}
int64_t descriptorString(const DataDescriptor &d,uint32_t key,char *out,uint64_t capacity) {
    if(key>4)return -1;
    std::string path;
    if(key==MINE_FONT_STRING_FILE) path=logicalFontPath(d.strings[key]);
    const auto &s=key==MINE_FONT_STRING_FILE?path:d.strings[key];if(s.empty())return 0;
    uint64_t needed=s.size()+1;if(needed>INT64_MAX)return -1;
    if(out&&capacity>=needed)std::memcpy(out,s.c_str(),needed);
    return int64_t(needed);
}
struct TemporaryFace {FT_Face value=nullptr;~TemporaryFace(){if(value)FT_Done_Face(value);}};
int32_t dataRegisterFile(const char *path) {
    return fontDataGuard<int32_t>(MINE_FONT_REGISTER_FAILED,[&] {
        if(!path||path[0]!='/')return MINE_FONT_REGISTER_PATH;
        const std::string request(path);
        std::lock_guard lock(fontMutex);
        auto native = nativeFontPath(request);
        std::unique_ptr<char,decltype(&std::free)> file(realpath(native.c_str(),nullptr),&std::free);
        if(!file) {
            if(errno==ENOENT||errno==ENOTDIR)return MINE_FONT_REGISTER_NOT_FOUND;
            if(errno==EACCES||errno==EPERM)return MINE_FONT_REGISTER_NO_PERMISSION;
            return MINE_FONT_REGISTER_PATH;
        }
        struct stat info{};
        if(stat(file.get(),&info))return MINE_FONT_REGISTER_FAILED;
        if(!S_ISREG(info.st_mode))return MINE_FONT_REGISTER_PATH;
        if(access(file.get(),R_OK)) {
            if(errno==EACCES||errno==EPERM)return MINE_FONT_REGISTER_NO_PERMISSION;
            if(errno==ENOENT||errno==ENOTDIR)return MINE_FONT_REGISTER_NOT_FOUND;
            return MINE_FONT_REGISTER_FAILED;
        }
        if(!fontDataLibrary())return MINE_FONT_REGISTER_FAILED;
        FcConfig *config=fontConfig();
        if(!config)return MINE_FONT_REGISTER_FAILED;
        if(registeredFonts.contains(file.get()))return MINE_FONT_REGISTER_ALREADY;

        TemporaryFace probe;
        FT_Error error=FT_New_Face(library,file.get(),-1,&probe.value);
        if(error==FT_Err_Unknown_File_Format)return MINE_FONT_REGISTER_FORMAT;
        if(error||probe.value->num_faces<=0)return MINE_FONT_REGISTER_INVALID;
        std::set<std::string> names;
        for(FT_Long index=0;index<probe.value->num_faces;index++) {
            TemporaryFace face;
            if(FT_New_Face(library,file.get(),index,&face.value))return MINE_FONT_REGISTER_INVALID;
            if(const char *name=FT_Get_Postscript_Name(face.value);name&&*name)names.emplace(name);
        }
        bool duplicate=false;
        FontSets sets(config);
        if(!sets.valid)return MINE_FONT_REGISTER_FAILED;
        for(int source=0;source<sets.count;++source) {
            const FcFontSet *fonts=sets.sets[source];
            for(int index=0;index<fonts->nfont;index++) {
                FcPattern *pattern=fonts->fonts[index];
                if(patternString(pattern,FC_FILE)==file.get())return MINE_FONT_REGISTER_ALREADY;
                if(!duplicate)duplicate=names.contains(patternString(pattern,FC_POSTSCRIPT_NAME));
            }
        }
        if(duplicate)return MINE_FONT_REGISTER_DUPLICATE;
        FontSet fonts(FcFontSetCreate(),FcFontSetDestroy);
        if(!fonts || !FcFreeTypeQueryAll(reinterpret_cast<const FcChar8 *>(file.get()),0,nullptr,nullptr,fonts.get()) ||
           !fonts->nfont)return MINE_FONT_REGISTER_FAILED;
        registeredFonts.emplace(file.get(),std::move(fonts));
        // A face can have cached a missing glyph before this font existed.
        // Both successful and unsuccessful fallback decisions depend on the
        // available font set; retain live glyph owners but rebuild that search.
        for(const auto &[id,face] : faces)face->invalidateCandidates();
        return MINE_FONT_REGISTER_OK;
    });
}

int32_t dataUnregisterFile(const char *path) {
    return fontDataGuard<int32_t>(MINE_FONT_REGISTER_FAILED,[&] {
        if(!path || path[0]!='/')return MINE_FONT_REGISTER_PATH;
        std::lock_guard lock(fontMutex);
        std::string native=nativeFontPath(path);
        std::unique_ptr<char,decltype(&std::free)> canonical(realpath(native.c_str(),nullptr),&std::free);
        if(!canonical && (errno==EACCES || errno==EPERM))return MINE_FONT_REGISTER_NO_PERMISSION;
        auto found=registeredFonts.find(canonical ? canonical.get() : native);
        if(found==registeredFonts.end())return MINE_FONT_REGISTER_NOT_REGISTERED;
        for(const auto &[id,face] : faces) {
            if(face->primary->sourceFile==found->first)return MINE_FONT_REGISTER_IN_USE;
            for(const auto &fallback:face->fallback)
                if(fallback->sourceFile==found->first)return MINE_FONT_REGISTER_IN_USE;
        }
        registeredFonts.erase(found);
        for(const auto &[id,face] : faces)face->invalidateCandidates();
        return MINE_FONT_REGISTER_OK;
    });
}
uint64_t dataCatalogCreate(uint32_t query,const char *value) {
    return fontDataGuard<uint64_t>(0,[&] {
        if(query>MINE_FONT_CATALOG_FILE || (query&&!value))return uint64_t(0);
        std::lock_guard lock(fontMutex);if(!fontDataLibrary())return uint64_t(0);
        auto catalog=std::make_unique<DataCatalog>();
        if(query==MINE_FONT_CATALOG_FILE) {
            auto file=nativeFontPath(value);
            TemporaryFace count;if(FT_New_Face(library,file.c_str(),-1,&count.value)||count.value->num_faces>INT32_MAX)return uint64_t(0);
            for(FT_Long i=0;i<count.value->num_faces;i++) {
                TemporaryFace face;if(FT_New_Face(library,file.c_str(),i,&face.value))return uint64_t(0);
                catalog->descriptors.push_back(faceDescriptor(face.value,file,i));
            }
        } else {
            std::unique_ptr<FcPattern,decltype(&FcPatternDestroy)> pattern(FcPatternCreate(),FcPatternDestroy);
            if(!pattern)return uint64_t(0);
            const char *field=query==MINE_FONT_CATALOG_FAMILY?FC_FAMILY:query==MINE_FONT_CATALOG_DISPLAY_NAME?FC_FULLNAME:FC_POSTSCRIPT_NAME;
            if(query&&!FcPatternAddString(pattern.get(),field,reinterpret_cast<const FcChar8*>(value)))return uint64_t(0);
            std::unique_ptr<FcObjectSet,decltype(&FcObjectSetDestroy)> fields(FcObjectSetBuild(
                FC_FILE,FC_INDEX,FC_FAMILY,FC_FULLNAME,FC_POSTSCRIPT_NAME,FC_STYLE,FC_WEIGHT,FC_SLANT,nullptr),FcObjectSetDestroy);
            if(!fields)return uint64_t(0);
            FcConfig *config=fontConfig();if(!config)return uint64_t(0);
            FontSets fonts(config);if(!fonts.valid)return uint64_t(0);
            std::unique_ptr<FcFontSet,decltype(&FcFontSetDestroy)> set(
                query==MINE_FONT_CATALOG_FAMILY
                    ? currentFacePatterns(fonts).listFamily(config,reinterpret_cast<const FcChar8 *>(value),pattern.get(),fields.get())
                    : FcFontSetList(config,fonts.sets,fonts.count,pattern.get(),fields.get()),FcFontSetDestroy);
            if(!set)return uint64_t(0);
            std::set<std::pair<std::string,int64_t>> seen;
            for(int i=0;i<set->nfont;i++) {
                auto d=patternDescriptor(set->fonts[i]);
                if(d.strings[0].empty()||!seen.emplace(d.strings[0],d.info.face_index).second)continue;
                catalog->descriptors.push_back(std::move(d));
            }
            std::stable_partition(catalog->descriptors.begin(),catalog->descriptors.end(),[](const DataDescriptor &d) {
                return inFontDirectory(d.strings[MINE_FONT_STRING_FILE],runtimeFontDirectory);
            });
        }
        uint64_t handle=++catalogSerial;catalogs.emplace(handle,std::move(catalog));return handle;
    });
}
uint64_t dataCatalogCreateCascade(uint64_t handle,const char *const *languages,uint32_t count) {
    return fontDataGuard<uint64_t>(0,[&] {
        if (count && !languages) return uint64_t(0);
        std::lock_guard lock(fontMutex);
        auto face = faces.find(handle);
        if (face == faces.end() || !face->second->primary) return uint64_t(0);
        const auto &base = *face->second->primary;
        auto *config = face->second->config;
        std::unique_ptr<FcPattern,decltype(&FcPatternDestroy)> query(FcPatternCreate(),FcPatternDestroy);
        if (!config || !query) return uint64_t(0);
        if (const char *family = base.raster->family_name; family && *family)
            FcPatternAddString(query.get(),FC_FAMILY,reinterpret_cast<const FcChar8 *>(family));
        FcPatternAddInteger(query.get(),FC_WEIGHT,
            base.raster->style_flags & FT_STYLE_FLAG_BOLD ? FC_WEIGHT_BOLD : FC_WEIGHT_REGULAR);
        FcPatternAddInteger(query.get(),FC_SLANT,
            base.raster->style_flags & FT_STYLE_FLAG_ITALIC ? FC_SLANT_ITALIC : FC_SLANT_ROMAN);
        for (uint32_t i = 0; i < count; ++i)
            if (!languages[i] || !FcPatternAddString(query.get(),FC_LANG,
                reinterpret_cast<const FcChar8 *>(languages[i]))) return uint64_t(0);
        FcConfigSubstitute(config,query.get(),FcMatchPattern);
        FcDefaultSubstitute(query.get());
        FcResult status;
        FontSets sets(config);if(!sets.valid)return uint64_t(0);
        std::unique_ptr<FcFontSet,decltype(&FcFontSetDestroy)> candidates(
            FcFontSetSort(config,sets.sets,sets.count,query.get(),FcTrue,nullptr,&status),FcFontSetDestroy);
        if (!candidates) return uint64_t(0);
        auto catalog = std::make_unique<DataCatalog>();
        std::set<std::pair<std::string,int64_t>> seen;
        if (!base.sourceFile.empty()) seen.emplace(base.sourceFile,base.sourceIndex);
        for (int i = 0; i < candidates->nfont; ++i) {
            auto descriptor = patternDescriptor(candidates->fonts[i]);
            if (!descriptor.strings[0].empty() && seen.emplace(descriptor.strings[0],descriptor.info.face_index).second)
                catalog->descriptors.push_back(std::move(descriptor));
        }
        uint64_t id = ++catalogSerial;
        catalogs.emplace(id,std::move(catalog));
        return id;
    });
}
int32_t dataCatalogCount(uint64_t h) {std::lock_guard lock(fontMutex);auto i=catalogs.find(h);return i==catalogs.end()||i->second->descriptors.size()>INT32_MAX?-1:int32_t(i->second->descriptors.size());}
int dataCatalogInfo(uint64_t h,uint32_t index,mine_font_descriptor_info *out) {
    std::lock_guard lock(fontMutex);auto i=catalogs.find(h);if(!out||i==catalogs.end()||index>=i->second->descriptors.size())return -1;
    *out=i->second->descriptors[index].info;return 0;
}
int64_t dataCatalogString(uint64_t h,uint32_t index,uint32_t key,char *out,uint64_t cap) {
    std::lock_guard lock(fontMutex);auto i=catalogs.find(h);if(i==catalogs.end()||index>=i->second->descriptors.size())return -1;
    return descriptorString(i->second->descriptors[index],key,out,cap);
}
void dataCatalogDestroy(uint64_t h) {std::lock_guard lock(fontMutex);catalogs.erase(h);}

std::shared_ptr<Typeface> dataTypeface(const FontBlob &source,const std::string &file,int64_t index,double points) {
    if(!source||!std::isfinite(points)||points<=0||points>16384||index<0||uint64_t(index)>UINT32_MAX)return {};
    unsigned length=0;const char *bytes=hb_blob_get_data(source.get(),&length);if(!length)return {};
    auto face=std::make_shared<Typeface>();face->sourceBlob=source;face->sourceFile=file;
    face->sourceIndex=index;face->points=points;
    if(FT_New_Memory_Face(library,reinterpret_cast<const FT_Byte*>(bytes),length,index,&face->raster))return {};
    face->sourceFace=sharedShapeFace(source,index);face->shaper=hb_font_create(face->sourceFace.get());
    if(!face->shaper||FT_Set_Char_Size(face->raster,0,std::lround(points*64),72,72))return {};
    hb_ot_font_set_funcs(face->shaper);hb_font_set_scale(face->shaper,std::lround(points*64),std::lround(points*64));
    if(!syncTypefaceVariations(*face))return {};
    face->owner=++typefaceSerial;return face;
}
std::shared_ptr<Typeface> dataCloneTypeface(Typeface &source,double points) {
    auto result=dataTypeface(source.sourceBlob,source.sourceFile,source.sourceIndex,points);if(!result)return {};
    if(FT_HAS_MULTIPLE_MASTERS(source.raster)) {
        VariationAxes axes;if(FT_Get_MM_Var(source.raster,&axes.axes))return {};
        std::vector<FT_Fixed> coordinates(axes.axes->num_axis);
        if(FT_Get_Var_Design_Coordinates(source.raster,coordinates.size(),coordinates.data())||
           FT_Set_Var_Design_Coordinates(result->raster,coordinates.size(),coordinates.data())||!syncTypefaceVariations(*result))return {};
    }
    return result;
}
uint64_t dataRegister(std::shared_ptr<Typeface> primary,double points,const Face *source=nullptr) {
    if(!primary)return 0;
    auto face=std::make_unique<Face>();face->primary=std::move(primary);face->points=points;
    if(source&&std::isfinite(source->uiWeight)) {
        face->config=FcConfigReference(source->config);
        face->query=FcPatternDuplicate(source->query);
        if(!face->query)return 0;
        face->language=source->language;
        face->uiWeight=source->uiWeight;
        FcPatternDel(face->query,FC_SIZE);
        FcPatternAddDouble(face->query,FC_SIZE,points);
        uint64_t handle=++serial;
        faces.emplace(handle,std::move(face));
        return handle;
    }
    auto *config=fontConfig();if(!config)return 0;
    face->config=FcConfigReference(config);face->query=FcPatternCreate();if(!face->query)return 0;
    auto meta=faceDescriptor(face->primary->raster,face->primary->sourceFile,face->primary->sourceIndex);
    if(!meta.strings[1].empty())FcPatternAddString(face->query,FC_FAMILY,reinterpret_cast<const FcChar8*>(meta.strings[1].c_str()));
    FcPatternAddInteger(face->query,FC_WEIGHT,meta.info.traits&MINE_FONT_BOLD?FC_WEIGHT_BOLD:FC_WEIGHT_REGULAR);
    FcPatternAddInteger(face->query,FC_SLANT,meta.info.traits&MINE_FONT_ITALIC?FC_SLANT_ITALIC:FC_SLANT_ROMAN);
    FcPatternAddDouble(face->query,FC_SIZE,points);
    // The primary face is already open. Expand this query only if shaping
    // encounters a cluster that needs another font.
    face->needsFallbackSubstitution = true;
    uint64_t handle=++serial;faces.emplace(handle,std::move(face));return handle;
}
int dataFileFixedPitch(const char *path,int64_t index) {
    return fontDataGuard<int>(-1,[&] {
        // Let FreeType validate named variation instances as on the full open path.
        if(!path || index<0 || index>UINT16_MAX)return -1;
        std::lock_guard lock(fontMutex);
        auto blob=fileFontBlob(nativeFontPath(path));
        const unsigned faceIndex=unsigned(index);
        if(!blob || faceIndex>=hb_face_count(blob.get()))return -1;
        ShapeFace face(hb_face_create(blob.get(),faceIndex),hb_face_destroy);
        std::unique_ptr<hb_blob_t,decltype(&hb_blob_destroy)> post(
            hb_face_reference_table(face.get(),HB_TAG('p','o','s','t')),hb_blob_destroy);
        unsigned size=0;const char *bytes=hb_blob_get_data(post.get(),&size);
        if(!bytes || size<32)return -1; // Common post table header.
        return bytes[12]||bytes[13]||bytes[14]||bytes[15] ? 1 : 0;
    });
}
uint64_t dataOpenFile(const char *file,int64_t index,double points) {
    return fontDataGuard<uint64_t>(0,[&] {
        if(!file)return uint64_t(0);
        std::lock_guard lock(fontMutex);if(!fontDataLibrary())return uint64_t(0);
        auto native=nativeFontPath(file);
        return dataRegister(dataTypeface(fileFontBlob(native),native,index,points),points);
    });
}
uint64_t dataOpenMemory(const void *bytes,uint64_t length,int64_t index,double points) {
    return fontDataGuard<uint64_t>(0,[&] {
        if(!bytes||!length||length>UINT32_MAX)return uint64_t(0);
        std::lock_guard lock(fontMutex);if(!fontDataLibrary())return uint64_t(0);
        FontBlob held(hb_blob_create(static_cast<const char*>(bytes),uint32_t(length),HB_MEMORY_MODE_DUPLICATE,nullptr,nullptr),hb_blob_destroy);
        return dataRegister(dataTypeface(held,"",index,points),points);
    });
}
uint64_t dataCopyFace(uint64_t h,uint32_t slot,double points) {
    return fontDataGuard<uint64_t>(0,[&] {
        std::lock_guard lock(fontMutex);auto i=faces.find(h);if(i==faces.end())return uint64_t(0);
        auto *source=i->second->slot(slot);if(!source)return uint64_t(0);if(!points)points=i->second->points;
        std::shared_ptr<Typeface> copy;
        if(points==i->second->points)copy=slot?i->second->fallback[slot-1]:i->second->primary;
        else copy=dataCloneTypeface(*source,points);
        return dataRegister(std::move(copy),points,slot?nullptr:i->second.get());
    });
}
int dataFaceInfo(uint64_t h,uint32_t slot,struct mine_font_face_info *out) {
    return fontDataGuard<int>(-1,[&] {
        std::lock_guard lock(fontMutex);auto i=faces.find(h);if(!out||i==faces.end())return -1;
        auto *f=i->second->slot(slot);if(!f||f->raster->num_glyphs>UINT32_MAX)return -1;
        auto d=faceDescriptor(f->raster,f->sourceFile,f->sourceIndex);auto &ft=*f->raster;
        double scale=i->second->points/(ft.units_per_EM?ft.units_per_EM:1);
        *out={f->sourceIndex,ft.units_per_EM,uint32_t(ft.num_glyphs),d.info.traits,0,ft.ascender*scale,ft.descender*scale,
            std::max(0.,(ft.height-ft.ascender+ft.descender)*scale),d.info.weight,d.info.slant};return 0;
    });
}
int64_t dataFaceString(uint64_t h,uint32_t slot,uint32_t key,char *out,uint64_t capacity) {
    return fontDataGuard<int64_t>(-1,[&] {
        std::lock_guard lock(fontMutex);auto i=faces.find(h);if(i==faces.end())return int64_t(-1);
        auto *f=i->second->slot(slot);if(!f)return int64_t(-1);
        return descriptorString(faceDescriptor(f->raster,f->sourceFile,f->sourceIndex),key,out,capacity);
    });
}
int32_t dataTableTags(uint64_t h,uint32_t *tags,uint32_t capacity) {
    return fontDataGuard<int32_t>(-1,[&] {
        std::lock_guard lock(fontMutex);auto i=faces.find(h);if(i==faces.end())return int32_t(-1);
        FT_ULong count=0;if(FT_Sfnt_Table_Info(i->second->primary->raster,0,nullptr,&count)||count>INT32_MAX)return int32_t(-1);
        std::vector<uint32_t> result;result.reserve(count);
        for(FT_ULong n=0;n<count;n++){FT_ULong tag=0,length=0;if(FT_Sfnt_Table_Info(i->second->primary->raster,n,&tag,&length))return int32_t(-1);result.push_back(tag);}
        if(tags&&capacity>=count)std::copy(result.begin(),result.end(),tags);
        return int32_t(count);
    });
}
int64_t dataCopyTable(uint64_t h,uint32_t tag,void *out,uint64_t capacity) {
    std::lock_guard lock(fontMutex);auto i=faces.find(h);if(i==faces.end())return -1;
    FT_ULong length=0;auto font=i->second->primary->raster;
    if(FT_Load_Sfnt_Table(font,tag,0,nullptr,&length)||uint64_t(length)>INT64_MAX)return -1;
    if(out&&capacity>=length&&FT_Load_Sfnt_Table(font,tag,0,static_cast<FT_Byte*>(out),&length))return -1;
    return int64_t(length);
}
int dataMapScalars(uint64_t h,const uint32_t *scalars,uint32_t count,uint32_t *glyphs) {
    std::lock_guard lock(fontMutex);auto i=faces.find(h);if(i==faces.end()||(count&&(!scalars||!glyphs)))return -1;
    for(uint32_t n=0;n<count;n++)glyphs[n]=scalars[n]>0x10ffff||(scalars[n]>=0xd800&&scalars[n]<=0xdfff)?0:FT_Get_Char_Index(i->second->primary->raster,scalars[n]);
    return 0;
}
static_assert(sizeof(mine_font_cmap_range)==8);
static_assert(offsetof(mine_font_cmap_range,first)==0 && offsetof(mine_font_cmap_range,length)==4);
int32_t dataCmapRanges(uint64_t h,mine_font_cmap_range *out,uint32_t capacity) {
    return fontDataGuard<int32_t>(-1,[&] {
        std::lock_guard lock(fontMutex);auto i=faces.find(h);if(i==faces.end())return int32_t(-1);
        FT_Face face=i->second->primary->raster;
        if(!face->charmap || face->charmap->encoding!=FT_ENCODING_UNICODE)return int32_t(0);
        std::vector<mine_font_cmap_range> ranges;
        FT_UInt glyph=0;
        for(FT_ULong c=FT_Get_First_Char(face,&glyph);glyph;c=FT_Get_Next_Char(face,c,&glyph)) {
            if(c>0x10ffff || (c>=0xd800 && c<=0xdfff))continue;
            if(!ranges.empty() && c==uint64_t(ranges.back().first)+ranges.back().length)
                ranges.back().length++;
            else ranges.push_back({uint32_t(c),1});
        }
        if(ranges.size()>INT32_MAX)return int32_t(-1);
        if(out && capacity>=ranges.size())std::copy(ranges.begin(),ranges.end(),out);
        return int32_t(ranges.size());
    });
}
int64_t dataGlyphName(uint64_t h,uint32_t glyph,char *out,uint64_t capacity) {
    std::lock_guard lock(fontMutex);auto i=faces.find(h);if(i==faces.end()||glyph>=uint64_t(i->second->primary->raster->num_glyphs))return -1;
    auto f=i->second->primary->raster;if(!FT_HAS_GLYPH_NAMES(f))return 0;
    char buffer[1024]{};if(FT_Get_Glyph_Name(f,glyph,buffer,sizeof(buffer)))return 0;
    size_t length=std::strlen(buffer)+1;if(out&&capacity>=length)std::memcpy(out,buffer,length);return int64_t(length);
}
uint32_t dataGlyphWithName(uint64_t h,const char *name) {
    std::lock_guard lock(fontMutex);auto i=faces.find(h);return i==faces.end()||!name?0:FT_Get_Name_Index(i->second->primary->raster,const_cast<char*>(name));
}
int dataGlyphMetrics(uint64_t h,const uint32_t *glyphs,uint32_t count,struct mine_font_glyph_metrics *out) {
    return fontDataGuard<int>(-1,[&] {
        std::lock_guard lock(fontMutex);auto i=faces.find(h);if(i==faces.end()||(count&&(!glyphs||!out)))return -1;
        FT_Face face=i->second->primary->raster;double scale=i->second->points/(face->units_per_EM?face->units_per_EM:1);
        std::vector<struct mine_font_glyph_metrics> result;result.reserve(count);
        for(uint32_t n=0;n<count;n++) {
            if(glyphs[n]>=uint64_t(face->num_glyphs)||FT_Load_Glyph(face,glyphs[n],FT_LOAD_NO_SCALE|FT_LOAD_NO_HINTING|FT_LOAD_IGNORE_TRANSFORM))return -1;
            const auto &m=face->glyph->metrics;
            result.push_back({m.horiAdvance*scale,0,m.horiBearingX*scale,(m.horiBearingY-m.height)*scale,m.width*scale,m.height*scale,
                m.vertAdvance*scale,(m.horiBearingX-m.vertBearingX)*scale,(m.horiBearingY-m.vertBearingY)*scale});
        }
        if(count)std::copy(result.begin(),result.end(),out);
        return 0;
    });
}
struct DataOutline {
    std::vector<mine_font_path_element> elements;double scale=1;bool open=false;
    int add(uint32_t kind,const FT_Vector *a=nullptr,const FT_Vector *b=nullptr,const FT_Vector *c=nullptr) noexcept {
        try {mine_font_path_element e{kind,0,{0,0,0},{0,0,0}};const FT_Vector *p[]={a,b,c};
            for(unsigned i=0;i<3;i++)if(p[i]){e.x[i]=p[i]->x*scale;e.y[i]=p[i]->y*scale;}
            elements.push_back(e);return 0;}catch(...){return 1;}
    }
    static int move(const FT_Vector *p,void *ctx){auto &s=*static_cast<DataOutline*>(ctx);if(s.open&&s.add(MINE_FONT_PATH_CLOSE))return 1;s.open=true;return s.add(MINE_FONT_PATH_MOVE,p);}
    static int line(const FT_Vector *p,void *ctx){return static_cast<DataOutline*>(ctx)->add(MINE_FONT_PATH_LINE,p);}
    static int quad(const FT_Vector *a,const FT_Vector *b,void *ctx){return static_cast<DataOutline*>(ctx)->add(MINE_FONT_PATH_QUADRATIC,a,b);}
    static int cubic(const FT_Vector *a,const FT_Vector *b,const FT_Vector *c,void *ctx){return static_cast<DataOutline*>(ctx)->add(MINE_FONT_PATH_CUBIC,a,b,c);}
};
int32_t dataGlyphOutline(uint64_t h,uint32_t glyph,mine_font_path_element *out,uint32_t capacity) {
    return fontDataGuard<int32_t>(-1,[&] {
        std::lock_guard lock(fontMutex);auto i=faces.find(h);if(i==faces.end())return int32_t(-1);
        FT_Face face=i->second->primary->raster;
        if(glyph>=uint64_t(face->num_glyphs)||FT_Load_Glyph(face,glyph,FT_LOAD_NO_SCALE|FT_LOAD_NO_HINTING|FT_LOAD_NO_BITMAP|FT_LOAD_IGNORE_TRANSFORM))return int32_t(-1);
        if(face->glyph->format!=FT_GLYPH_FORMAT_OUTLINE)return int32_t(-1);
        DataOutline path;path.scale=i->second->points/(face->units_per_EM?face->units_per_EM:1);
        FT_Outline_Funcs functions{DataOutline::move,DataOutline::line,DataOutline::quad,DataOutline::cubic,0,0};
        if(FT_Outline_Decompose(&face->glyph->outline,&functions,&path)||(path.open&&path.add(MINE_FONT_PATH_CLOSE))||path.elements.size()>INT32_MAX)return int32_t(-1);
        if(out&&capacity>=path.elements.size())std::copy(path.elements.begin(),path.elements.end(),out);
        return int32_t(path.elements.size());
    });
}
int32_t dataVariations(uint64_t h,mine_font_variation *out,uint32_t capacity) {
    return fontDataGuard<int32_t>(-1,[&] {
        std::lock_guard lock(fontMutex);auto i=faces.find(h);if(i==faces.end())return int32_t(-1);
        FT_Face face=i->second->primary->raster;if(!FT_HAS_MULTIPLE_MASTERS(face))return int32_t(0);
        VariationAxes axes;if(FT_Get_MM_Var(face,&axes.axes)||axes.axes->num_axis>INT32_MAX)return int32_t(-1);
        std::vector<FT_Fixed> coordinates(axes.axes->num_axis);
        if(FT_Get_Var_Design_Coordinates(face,coordinates.size(),coordinates.data()))return int32_t(-1);
        if(out&&capacity>=coordinates.size())for(size_t n=0;n<coordinates.size();n++)out[n]={uint32_t(axes.axes->axis[n].tag),0,coordinates[n]/65536.};
        return int32_t(coordinates.size());
    });
}
uint64_t dataCopyVariations(uint64_t h,const mine_font_variation *values,uint32_t count,double points) {
    return fontDataGuard<uint64_t>(0,[&] {
        if(count&&!values)return uint64_t(0);
        std::lock_guard lock(fontMutex);auto i=faces.find(h);if(i==faces.end())return uint64_t(0);
        if(!points)points=i->second->points;
        auto face=dataCloneTypeface(*i->second->primary,points);if(!face)return uint64_t(0);
        if(count) {
            if(!FT_HAS_MULTIPLE_MASTERS(face->raster))return uint64_t(0);
            VariationAxes axes;if(FT_Get_MM_Var(face->raster,&axes.axes))return uint64_t(0);
            std::vector<FT_Fixed> coordinates(axes.axes->num_axis);
            if(FT_Get_Var_Design_Coordinates(face->raster,coordinates.size(),coordinates.data()))return uint64_t(0);
            for(uint32_t n=0;n<count;n++) {
                if(values[n].reserved||!std::isfinite(values[n].value))return uint64_t(0);
                size_t axis=0;while(axis<coordinates.size()&&axes.axes->axis[axis].tag!=values[n].tag)axis++;
                if(axis==coordinates.size())return uint64_t(0);
                const auto &spec=axes.axes->axis[axis];
                coordinates[axis]=std::lround(std::clamp(values[n].value,spec.minimum/65536.,spec.maximum/65536.)*65536.);
            }
            if(FT_Set_Var_Design_Coordinates(face->raster,coordinates.size(),coordinates.data())||!syncTypefaceVariations(*face))return uint64_t(0);
        }
        return dataRegister(std::move(face),points,i->second.get());
    });
}
int32_t dataShapeOptions(uint64_t font,const uint16_t *text,uint32_t length,uint32_t start,uint32_t count,
    const mine_font_shape_options *options,mine_glyph *glyphs,uint32_t capacity,double *advance) {
    mine_font_shape_options defaults{};
    return fontDataGuard<int32_t>(-1,[&]{return shapeSpan(font,text,length,start,count,options?options:&defaults,glyphs,capacity,advance);});
}

uintptr_t fontDataSymbol(const std::string &name) {
#define DATA(n,f) if(name=="_mine_host_font_" #n)return reinterpret_cast<uintptr_t>(&f)
    DATA(catalog_create,dataCatalogCreate);DATA(catalog_count,dataCatalogCount);DATA(catalog_info,dataCatalogInfo);
    DATA(catalog_create_cascade,dataCatalogCreateCascade);
    DATA(catalog_string,dataCatalogString);DATA(catalog_destroy,dataCatalogDestroy);
    DATA(file_fixed_pitch,dataFileFixedPitch);
    DATA(register_file,dataRegisterFile);DATA(unregister_file,dataUnregisterFile);
    DATA(open_file,dataOpenFile);DATA(open_memory,dataOpenMemory);DATA(copy_face,dataCopyFace);
    DATA(face_info,dataFaceInfo);DATA(face_string,dataFaceString);DATA(table_tags,dataTableTags);DATA(copy_table,dataCopyTable);
    DATA(cmap_ranges,dataCmapRanges);
    DATA(map_scalars,dataMapScalars);DATA(glyph_name,dataGlyphName);DATA(glyph_with_name,dataGlyphWithName);
    DATA(glyph_metrics,dataGlyphMetrics);DATA(glyph_outline,dataGlyphOutline);
    DATA(shape_with_options,dataShapeOptions);DATA(variations,dataVariations);DATA(copy_variations,dataCopyVariations);
#undef DATA
    return 0;
}
