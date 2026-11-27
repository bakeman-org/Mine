// SPDX-License-Identifier: MIT -- own CPU tensor and executable neural-network plan.
#pragma once
#include "MLProto.hpp"
#include <memory>
#include <unordered_map>
#include <functional>
namespace mine { namespace ml {
enum MILOperation : unsigned {
    MILReshape=0x10000, MILCast, MILMultiply, MILPad, MILMatmul, MILSoftmax, MILConcat
};
struct Tensor {
    Shape shape,strides;size_t offset=0;std::shared_ptr<std::vector<float>>data;
    Tensor()=default;explicit Tensor(const Shape&,bool materialize=true);
    size_t count()const{return elements(shape);}
    bool contiguous()const;
    size_t index(size_t)const;
    float at(size_t i)const{return(*data)[index(i)];}
    float*ptr(){return data->data()+offset;}const float*ptr()const{return data->data()+offset;}
};
struct Feature {
    std::string name;int type=0;bool optional=false;uint64_t dataType=0;
    Shape shape;std::vector<Shape>enumerated;std::vector<std::pair<int64_t,int64_t>>ranges;
    int64_t imageWidth=0,imageHeight=0;int imageSpace=0,dictionaryKey=0;
    bool hasDefault=false;double defaultValue=0;
    bool allows(const Shape&)const;
};
struct Layer {
    std::string name;std::vector<std::string>inputs,outputs;unsigned op=0;Message params;
    std::vector<float>w,b,gamma,beta,mean,variance;Tensor constant;
};
class Plan {
public:
    std::shared_ptr<std::vector<uint8_t>>raw;Message description;
    std::vector<Feature>inputs,outputs;std::vector<Layer>layers;unsigned spec=0,mapping=0;
    explicit Plan(std::vector<uint8_t>);
    static constexpr size_t maxFileBytes = 256 * 1024 * 1024;
    static bool isCompiled(Span);
    std::vector<uint8_t> compiled() const;
    static std::shared_ptr<Plan> fromCompiled(Span);
    static std::shared_ptr<Plan> fromMIL(const std::string &path, const std::string &function = "", std::string *resolvedFunction = nullptr);
    std::unordered_map<std::string,Tensor>predict(const std::unordered_map<std::string,Tensor>&,
      const std::function<void(const Layer&,const std::vector<Tensor>&)>&trace={})const;
private:
    friend class MILParser;
    Plan()=default;
    std::vector<std::shared_ptr<std::vector<uint8_t>>> ownedAttributes;
    Message ownAttributes(std::vector<uint8_t>);
    void validate(bool decodeWeights);
    std::vector<std::vector<Shape>> inferShapes() const;
    std::unordered_map<std::string, Tensor> evaluate(
        const std::unordered_map<std::string, Tensor> &,
        const std::function<void(const Layer &, const std::vector<Tensor> &)> &,
        bool shapesOnly) const;
};
std::vector<Tensor>execute(const Layer&,const std::vector<Tensor>&);
std::vector<Tensor>executeMIL(const Layer&,const std::vector<Tensor>&);
Feature feature(const Message&);
}}
