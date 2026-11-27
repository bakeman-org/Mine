// SPDX-License-Identifier: MIT -- original Mine CPU execution of public Core ML neural-network operations.
#include "MLNeural.hpp"
#include <cmath>
#include <algorithm>
#include <set>
#include <numeric>
namespace mine { namespace ml {
Tensor::Tensor(const Shape&s,bool materialize):shape(s){size_t n=elements(s);strides.resize(s.size());int64_t step=1;for(size_t i=s.size();i>0;i--){strides[i-1]=step;step*=s[i-1];}if(materialize)data=std::make_shared<std::vector<float>>(n);}
bool Tensor::contiguous()const{int64_t stride=1;for(size_t i=shape.size();i>0;i--){if(shape[i-1]>1&&strides[i-1]!=stride)return false;stride*=shape[i-1];}return true;}
size_t Tensor::index(size_t i)const{size_t result=offset;for(size_t j=shape.size();j>0;j--){result+=size_t((i%size_t(shape[j-1]))*strides[j-1]);i/=size_t(shape[j-1]);}return result;}
bool Feature::allows(const Shape&s)const{if(!enumerated.empty())return std::find(enumerated.begin(),enumerated.end(),s)!=enumerated.end();if(!ranges.empty()){if(s.size()!=ranges.size())return false;for(size_t i=0;i<s.size();i++)if(s[i]<ranges[i].first||(ranges[i].second>=0&&s[i]>ranges[i].second))return false;return true;}return shape.empty()||shape==s;}
Feature feature(const Message&m){Feature f;f.name=identifier(m,1);auto t=m.message(3);f.optional=t.number(1000)!=0;for(unsigned i=1;i<=8;i++)if(t.has(i)){require(f.type==0,"Multiple feature type alternatives");f.type=i;}
    require(f.type!=0,"Feature has no supported type");auto a=t.message(unsigned(f.type));
    if(f.type==5){f.dataType=a.number(2);require(f.dataType==65568||f.dataType==65600||f.dataType==65552||f.dataType==131104||f.dataType==131080,"Unsupported array data type",Error::Unsupported);f.shape=signedNumbers(a,1);if(!f.shape.empty())elements(f.shape);
        require(!(a.has(21)&&a.has(31)),"Ambiguous array shape flexibility");
        if(a.has(21)){auto enumerated=a.message(21);for(auto&v:enumerated.all(1)){require(v.wire==2,"Invalid enumerated shape");auto s=signedNumbers(Message(v.bytes),1);elements(s);f.enumerated.push_back(s);}require(!f.enumerated.empty(),"Empty enumerated shapes");if(f.shape.empty())f.shape=f.enumerated[0];}
        if(a.has(31)){auto ranged=a.message(31);for(auto&v:ranged.all(1)){require(v.wire==2,"Invalid shape range");Message range(v.bytes);int64_t lo=int64_t(range.number(1)),hi=int64_t(range.number(2));require(lo>0&&(hi<0||hi>=lo),"Invalid array dimension range");f.ranges.emplace_back(lo,hi);}require(!f.ranges.empty(),"Empty shape range");if(f.shape.empty())for(auto&range:f.ranges)f.shape.push_back(range.first);}
        require(f.shape.empty()||f.allows(f.shape),"Default array shape violates its constraint");
        if(a.has(41)){f.hasDefault=true;f.defaultValue=int32_t(a.number(41));}if(a.has(51)){f.hasDefault=true;f.defaultValue=a.real(51);}if(a.has(61)){f.hasDefault=true;auto*p=a.last(61);require(p->wire==1,"Invalid optional double");memcpy(&f.defaultValue,&p->integer,8);}
    }else if(f.type==4){f.imageWidth=int64_t(a.number(1));f.imageHeight=int64_t(a.number(2));f.imageSpace=int(a.number(3));require(f.imageWidth>0&&f.imageHeight>0,"Invalid image feature dimensions");require(!a.has(21)&&!a.has(31),"Flexible image dimensions are unsupported",Error::Unsupported);}
    else if(f.type==6){require(a.has(1)!=a.has(2),"Invalid dictionary key constraint");f.dictionaryKey=a.has(1)?1:3;}
    else require(f.type<=3,"Sequence/state features are unsupported",Error::Unsupported);
    return f;
}
static std::vector<std::string>names(const Message&m,unsigned k){std::vector<std::string>r;for(auto&f:m.all(k)){require(f.wire==2,"Invalid name wire");std::string s((const char*)f.bytes.data,f.bytes.size);require(!s.empty()&&s.find('\0')==std::string::npos,"Invalid blob name");r.push_back(s);}return r;}
static std::vector<int64_t>pair(const Message&p,unsigned k,int64_t fallback){auto v=signedNumbers(p,k);if(v.empty())v={fallback,fallback};require(v.size()==2&&v[0]>0&&v[1]>0,"Invalid spatial kernel/stride/dilation");return v;}
static void inputCount(const Layer&l,size_t n){require(l.inputs.size()==n,"Unexpected input arity at "+l.name);}
Plan::Plan(std::vector<uint8_t>bytes):raw(std::make_shared<std::vector<uint8_t>>(std::move(bytes))){
    require(!raw->empty()&&raw->size()<=maxFileBytes,"Empty or oversized model");Message m({raw->data(),raw->size()});spec=unsigned(m.number(1));require(spec>=1&&spec<=9,"Unsupported Core ML specification version",Error::Unsupported);
    require(m.has(500),"Only public neuralNetwork .mlmodel execution is supported; Espresso/MIL/classifiers require another backend",Error::Unsupported);
    for(auto&e:m.fields)if(e.first>=200&&e.first!=500)require(false,"Multiple/unsupported model type alternatives",Error::Unsupported);
    description=m.message(2);require(!description.has(20)&&!description.has(13),"Multifunction/stateful model is unsupported",Error::Unsupported);
    std::set<std::string>seen;
    for(auto&v:description.all(1)){require(v.wire==2,"Invalid input feature description");auto f=feature(Message(v.bytes));require(seen.insert(f.name).second,"Duplicate input feature");inputs.push_back(f);}
    seen.clear();for(auto&v:description.all(10)){require(v.wire==2,"Invalid output feature description");auto f=feature(Message(v.bytes));require(seen.insert(f.name).second,"Duplicate output feature");outputs.push_back(f);}
    require(!inputs.empty()&&!outputs.empty(),"Neural model needs described inputs and outputs");
    Message net=m.message(500);mapping=unsigned(net.number(5));require(mapping==1,"Legacy 5D input mapping is not supported by this exact-rank backend",Error::Unsupported);require(!net.has(2)&&!net.has(10),"Image preprocessing/training model requires another backend",Error::Unsupported);
    for(auto&v:net.all(1)){require(v.wire==2,"Invalid neural layer");Message lm(v.bytes);Layer l;l.name=lm.string(1);l.inputs=names(lm,2);l.outputs=names(lm,3);
        for(auto&e:lm.fields)if(e.first>=100){require(l.op==0,"Multiple layer operation alternatives");l.op=e.first;require(e.second.back().wire==2,"Invalid layer parameters");l.params=Message(e.second.back().bytes);}
        layers.push_back(std::move(l));
    }
    validate(true);
}
void Plan::validate(bool decodeWeights){
    require(spec>=1&&spec<=9&&mapping==1,"Unsupported compiled neural specification/mapping",Error::Unsupported);
    require(!inputs.empty()&&!outputs.empty(),"Neural model needs described inputs and outputs");
    for(auto&f:inputs){require(f.type==5,"CPU neural executor currently accepts multi-array inputs",Error::Unsupported);require(!f.optional||f.hasDefault,"Optional input without explicit scalar default is unsupported",Error::Unsupported);}
    for(auto&f:outputs)require(f.type==5,"CPU neural executor currently produces multi-arrays",Error::Unsupported);
    std::set<std::string>available;for(auto&f:inputs)require(available.insert(f.name).second,"Duplicate model input");
    for(auto&l:layers){
        require(!l.outputs.empty(),"Layer has no output");for(auto&name:l.inputs)require(available.count(name),"Unbound/forward blob: "+name);
        auto&p=l.params;
        switch(l.op){
        case 100:{require(l.inputs.size()==1||l.inputs.size()==2,"Convolution requires data and optional dynamic weights");require(l.outputs.size()==1,"Convolution has multiple outputs");require(!p.number(60),"Deconvolution is unsupported",Error::Unsupported);require(p.number(1)>0&&p.number(2)>0,"Convolution channels missing");auto k=pair(p,20,3);pair(p,30,1);pair(p,40,1);if(decodeWeights){l.w=weights(p.message(90));l.b=weights(p.message(91));}size_t expected=elements({int64_t(p.number(1)),int64_t(p.number(2)),k[0],k[1]});require(l.inputs.size()==2?l.w.empty():l.w.size()==expected,"Convolution weight count/alternative differs from declared shape");require(!p.number(70)||l.b.size()==p.number(1),"Convolution bias length differs from channels");break;}
        case 160:inputCount(l,1);require(!p.number(5)&&!p.number(6),"Dynamic/instance batch normalization is unsupported",Error::Unsupported);if(decodeWeights){l.gamma=weights(p.message(15));l.beta=weights(p.message(16));l.mean=weights(p.message(17));l.variance=weights(p.message(18));}require(p.number(1)>0&&l.gamma.size()==p.number(1)&&l.beta.size()==l.gamma.size()&&l.mean.size()==l.gamma.size()&&l.variance.size()==l.gamma.size(),"Batchnorm weight count mismatch");break;
        case 130:inputCount(l,1);require(p.fields.size()==1&&(p.has(10)||p.has(40)||p.has(50)),"Unsupported nonlinearity",Error::Unsupported);break;
        case 120:inputCount(l,1);require(p.number(1)<=2,"Unsupported pooling mode",Error::Unsupported);pair(p,10,3);pair(p,20,1);break;
        case 985:case 975:case 1120:case 1125:inputCount(l,1);break;
        case 320:require(!l.inputs.empty(),"Concatenation needs inputs");break;
        case 880:inputCount(l,2);break;
        case MILReshape:case MILCast:case MILPad:case MILSoftmax:inputCount(l,1);break;
        case MILMultiply:case MILMatmul:inputCount(l,2);break;
        case MILConcat:require(!l.inputs.empty(),"Concatenation needs inputs");break;
        case 1070:{inputCount(l,0);auto shape=signedNumbers(p,1);if(decodeWeights)l.w=weights(p.message(2));require(l.w.size()==elements(shape),"Constant data count differs from shape");l.constant=Tensor(shape);*l.constant.data=l.w;break;}
        default:throw Error(Error::Unsupported,"Unsupported neural layer operation "+std::to_string(l.op)+" at "+l.name);
        }
        if(l.op!=975)require(l.outputs.size()==1,"Unsupported layer output arity");else require(l.outputs.size()>=2,"Split needs multiple outputs");
        for(auto&name:l.outputs)available.insert(name);
    }
    require(!layers.empty(),"Neural network has no executable layers");std::set<std::string>seen;for(auto&f:outputs){require(seen.insert(f.name).second,"Duplicate output feature");require(available.count(f.name),"Unbound model output "+f.name);}
    bool fixed=true;std::unordered_map<std::string,Tensor>shapeInputs;
    for(auto&f:inputs){if(f.shape.empty()||!f.enumerated.empty()||!f.ranges.empty())fixed=false;else shapeInputs.emplace(f.name,Tensor(f.shape,false));}
    if(fixed){auto inferred=evaluate(shapeInputs,{},true);for(auto&f:outputs){auto shape=inferred.at(f.name).shape;require(f.allows(shape),"Declared output shape differs from graph");if(f.shape.empty())f.shape=shape;}}
}

// Mine Neural Plan v1 is our own little-endian IR, not Apple's mlmodelc format.
// It contains typed normalized attributes and decoded IEEE Float32 weights,
// never the source Model protobuf. Attribute trees adapt to the shared executor.
namespace {
constexpr size_t maxLayers = 16384;
constexpr size_t maxEntries = 4096;
constexpr size_t maxRank = 64;
constexpr size_t maxTextBytes = 1024 * 1024;
constexpr size_t maxAttributes = 1024 * 1024;
constexpr size_t headerBytes = 40;

struct PlanWriter {
    std::vector<uint8_t> bytes;
    size_t attributeBudget = maxAttributes;

    void room(size_t count) const {
        require(count <= Plan::maxFileBytes - bytes.size(), "Mine Neural Plan exceeds size limit");
    }
    void word(uint64_t value, unsigned width) {
        room(width);
        for (unsigned i = 0; i < width; ++i)
            bytes.push_back(uint8_t(value >> (8 * i)));
    }
    void u32(uint32_t value) { word(value, 4); }
    void u64(uint64_t value) { word(value, 8); }
    void count(size_t count, size_t limit = maxEntries) {
        require(count <= limit, "Too many entries in Mine Neural Plan");
        u32(uint32_t(count));
    }
    void text(const std::string &value) {
        count(value.size(), maxTextBytes);
        room(value.size());
        bytes.insert(bytes.end(), value.begin(), value.end());
    }
    void shape(const Shape &value) {
        count(value.size(), maxRank);
        for (auto dimension : value)
            u64(uint64_t(dimension));
    }
    void floats(const std::vector<float> &values) {
        u64(values.size());
        require(values.size() <= (Plan::maxFileBytes - bytes.size()) / 4,
                "Compiled weights exceed size limit");
        for (float value : values) {
            uint32_t bits;
            memcpy(&bits, &value, 4);
            u32(bits);
        }
    }
    void names(const std::vector<std::string> &values) {
        count(values.size());
        for (const auto &value : values)
            text(value);
    }
};
struct PlanReader {
    Span bytes;
    size_t pos = 0;
    size_t attributeBudget = maxAttributes;

    size_t left() const { return bytes.size - pos; }
    uint64_t word(unsigned width) {
        require(width <= left(), "Truncated Mine Neural Plan");
        uint64_t value = 0;
        for (unsigned i = 0; i < width; ++i)
            value |= uint64_t(bytes.data[pos++]) << (8 * i);
        return value;
    }
    uint32_t u32() { return uint32_t(word(4)); }
    uint64_t u64() { return word(8); }
    size_t count(size_t width, size_t limit = maxEntries) {
        uint32_t value = u32();
        require(value <= limit && value <= left() / width, "Invalid Mine Neural Plan count");
        return value;
    }
    std::string text() {
        auto length = count(1, maxTextBytes);
        std::string value((const char *)bytes.data + pos, length);
        pos += length;
        return value;
    }
    std::string name() {
        auto value = text();
        require(!value.empty() && value.find('\0') == std::string::npos,
                "Invalid compiled feature/blob name");
        return value;
    }
    Shape shape() {
        auto rank = count(8, maxRank);
        Shape value;
        for (size_t i = 0; i < rank; ++i)
            value.push_back(int64_t(u64()));
        elements(value);
        return value;
    }
    std::vector<float> floats() {
        auto count = u64();
        require(count <= left() / 4, "Invalid compiled weight count");
        std::vector<float> values(size_t(count), 0.f);
        for (auto &value : values) {
            auto bits = u32();
            memcpy(&value, &bits, 4);
        }
        return values;
    }
    std::vector<std::string> names() {
        auto length = count(4);
        std::vector<std::string> values;
        for (size_t i = 0; i < length; ++i)
            values.push_back(name());
        return values;
    }
};
static uint64_t planChecksum(Span b) {
    uint64_t h = 14695981039346656037ULL;
    for (size_t i = 0; i < b.size; i++) {
        h ^= b.data[i];
        h *= 1099511628211ULL;
    }
    return h;
}
struct Attribute {
    unsigned tag = 0, kind = 0;
    uint64_t value = 0;
    std::string text;
    std::vector<Attribute> children;
};
using Attributes = std::vector<Attribute>;
static void integers(Attributes &a, const Message &p, std::initializer_list<unsigned> tags) {
    for (auto t : tags)
        if (p.has(t)) {
            Attribute n;
            n.tag = t;
            n.kind = 1;
            n.value = p.number(t);
            a.push_back(std::move(n));
        }
}
static void numbers(Attributes &a, const Message &p, unsigned tag) {
    for (auto v : p.numbers(tag)) {
        Attribute n;
        n.tag = tag;
        n.kind = 1;
        n.value = v;
        a.push_back(std::move(n));
    }
}
static void strings(Attributes &a, const Message &p, std::initializer_list<unsigned> tags) {
    for (auto t : tags)
        if (p.has(t)) {
            Attribute n;
            n.tag = t;
            n.kind = 3;
            n.text = p.string(t);
            a.push_back(std::move(n));
        }
}
static void nested(Attributes &a, unsigned t, Attributes child) {
    Attribute n;
    n.tag = t;
    n.kind = 4;
    n.children = std::move(child);
    a.push_back(std::move(n));
}
static void padding(Attributes &a, const Message &p, unsigned valid, unsigned same, unsigned complete = 0) {
    if (p.has(valid)) {
        Attributes edgeList;
        auto border = p.message(valid).message(1);
        for (auto &field : border.all(10)) {
            require(field.wire == 2, "Invalid padding edge");
            Attributes edge;
            integers(edge, Message(field.bytes), {1, 2});
            nested(edgeList, 10, std::move(edge));
        }
        Attributes validAttrs;
        nested(validAttrs, 1, std::move(edgeList));
        nested(a, valid, std::move(validAttrs));
    }
    if (p.has(same)) {
        Attributes v;
        integers(v, p.message(same), {1});
        nested(a, same, std::move(v));
    }
    if (complete && p.has(complete)) {
        Attributes v;
        numbers(v, p.message(complete), 10);
        nested(a, complete, std::move(v));
    }
}
static Attributes normalized(const Layer &l) {
    Attributes a;
    auto &p = l.params;
    switch (l.op) {
    case 100:
        integers(a, p, {1, 2, 10, 60, 70});
        for (auto tag : {20u, 30u, 40u, 100u})
            numbers(a, p, tag);
        padding(a, p, 50, 51);
        break;
    case 160:
        integers(a, p, {1, 5, 6});
        if (p.has(10)) {
            auto *f = p.last(10);
            require(f->wire == 5, "Invalid batchnorm epsilon");
            Attribute n;
            n.tag = 10;
            n.kind = 2;
            n.value = f->integer;
            a.push_back(std::move(n));
        }
        break;
    case 130:
        if (p.has(10)) nested(a,10,{});
        else if (p.has(40)) nested(a,40,{});
        else {
            Attributes values;
            Message settings=p.message(50);
            if (const Field *field = settings.last(1)) {
                Attribute alpha;
                alpha.tag=1; alpha.kind=2; alpha.value=field->integer;
                values.push_back(std::move(alpha));
            }
            nested(a,50,std::move(values));
        }
        break;
    case 120:
        integers(a, p, {1, 50, 60});
        numbers(a, p, 10);
        numbers(a, p, 20);
        padding(a, p, 30, 31, 32);
        break;
    case 985:
    case 1125:
    case 1070:
        numbers(a, p, 1);
        break;
    case 1120:
        numbers(a, p, 1);
        integers(a, p, {2});
        break;
    case 975:
        integers(a, p, {1, 2});
        numbers(a, p, 3);
        break;
    case 320:
        integers(a, p, {100});
        break;
    case 880:
        break;
    case MILReshape:case MILCast:case MILMultiply:case MILPad:case MILMatmul:case MILSoftmax:case MILConcat:
        for (auto &entry : p.fields) for (const Field &field : entry.second) {
            require(field.wire==0 || field.wire==5,"Invalid MIL instruction attribute");
            Attribute value;
            value.tag=entry.first; value.kind=field.wire==0 ? 1 : 2; value.value=field.integer;
            a.push_back(std::move(value));
        }
        break;
    default:
        throw Error(Error::Unsupported, "Unsupported Mine Neural Plan operation");
    }
    return a;
}
static Attributes normalizedDescription(const Message &d) {
    Attributes a;
    strings(a, d, {11, 12});
    if (d.has(100)) {
        auto m = d.message(100);
        Attributes meta;
        strings(meta, m, {1, 2, 3, 4});
        for (auto &f : m.all(100)) {
            require(f.wire == 2, "Invalid metadata entry");
            Attributes entry;
            strings(entry, Message(f.bytes), {1, 2});
            nested(meta, 100, std::move(entry));
        }
        nested(a, 100, std::move(meta));
    }
    return a;
}
static void writeAttrs(PlanWriter &w, const Attributes &a) {
    w.count(a.size(), w.attributeBudget < maxEntries ? w.attributeBudget : maxEntries);
    w.attributeBudget -= a.size();
    for (auto &f : a) {
        w.u32(f.tag);
        w.u32(f.kind);
        switch (f.kind) {
        case 1:
            w.u64(f.value);
            break;
        case 2:
            w.u32(uint32_t(f.value));
            break;
        case 3:
            w.text(f.text);
            break;
        case 4:
            writeAttrs(w, f.children);
            break;
        default:
            throw Error(Error::Format, "Invalid compiled attribute kind");
        }
    }
}
static Attributes readAttrs(PlanReader &r, unsigned depth = 0) {
    require(depth <= 8, "Compiled attribute depth exceeds schema");
    Attributes a;
    auto count = r.count(8, r.attributeBudget < maxEntries ? r.attributeBudget : maxEntries);
    r.attributeBudget -= count;
    for (size_t i = 0; i < count; i++) {
        Attribute f;
        f.tag = r.u32();
        f.kind = r.u32();
        require(f.tag > 0 && f.tag <= 0x1fffffff, "Invalid compiled attribute tag");
        switch (f.kind) {
        case 1:
            f.value = r.u64();
            break;
        case 2:
            f.value = r.u32();
            break;
        case 3:
            f.text = r.text();
            break;
        case 4:
            f.children = readAttrs(r, depth + 1);
            break;
        default:
            throw Error(Error::Format, "Unknown compiled attribute kind");
        }
        a.push_back(std::move(f));
    }
    return a;
}
static void protoVarint(std::vector<uint8_t> &out, uint64_t n) {
    while (n > 127) {
        out.push_back(uint8_t(n) | 128);
        n >>= 7;
    }
    out.push_back(uint8_t(n));
}
static std::vector<uint8_t> executorAttrs(const Attributes &a) {
    std::vector<uint8_t> out;
    for (auto &f : a) {
        unsigned wire = f.kind == 1 ? 0 : f.kind == 2 ? 5 : 2;
        protoVarint(out, (uint64_t(f.tag) << 3) | wire);
        if (f.kind == 1)
            protoVarint(out, f.value);
        else if (f.kind == 2) {
            for (unsigned i = 0; i < 4; i++)
                out.push_back(uint8_t(f.value >> (i * 8)));
        } else {
            std::vector<uint8_t> value;
            if (f.kind == 3)
                value.assign(f.text.begin(), f.text.end());
            else
                value = executorAttrs(f.children);
            protoVarint(out, value.size());
            out.insert(out.end(), value.begin(), value.end());
        }
    }
    return out;
}
static std::vector<uint8_t> attributeBytes(const Attributes &a) {
    PlanWriter w;
    writeAttrs(w, a);
    return std::move(w.bytes);
}
static void writeFeature(PlanWriter &w, const Feature &f) {
    w.text(f.name);
    w.u32(f.type);
    w.u32(f.optional);
    w.u64(f.dataType);
    w.shape(f.shape);
    w.count(f.enumerated.size());
    for (auto &s : f.enumerated)
        w.shape(s);
    w.count(f.ranges.size(), maxRank);
    for (auto &r : f.ranges) {
        w.u64(uint64_t(r.first));
        w.u64(uint64_t(r.second));
    }
    w.u32(f.hasDefault);
    uint64_t bits;
    memcpy(&bits, &f.defaultValue, 8);
    w.u64(bits);
}
static Feature readFeature(PlanReader &r) {
    Feature f;
    f.name = r.name();
    f.type = int(r.u32());
    auto optional = r.u32();
    require(optional <= 1, "Invalid compiled optional flag");
    f.optional = optional;
    f.dataType = r.u64();
    require(f.type == 5 && (f.dataType == 65568 || f.dataType == 65600 || f.dataType == 65552 ||
                            f.dataType == 131104 || f.dataType == 131080),
            "Unsupported compiled array feature", Error::Unsupported);
    f.shape = r.shape();
    auto enumerated = r.count(4);
    for (size_t i = 0; i < enumerated; i++) {
        auto s = r.shape();
        f.enumerated.push_back(std::move(s));
    }
    auto ranges = r.count(16, maxRank);
    for (size_t i = 0; i < ranges; i++) {
        int64_t lo = int64_t(r.u64()), hi = int64_t(r.u64());
        require(lo > 0 && (hi < 0 || hi >= lo), "Invalid compiled shape range");
        f.ranges.emplace_back(lo, hi);
    }
    require(f.enumerated.empty() || f.ranges.empty(), "Ambiguous compiled shape constraints");
    auto defaults = r.u32();
    require(defaults <= 1, "Invalid compiled default flag");
    f.hasDefault = defaults;
    uint64_t bits = r.u64();
    memcpy(&f.defaultValue, &bits, 8);
    require(f.shape.empty() || f.allows(f.shape), "Compiled default shape violates its constraint");
    return f;
}
static const uint8_t planMagic[16] = {'M', 'i', 'n', 'e', 'N', 'e', 'u', 'r',
                                      'a', 'l', 'P', 'l', 'a', 'n', 0,   0};
} // namespace
Message Plan::ownAttributes(std::vector<uint8_t> b) {
    auto storage = std::make_shared<std::vector<uint8_t>>(std::move(b));
    Message m({storage->data(), storage->size()});
    ownedAttributes.push_back(std::move(storage));
    return m;
}
bool Plan::isCompiled(Span bytes) {
    return bytes.size >= sizeof(planMagic) && memcmp(bytes.data, planMagic, sizeof(planMagic)) == 0;
}
std::vector<std::vector<Shape>> Plan::inferShapes() const {
    std::unordered_map<std::string, Tensor> inputsByName;
    for (const auto &feature : inputs) {
        require(!feature.shape.empty(), "Compiling requires a described default input shape",
                Error::Unsupported);
        inputsByName.emplace(feature.name, Tensor(feature.shape, false));
    }
    std::vector<std::vector<Shape>> shapes;
    evaluate(
        inputsByName,
        [&](const Layer &, const std::vector<Tensor> &outputs) {
            std::vector<Shape> layerShapes;
            for (const auto &tensor : outputs)
                layerShapes.push_back(tensor.shape);
            shapes.push_back(std::move(layerShapes));
        },
        true);
    return shapes;
}
std::vector<uint8_t> Plan::compiled() const {
    auto shapes = inferShapes();
    PlanWriter writer;
    writer.bytes.insert(writer.bytes.end(), planMagic, planMagic + sizeof(planMagic));
    writer.u32(1); // format version
    writer.u32(1); // exact-rank Float32 CPU execution
    writer.u64(0); // payload length, filled below
    writer.u64(0); // payload checksum, filled below
    writer.u32(spec);
    writer.u32(mapping);
    writeAttrs(writer, normalizedDescription(description));
    writer.count(inputs.size());
    for (const auto &feature : inputs)
        writeFeature(writer, feature);
    writer.count(outputs.size());
    for (const auto &feature : outputs)
        writeFeature(writer, feature);
    writer.count(layers.size(), maxLayers);
    for (size_t i = 0; i < layers.size(); ++i) {
        const auto &layer = layers[i];
        writer.text(layer.name);
        writer.u32(layer.op);
        writer.names(layer.inputs);
        writer.names(layer.outputs);
        writeAttrs(writer, normalized(layer));
        writer.count(shapes[i].size());
        for (const auto &shape : shapes[i])
            writer.shape(shape);
        for (const auto *values :
             {&layer.w, &layer.b, &layer.gamma, &layer.beta, &layer.mean, &layer.variance})
            writer.floats(*values);
    }
    Span payload{writer.bytes.data() + headerBytes, writer.bytes.size() - headerBytes};
    uint64_t checksum = planChecksum(payload);
    for (unsigned i = 0; i < 8; ++i) {
        writer.bytes[24 + i] = uint8_t(uint64_t(payload.size) >> (8 * i));
        writer.bytes[32 + i] = uint8_t(checksum >> (8 * i));
    }
    return std::move(writer.bytes);
}
std::shared_ptr<Plan> Plan::fromCompiled(Span bytes) {
    require(bytes.size >= headerBytes && bytes.size <= maxFileBytes && isCompiled(bytes),
            "Not a Mine Neural Plan; Apple Espresso/MIL compiled models remain unsupported",
            Error::Unsupported);
    PlanReader header{{bytes.data + 16, bytes.size - 16}};
    require(header.u32() == 1, "Unsupported Mine Neural Plan version", Error::Unsupported);
    require(header.u32() == 1, "Unsupported Mine Neural Plan execution flags", Error::Unsupported);
    auto size = header.u64(), checksum = header.u64();
    require(size == bytes.size - headerBytes, "Mine Neural Plan length mismatch");
    Span payload{bytes.data + headerBytes, bytes.size - headerBytes};
    require(planChecksum(payload) == checksum, "Mine Neural Plan checksum mismatch");
    PlanReader r{payload};
    auto p = std::shared_ptr<Plan>(new Plan);
    p->spec = r.u32();
    p->mapping = r.u32();
    auto d = readAttrs(r);
    p->description = p->ownAttributes(executorAttrs(d));
    require(attributeBytes(d) == attributeBytes(normalizedDescription(p->description)),
            "Invalid compiled description fields");
    auto inputs = r.count(4);
    for (size_t i = 0; i < inputs; i++)
        p->inputs.push_back(readFeature(r));
    auto outputs = r.count(4);
    for (size_t i = 0; i < outputs; i++)
        p->outputs.push_back(readFeature(r));
    std::vector<std::vector<Shape>> storedShapes;
    auto layers = r.count(4, maxLayers);
    for (size_t i = 0; i < layers; i++) {
        Layer l;
        l.name = r.text();
        l.op = r.u32();
        l.inputs = r.names();
        l.outputs = r.names();
        auto attrs = readAttrs(r);
        l.params = p->ownAttributes(executorAttrs(attrs));
        require(attributeBytes(attrs) == attributeBytes(normalized(l)),
                "Invalid compiled operation attributes");
        auto count = r.count(4);
        std::vector<Shape> s;
        for (size_t j = 0; j < count; j++) {
            s.push_back(r.shape());
        }
        storedShapes.push_back(std::move(s));
        l.w = r.floats();
        l.b = r.floats();
        l.gamma = r.floats();
        l.beta = r.floats();
        l.mean = r.floats();
        l.variance = r.floats();
        p->layers.push_back(std::move(l));
    }
    require(r.left() == 0, "Trailing data in Mine Neural Plan");
    p->validate(false);
    require(p->inferShapes() == storedShapes, "Compiled inferred shapes differ from validated graph");
    return p;
}

struct Spatial {int64_t top=0,bottom=0,left=0,right=0,h=0,w=0;};
static int64_t narrow(__int128 n){require(n>=0&&n<=std::numeric_limits<int64_t>::max(),"Spatial dimension overflow",Error::Input);return int64_t(n);}
static Spatial spatial(const Message&p,unsigned valid,unsigned same,unsigned complete,int64_t h,int64_t w,int64_t kh,int64_t kw,int64_t sh,int64_t sw){
    Spatial o;require(unsigned(p.has(valid))+unsigned(p.has(same))+(complete?unsigned(p.has(complete)):0)<=1,"Ambiguous padding");
    if(p.has(same)){
        o.h=(h-1)/sh+1;o.w=(w-1)/sw+1;int64_t ph=std::max<int64_t>(0,narrow((__int128)(o.h-1)*sh+kh)-h),pw=std::max<int64_t>(0,narrow((__int128)(o.w-1)*sw+kw)-w);bool before=p.message(same).number(1)==1;
        o.top=before?(ph+1)/2:ph/2;o.bottom=ph-o.top;o.left=before?(pw+1)/2:pw/2;o.right=pw-o.left;return o;
    }
    if(p.has(valid)){
        auto b=p.message(valid).message(1);auto&edges=b.all(10);require(edges.empty()||edges.size()==2,"Padding must have H/W edges");
        if(!edges.empty()){Message y(edges[0].bytes),x(edges[1].bytes);o.top=narrow(y.number(1));o.bottom=narrow(y.number(2));o.left=narrow(x.number(1));o.right=narrow(x.number(2));}
    }else if(complete&&p.has(complete)){
        auto pad=p.message(complete).numbers(10);require(pad.empty()||pad.size()==2,"Invalid complete pooling padding");if(!pad.empty()){o.top=o.bottom=narrow(pad[0]);o.left=o.right=narrow(pad[1]);}
    }
    int64_t nh=narrow((__int128)h+o.top+o.bottom),nw=narrow((__int128)w+o.left+o.right);require(nh>=kh&&nw>=kw,"Kernel larger than padded input",Error::Input);
    bool ceil=complete&&p.has(complete);o.h=narrow(((__int128)nh-kh+(ceil?sh-1:0))/sh+1);o.w=narrow(((__int128)nw-kw+(ceil?sw-1:0))/sw+1);
    if(ceil){if((o.top||o.bottom)&&(__int128)(o.h-1)*sh>=h+o.top)o.h--;if((o.left||o.right)&&(__int128)(o.w-1)*sw>=w+o.left)o.w--;}
    require(o.h>0&&o.w>0,"Empty spatial output",Error::Input);return o;
}
static size_t leadingOffset(const Tensor&t,size_t batch,size_t leading){size_t result=t.offset;for(size_t i=leading;i>0;i--){result+=(batch%size_t(t.shape[i-1]))*size_t(t.strides[i-1]);batch/=size_t(t.shape[i-1]);}return result;}
static Tensor convolution(const Layer&l,const std::vector<Tensor>&in,bool values){
    auto&x=in[0];auto&p=l.params;size_t rank=x.shape.size();require(rank>=4,"Convolution input needs rank >=4",Error::Input);auto k=pair(p,20,3),s=pair(p,30,1),d=pair(p,40,1);int64_t oc=int64_t(p.number(1)),kc=int64_t(p.number(2)),groups=int64_t(p.number(10,1));if(!groups)groups=1;
    require(groups>0&&oc>0&&kc>0&&oc%groups==0&&x.shape[rank-3]==(__int128)kc*groups,"Convolution group/channel mismatch",Error::Input);
    if(in.size()==2)require(in[1].shape==Shape({oc,kc,k[0],k[1]}),"Dynamic convolution kernel shape mismatch",Error::Input);
    int64_t eh=narrow((__int128)(k[0]-1)*d[0]+1),ew=narrow((__int128)(k[1]-1)*d[1]+1),h=x.shape[rank-2],w=x.shape[rank-1];auto pad=spatial(p,50,51,0,h,w,eh,ew,s[0],s[1]);
    Shape shape=x.shape;shape[rank-3]=oc;shape[rank-2]=pad.h;shape[rank-1]=pad.w;Tensor y(shape,values);if(!values)return y;
    std::vector<float>dynamic;const float*weight=l.w.data();if(in.size()==2){dynamic.resize(in[1].count());for(size_t i=0;i<dynamic.size();i++)dynamic[i]=in[1].at(i);weight=dynamic.data();}
    size_t batches=x.count()/size_t(x.shape[rank-3]*h*w),area=size_t(pad.h*pad.w);int64_t ic=x.shape[rank-3],outGroup=oc/groups;
    for(size_t batch=0;batch<batches;batch++)for(int64_t out=0;out<oc;out++){
        float*dest=y.ptr()+(batch*size_t(oc)+size_t(out))*area;std::fill(dest,dest+area,p.number(70)?l.b[size_t(out)]:0.0f);int64_t group=out/outGroup;
        for(int64_t channel=0;channel<kc;channel++)for(int64_t ky=0;ky<k[0];ky++)for(int64_t kx=0;kx<k[1];kx++){
            float factor=weight[((out*kc+channel)*k[0]+ky)*k[1]+kx];
            const float*base=x.data->data()+leadingOffset(x,batch,rank-3)+size_t((group*kc+channel)*x.strides[rank-3]);
            for(int64_t oy=0;oy<pad.h;oy++){int64_t iy=oy*s[0]+ky*d[0]-pad.top;if(iy<0||iy>=h)continue;const float*row=base+iy*x.strides[rank-2];float*outrow=dest+oy*pad.w;
                int64_t begin=std::max<int64_t>(0,(pad.left-kx*d[1]+s[1]-1)/s[1]),right=w-1+pad.left-kx*d[1],end=right<0?0:std::min<int64_t>(pad.w,right/s[1]+1);
                for(int64_t ox=begin;ox<end;ox++)outrow[ox]+=factor*row[(ox*s[1]+kx*d[1]-pad.left)*x.strides[rank-1]];
            }
        }
    }
    return y;
}
std::vector<Tensor>execute(const Layer&l,const std::vector<Tensor>&in){
    bool values=true;for(auto&x:in)values=values&&bool(x.data);auto&p=l.params;
    if(l.op==1070)return{l.constant};
    if(l.op==100)return{convolution(l,in,values)};
    require(!in.empty(),"Operation has no tensor input",Error::Input);auto&x=in[0];size_t rank=x.shape.size();
    if(l.op==985){auto axes=p.numbers(1);require(axes.size()==rank,"Transpose rank mismatch",Error::Input);std::vector<bool>seen(rank);Tensor y=x;for(size_t i=0;i<rank;i++){require(axes[i]<rank&&!seen[axes[i]],"Invalid transpose permutation",Error::Input);seen[axes[i]]=true;y.shape[i]=x.shape[axes[i]];y.strides[i]=x.strides[axes[i]];}return{y};}
    if(l.op==1120||l.op==1125){
        std::set<int>axes;auto raw=signedNumbers(p,1);size_t outputRank=l.op==1125?rank+raw.size():rank;
        if(l.op==1120&&p.number(2)){for(size_t i=0;i<rank;i++)if(x.shape[i]==1)axes.insert(int(i));}
        else for(auto value:raw)require(axes.insert(axis(value,outputRank)).second,"Duplicate reshape axis",Error::Input);
        Tensor y=x;y.shape.clear();y.strides.clear();
        if(l.op==1120){for(size_t i=0;i<rank;i++){if(axes.count(int(i)))require(x.shape[i]==1,"Squeeze dimension is not one",Error::Input);else{y.shape.push_back(x.shape[i]);y.strides.push_back(x.strides[i]);}}if(y.shape.empty()){y.shape={1};y.strides={1};}}
        else{size_t source=0;for(size_t i=0;i<outputRank;i++){if(axes.count(int(i))){y.shape.push_back(1);y.strides.push_back(0);}else{y.shape.push_back(x.shape[source]);y.strides.push_back(x.strides[source++]);}}}
        return{y};
    }
    if(l.op==975){int a=axis(int64_t(p.number(1)),rank);auto sizes=signedNumbers(p,3);if(sizes.empty()){auto count=p.number(2);require(count==l.outputs.size()&&count>=2&&x.shape[a]%int64_t(count)==0,"Unequal uniform split",Error::Input);sizes.assign(size_t(count),x.shape[a]/int64_t(count));}
        require(sizes.size()==l.outputs.size(),"Split output count mismatch",Error::Input);int64_t total=0;std::vector<Tensor>out;for(auto count:sizes){require(count>0&&total<=x.shape[a]-count,"Invalid split sizes",Error::Input);Tensor y=x;y.shape[a]=count;y.offset+=size_t(total*x.strides[a]);total+=count;out.push_back(y);}require(total==x.shape[a],"Split does not consume input axis",Error::Input);return out;}
    if(l.op==320){int a=axis(p.number(100)?-5:-3,rank);Shape shape=x.shape;shape[a]=0;for(auto&t:in){require(t.shape.size()==rank,"Concat rank mismatch",Error::Input);for(size_t i=0;i<rank;i++)if(int(i)!=a)require(t.shape[i]==x.shape[i],"Concat dimensions mismatch",Error::Input);shape[a]=narrow((__int128)shape[a]+t.shape[a]);}
        Tensor y(shape,values);if(values){size_t outer=1,inner=1,dest=0;for(int i=0;i<a;i++)outer*=size_t(shape[i]);for(size_t i=a+1;i<rank;i++)inner*=size_t(shape[i]);for(size_t b=0;b<outer;b++)for(auto&t:in){size_t block=size_t(t.shape[a])*inner;for(size_t j=0;j<block;j++)y.ptr()[dest++]=t.at(b*block+j);}}return{y};}
    if(l.op==880){auto&b=in[1];size_t n=std::max(rank,b.shape.size());Shape shape(n,1);for(size_t i=0;i<n;i++){int64_t da=i<n-rank?1:x.shape[i-(n-rank)],db=i<n-b.shape.size()?1:b.shape[i-(n-b.shape.size())];require(da==db||da==1||db==1,"Broadcast dimensions mismatch",Error::Input);shape[i]=std::max(da,db);}Tensor y(shape,values);
        if(values)for(size_t flat=0;flat<y.count();flat++){size_t left=x.offset,right=b.offset,q=flat;for(size_t i=n;i>0;i--){size_t c=q%size_t(shape[i-1]);q/=size_t(shape[i-1]);if(i>n-rank&&x.shape[i-1-(n-rank)]!=1)left+=c*size_t(x.strides[i-1-(n-rank)]);if(i>n-b.shape.size()&&b.shape[i-1-(n-b.shape.size())]!=1)right+=c*size_t(b.strides[i-1-(n-b.shape.size())]);}y.ptr()[flat]=(*x.data)[left]+(*b.data)[right];}return{y};}
    if(l.op==130){
        Tensor y(x.shape,values);
        if(values)for(size_t i=0;i<x.count();++i){
            float value=x.at(i);
            if(p.has(40))value=value>=0 ? 1/(1+std::exp(-value)) : std::exp(value)/(1+std::exp(value));
            else if(p.has(50))value=value>=0 ? value : p.message(50).real(1,1)*std::expm1(value);
            else value=std::max(value,0.0f);
            y.ptr()[i]=value;
        }
        return{y};
    }
    if(l.op==160){require(rank>=3&&x.shape[rank-3]==int64_t(l.gamma.size()),"Batchnorm channel/rank mismatch",Error::Input);Tensor y(x.shape,values);float epsilon=p.real(10,1e-5f);if(epsilon==0)epsilon=1e-5f;require(epsilon>0,"Invalid batchnorm epsilon");size_t spatial=size_t(x.shape[rank-2]*x.shape[rank-1]),channels=l.gamma.size();
        if(values){std::vector<float>factor(channels);for(size_t c=0;c<channels;c++){require(l.variance[c]+epsilon>0,"Nonpositive batchnorm variance+epsilon denominator");factor[c]=l.gamma[c]/std::sqrt(l.variance[c]+epsilon);}bool direct=x.contiguous();for(size_t i=0;i<x.count();i++){size_t c=(i/spatial)%channels;y.ptr()[i]=((direct?x.ptr()[i]:x.at(i))-l.mean[c])*factor[c]+l.beta[c];}}return{y};}
    if(l.op==120){require(rank>=4,"Pooling input needs rank >=4",Error::Input);int64_t h=x.shape[rank-2],w=x.shape[rank-1];auto k=p.number(60)?Shape{h,w}:pair(p,10,3),s=pair(p,20,1);auto pad=spatial(p,30,31,32,h,w,k[0],k[1],s[0],s[1]);Shape shape=x.shape;shape[rank-2]=pad.h;shape[rank-1]=pad.w;Tensor y(shape,values);
        if(values){size_t planes=x.count()/size_t(h*w);unsigned mode=unsigned(p.number(1));for(size_t plane=0;plane<planes;plane++)for(int64_t oy=0;oy<pad.h;oy++)for(int64_t ox=0;ox<pad.w;ox++){float sum=mode==0?-std::numeric_limits<float>::infinity():0;size_t count=0;
            for(int64_t ky=0;ky<k[0];ky++)for(int64_t kx=0;kx<k[1];kx++){int64_t iy=oy*s[0]+ky-pad.top,ix=ox*s[1]+kx-pad.left;bool inside=iy>=0&&iy<h&&ix>=0&&ix<w;if(inside){float v=x.at(plane*size_t(h*w)+size_t(iy*w+ix));sum=mode==0?std::max(sum,v):sum+(mode==2?v*v:v);count++;}else if(!p.number(50))count++;}
            y.ptr()[(plane*size_t(pad.h)+size_t(oy))*size_t(pad.w)+size_t(ox)]=mode==1?(count?sum/float(count):0):mode==2?std::sqrt(sum):sum;
        }}return{y};}
    return executeMIL(l,in);
}
std::unordered_map<std::string,Tensor>Plan::predict(const std::unordered_map<std::string,Tensor>&given,const std::function<void(const Layer&,const std::vector<Tensor>&)>&trace)const{
    return evaluate(given, trace, false);
}
std::unordered_map<std::string, Tensor> Plan::evaluate(
    const std::unordered_map<std::string, Tensor> &given,
    const std::function<void(const Layer &, const std::vector<Tensor> &)> &trace,
    bool shapesOnly) const {
    std::unordered_map<std::string,Tensor>values;std::unordered_map<std::string,size_t>uses;std::set<std::string>keep;for(auto&f:outputs)keep.insert(f.name);for(auto&l:layers)for(auto&name:l.inputs)uses[name]++;
    for(auto&f:inputs){auto it=given.find(f.name);if(it!=given.end()){require(f.allows(it->second.shape),"Input shape violates constraint: "+f.name,Error::Input);values[f.name]=it->second;}else{require(f.optional&&f.hasDefault&&!f.shape.empty(),"Missing input feature: "+f.name,Error::Input);Tensor value(f.shape);std::fill(value.ptr(),value.ptr()+value.count(),float(f.defaultValue));values[f.name]=value;}}
    for(auto&l:layers){std::vector<Tensor>in;for(auto&name:l.inputs){auto it=values.find(name);require(it!=values.end(),"Missing intermediate: "+name,Error::Execution);in.push_back(it->second);}std::vector<Tensor>out;try{out=execute(l,in);}catch(const Error&e){throw Error(e.kind,l.name+": "+e.what());}require(out.size()==l.outputs.size(),"Execution output arity mismatch",Error::Execution);if(shapesOnly)for(auto&t:out)t.data.reset();if(trace)trace(l,out);for(size_t i=0;i<out.size();i++)values[l.outputs[i]]=out[i];for(auto&name:l.inputs)if(--uses[name]==0&&!keep.count(name))values.erase(name);}
    std::unordered_map<std::string,Tensor>result;for(auto&f:outputs){auto i=values.find(f.name);require(i!=values.end()&&f.allows(i->second.shape),"Invalid computed output "+f.name,Error::Execution);result.emplace(f.name,i->second);}return result;
}
}}
