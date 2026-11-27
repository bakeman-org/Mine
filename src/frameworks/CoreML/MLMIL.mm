/* SPDX-License-Identifier: MIT -- textual MIL and shared CPU tensor operations. */
#include "MLNeural.hpp"
#include <algorithm>
#include <cctype>
#include <cerrno>
#include <cmath>
#include <cstdlib>
#include <fcntl.h>
#include <mine/half.h>
#include <sys/stat.h>
#include <unistd.h>

namespace mine::ml {
std::vector<Tensor> executeMIL(const Layer &layer, const std::vector<Tensor> &inputs) {
    const Tensor &input = inputs.at(0);
    const Message &parameters = layer.params;
    bool materialize = bool(input.data);
    for (const Tensor &tensor : inputs)
        materialize = materialize && bool(tensor.data);
    if (layer.op == MILReshape) {
        Shape shape = signedNumbers(parameters, 1);
        int inferred = -1;
        size_t known = 1;
        for (size_t i = 0; i < shape.size(); ++i) {
            if (shape[i] == 0) {
                require(i < input.shape.size(), "Reshape zero dimension outside input");
                shape[i] = input.shape[i];
            }
            if (shape[i] == -1) {
                require(inferred < 0, "Multiple inferred reshape dimensions");
                inferred = int(i);
                continue;
            }
            require(shape[i] > 0 && uint64_t(shape[i]) <= SIZE_MAX / known,
                    "Invalid reshape dimension");
            known *= size_t(shape[i]);
        }
        if (inferred >= 0) {
            require(input.count() % known == 0, "Indivisible inferred reshape");
            shape[size_t(inferred)] = int64_t(input.count() / known);
        }
        require(elements(shape) == input.count(), "Reshape changes tensor element count");
        Tensor result(shape, false);
        if (input.contiguous()) {
            result.data = input.data;
            result.offset = input.offset;
        } else if (materialize) {
            result.data = std::make_shared<std::vector<float>>(result.count());
            for (size_t i = 0; i < result.count(); ++i)
                result.ptr()[i] = input.at(i);
        }
        return {result};
    }
    if (layer.op == MILCast) {
        require(parameters.number(1) == 16 || parameters.number(1) == 32,
                "Unsupported MIL cast precision", Error::Unsupported);
        if (parameters.number(1) == 32)
            return {input};
        Tensor result(input.shape, materialize);
        if (materialize)
            for (size_t i = 0; i < input.count(); ++i)
                result.ptr()[i] = mine_half_to_float(mine_float_to_half(input.at(i)));
        return {result};
    }
    if (layer.op == MILMultiply) {
        const Tensor &right = inputs.at(1);
        size_t rank = std::max(input.shape.size(), right.shape.size());
        Shape shape(rank, 1);
        for (size_t i = 0; i < rank; ++i) {
            int64_t leftSize =
                i < rank - input.shape.size() ? 1 : input.shape[i - (rank - input.shape.size())];
            int64_t rightSize =
                i < rank - right.shape.size() ? 1 : right.shape[i - (rank - right.shape.size())];
            require(leftSize == rightSize || leftSize == 1 || rightSize == 1,
                    "MIL multiply broadcast mismatch");
            shape[i] = std::max(leftSize, rightSize);
        }
        Tensor result(shape, materialize);
        if (materialize)
            for (size_t flat = 0; flat < result.count(); ++flat) {
                size_t remaining = flat, left = input.offset, other = right.offset;
                for (size_t i = rank; i > 0; --i) {
                    size_t coordinate = remaining % size_t(shape[i - 1]);
                    remaining /= size_t(shape[i - 1]);
                    if (i > rank - input.shape.size() &&
                        input.shape[i - 1 - (rank - input.shape.size())] != 1)
                        left +=
                            coordinate * size_t(input.strides[i - 1 - (rank - input.shape.size())]);
                    if (i > rank - right.shape.size() &&
                        right.shape[i - 1 - (rank - right.shape.size())] != 1)
                        other +=
                            coordinate * size_t(right.strides[i - 1 - (rank - right.shape.size())]);
                }
                result.ptr()[flat] = (*input.data)[left] * (*right.data)[other];
            }
        return {result};
    }
    if (layer.op == MILPad) {
        auto padding = signedNumbers(parameters, 1);
        require(padding.size() <= input.shape.size() * 2 && padding.size() % 2 == 0,
                "Invalid MIL padding rank");
        padding.insert(padding.begin(), input.shape.size() * 2 - padding.size(), 0);
        Shape shape = input.shape;
        for (size_t i = 0; i < shape.size(); ++i) {
            require(padding[2 * i] >= 0 && padding[2 * i + 1] >= 0,
                    "Negative MIL padding is unsupported", Error::Unsupported);
            require(padding[2 * i] <= INT64_MAX - shape[i] &&
                        padding[2 * i + 1] <= INT64_MAX - shape[i] - padding[2 * i],
                    "MIL padding overflow");
            shape[i] += padding[2 * i] + padding[2 * i + 1];
        }
        Tensor result(shape, materialize);
        if (materialize) {
            std::fill(result.ptr(), result.ptr() + result.count(), parameters.real(2));
            for (size_t flat = 0; flat < input.count(); ++flat) {
                size_t remaining = flat, destination = 0;
                for (size_t i = shape.size(); i > 0; --i) {
                    size_t coordinate = remaining % size_t(input.shape[i - 1]);
                    remaining /= size_t(input.shape[i - 1]);
                    destination +=
                        (coordinate + size_t(padding[2 * (i - 1)])) * size_t(result.strides[i - 1]);
                }
                result.ptr()[destination] = input.at(flat);
            }
        }
        return {result};
    }
    if (layer.op == MILSoftmax) {
        int dimension = axis(int64_t(parameters.number(1)), input.shape.size());
        size_t inner = 1, channels = size_t(input.shape[size_t(dimension)]);
        for (size_t i = size_t(dimension) + 1; i < input.shape.size(); ++i)
            inner *= size_t(input.shape[i]);
        size_t outer = input.count() / channels / inner;
        Tensor result(input.shape, materialize);
        if (materialize)
            for (size_t batch = 0; batch < outer; ++batch)
                for (size_t offset = 0; offset < inner; ++offset) {
                    size_t base = batch * channels * inner + offset;
                    float largest = -INFINITY;
                    for (size_t c = 0; c < channels; ++c)
                        largest = std::max(largest, input.at(base + c * inner));
                    double sum = 0;
                    for (size_t c = 0; c < channels; ++c) {
                        float value = std::exp(input.at(base + c * inner) - largest);
                        result.ptr()[base + c * inner] = value;
                        sum += value;
                    }
                    for (size_t c = 0; c < channels; ++c)
                        result.ptr()[base + c * inner] /= float(sum);
                }
        return {result};
    }
    if (layer.op == MILConcat) {
        require(!parameters.number(2), "Interleaved MIL concatenation is unsupported",
                Error::Unsupported);
        int dimension = axis(int64_t(parameters.number(1)), input.shape.size());
        Shape shape = input.shape;
        shape[size_t(dimension)] = 0;
        for (const Tensor &tensor : inputs) {
            require(tensor.shape.size() == shape.size(), "MIL concat rank mismatch");
            for (size_t i = 0; i < shape.size(); ++i)
                if (int(i) != dimension)
                    require(tensor.shape[i] == input.shape[i], "MIL concat shape mismatch");
            require(tensor.shape[size_t(dimension)] <= INT64_MAX - shape[size_t(dimension)],
                    "MIL concat overflow");
            shape[size_t(dimension)] += tensor.shape[size_t(dimension)];
        }
        Tensor result(shape, materialize);
        if (materialize) {
            size_t inner = 1, outer = 1, destination = 0;
            for (size_t i = 0; i < size_t(dimension); ++i)
                outer *= size_t(shape[i]);
            for (size_t i = size_t(dimension) + 1; i < shape.size(); ++i)
                inner *= size_t(shape[i]);
            for (size_t batch = 0; batch < outer; ++batch)
                for (const Tensor &tensor : inputs) {
                    size_t count = size_t(tensor.shape[size_t(dimension)]) * inner;
                    for (size_t i = 0; i < count; ++i)
                        result.ptr()[destination++] = tensor.at(batch * count + i);
                }
        }
        return {result};
    }
    if (layer.op == MILMatmul) {
        const Tensor &right = inputs.at(1);
        require(input.shape.size() >= 2 && right.shape.size() >= 2,
                "MIL matmul needs matrix inputs");
        size_t leftRank = input.shape.size(), rightRank = right.shape.size(),
               rank = std::max(leftRank, rightRank);
        bool transposeLeft = parameters.number(1), transposeRight = parameters.number(2);
        int64_t rows = input.shape[leftRank - (transposeLeft ? 1 : 2)],
                columns = right.shape[rightRank - (transposeRight ? 2 : 1)];
        int64_t common = input.shape[leftRank - (transposeLeft ? 2 : 1)];
        require(common == right.shape[rightRank - (transposeRight ? 1 : 2)],
                "MIL matmul inner dimension mismatch");
        Shape shape(rank, 1);
        for (size_t i = 0; i < rank - 2; ++i) {
            int64_t leftSize = i < rank - leftRank ? 1 : input.shape[i - (rank - leftRank)];
            int64_t rightSize = i < rank - rightRank ? 1 : right.shape[i - (rank - rightRank)];
            require(leftSize == rightSize || leftSize == 1 || rightSize == 1,
                    "MIL matmul batch mismatch");
            shape[i] = std::max(leftSize, rightSize);
        }
        shape[rank - 2] = rows;
        shape[rank - 1] = columns;
        Tensor result(shape, materialize);
        if (materialize)
            for (size_t batch = 0; batch < result.count() / size_t(rows * columns); ++batch) {
                size_t left = input.offset, other = right.offset, remaining = batch;
                for (size_t i = rank - 2; i > 0; --i) {
                    size_t coordinate = remaining % size_t(shape[i - 1]);
                    remaining /= size_t(shape[i - 1]);
                    if (i > rank - leftRank && input.shape[i - 1 - (rank - leftRank)] != 1)
                        left += coordinate * size_t(input.strides[i - 1 - (rank - leftRank)]);
                    if (i > rank - rightRank && right.shape[i - 1 - (rank - rightRank)] != 1)
                        other += coordinate * size_t(right.strides[i - 1 - (rank - rightRank)]);
                }
                size_t leftRow = size_t(input.strides[leftRank - (transposeLeft ? 1 : 2)]),
                       leftColumn = size_t(input.strides[leftRank - (transposeLeft ? 2 : 1)]);
                size_t rightRow = size_t(right.strides[rightRank - (transposeRight ? 1 : 2)]),
                       rightColumn = size_t(right.strides[rightRank - (transposeRight ? 2 : 1)]);
                for (int64_t row = 0; row < rows; ++row)
                    for (int64_t column = 0; column < columns; ++column) {
                        float sum = 0;
                        for (int64_t k = 0; k < common; ++k)
                            sum += (*input.data)[left + size_t(row) * leftRow +
                                                 size_t(k) * leftColumn] *
                                   (*right.data)[other + size_t(k) * rightRow +
                                                 size_t(column) * rightColumn];
                        result.ptr()[(batch * size_t(rows) + size_t(row)) * size_t(columns) +
                                     size_t(column)] = sum;
                    }
            }
        return {result};
    }
    throw Error(Error::Unsupported, "Unsupported execution operation");
}

namespace {
std::vector<uint8_t> readMILFile(const std::string &path) {
    require(path.find('\0') == std::string::npos, "NUL in MIL resource path");
    int descriptor = open(path.c_str(), O_RDONLY | O_CLOEXEC);
    require(descriptor >= 0, "Cannot open MIL resource: " + path, Error::Format);
    struct File {
        int descriptor;
        ~File() {
            close(descriptor);
        }
    } file{descriptor};
    struct stat status;
    require(fstat(descriptor, &status) == 0 && S_ISREG(status.st_mode) && status.st_size >= 0 &&
                uint64_t(status.st_size) <= Plan::maxFileBytes,
            "Invalid/oversized MIL resource", Error::Format);
    std::vector<uint8_t> bytes(size_t(status.st_size));
    size_t used = 0;
    while (used < bytes.size()) {
        ssize_t count = read(descriptor, bytes.data() + used, bytes.size() - used);
        if (count < 0 && errno == EINTR)
            continue;
        require(count > 0, "Truncated MIL resource", Error::Format);
        used += size_t(count);
    }
    return bytes;
}
class MILTokens {
    std::string source;
    size_t offset = 0;

  public:
    std::string token;
    bool quoted = false;
    explicit MILTokens(std::vector<uint8_t> bytes) : source(bytes.begin(), bytes.end()) {
        next();
    }
    bool is(const char *value) const {
        return !quoted && token == value;
    }
    void expect(const char *value) {
        require(is(value), "Expected MIL token '" + std::string(value) + "', got '" + token + "'");
        next();
    }
    void next() {
        for (;;) {
            while (offset < source.size() && std::isspace((unsigned char)source[offset]))
                ++offset;
            if (source.compare(offset, 2, "//") == 0) {
                while (offset < source.size() && source[offset] != '\n')
                    ++offset;
                continue;
            }
            if (source.compare(offset, 2, "/*") == 0) {
                size_t end = source.find("*/", offset + 2);
                require(end != std::string::npos, "Unterminated MIL comment");
                offset = end + 2;
                continue;
            }
            break;
        }
        token.clear();
        quoted = false;
        if (offset == source.size())
            return;
        char first = source[offset++];
        if (first == '"') {
            quoted = true;
            while (offset < source.size() && source[offset] != '"') {
                char ch = source[offset++];
                if (ch == '\\') {
                    require(offset < source.size(), "Truncated MIL string escape");
                    ch = source[offset++];
                    if (ch == 'n')
                        ch = '\n';
                    else if (ch == 'r')
                        ch = '\r';
                    else if (ch == 't')
                        ch = '\t';
                    else
                        require(ch == '"' || ch == '\\', "Unsupported MIL string escape",
                                Error::Unsupported);
                }
                token.push_back(ch);
            }
            require(offset < source.size(), "Unterminated MIL string");
            ++offset;
            return;
        }
        const char *punctuation = "()[]{}<>,;=";
        if (strchr(punctuation, first)) {
            token = first;
            return;
        }
        if (first == '-' && offset < source.size() && source[offset] == '>') {
            ++offset;
            token = "->";
            return;
        }
        token = first;
        while (offset < source.size() && !std::isspace((unsigned char)source[offset]) &&
               !strchr(punctuation, source[offset]))
            token.push_back(source[offset++]);
    }
    double number() {
        require(!quoted && !token.empty(), "Expected MIL number");
        if (token == "true") {
            next();
            return 1;
        }
        if (token == "false") {
            next();
            return 0;
        }
        char *end = nullptr;
        double result = strtod(token.c_str(), &end);
        require(end == token.c_str() + token.size(), "Invalid MIL number: " + token);
        next();
        return result;
    }
    std::string name() {
        require(!quoted && !token.empty() &&
                    token.find_first_of("()[]{}<>,;=\0") == std::string::npos,
                "Expected MIL identifier");
        std::string result = token;
        next();
        return result;
    }
};
struct MILValue {
    std::string type, text;
    Shape shape;
    std::vector<double> numbers;
};
struct MILProto {
    std::vector<uint8_t> bytes;
    void varint(uint64_t value) {
        while (value > 127) {
            bytes.push_back(uint8_t(value) | 128);
            value >>= 7;
        }
        bytes.push_back(uint8_t(value));
    }
    void integer(unsigned field, uint64_t value) {
        varint(uint64_t(field) << 3);
        varint(value);
    }
    void integers(unsigned field, const Shape &values) {
        for (int64_t value : values)
            integer(field, uint64_t(value));
    }
    void real(unsigned field, float value) {
        varint((uint64_t(field) << 3) | 5);
        uint32_t bits;
        memcpy(&bits, &value, 4);
        for (unsigned i = 0; i < 4; ++i)
            bytes.push_back(uint8_t(bits >> (8 * i)));
    }
    void message(unsigned field, const MILProto &value) {
        varint((uint64_t(field) << 3) | 2);
        varint(value.bytes.size());
        bytes.insert(bytes.end(), value.bytes.begin(), value.bytes.end());
    }
};
uint64_t readLittle(const uint8_t *bytes, unsigned count) {
    uint64_t value = 0;
    for (unsigned i = 0; i < count; ++i)
        value |= uint64_t(bytes[i]) << (8 * i);
    return value;
}
} // namespace

class MILParser {
    MILTokens tokens;
    std::string directory;
    std::shared_ptr<Plan> plan{new Plan};
    std::unordered_map<std::string, MILValue> specifications, constants;
    std::unordered_map<std::string, std::shared_ptr<std::vector<uint8_t>>> resources;
    using Arguments = std::unordered_map<std::string, std::vector<std::string>>;

    MILValue specification() {
        tokens.expect("tensor");
        tokens.expect("<");
        MILValue value;
        value.type = tokens.name();
        tokens.expect(",");
        tokens.expect("[");
        while (!tokens.is("]")) {
            double dimension = tokens.number();
            require(std::isfinite(dimension) && dimension >= 0 && dimension < double(INT64_MAX) &&
                        floor(dimension) == dimension,
                    "Invalid MIL tensor dimension");
            value.shape.push_back(int64_t(dimension));
            require(value.shape.size() <= 64, "MIL tensor rank too large");
            if (!tokens.is(","))
                break;
            tokens.next();
        }
        tokens.expect("]");
        tokens.expect(">");
        return value;
    }
    void literal(MILValue &value) {
        if (tokens.is("[")) {
            tokens.next();
            while (!tokens.is("]")) {
                literal(value);
                if (!tokens.is(","))
                    break;
                tokens.next();
            }
            tokens.expect("]");
        } else if (tokens.quoted) {
            require(value.type == "string" && value.text.empty(), "Invalid MIL string tensor");
            value.text = tokens.token;
            tokens.next();
        } else
            value.numbers.push_back(tokens.number());
    }
    MILValue typedValue() {
        MILValue value = specification();
        tokens.expect("(");
        if (tokens.is("BLOBFILE")) {
            tokens.next();
            tokens.expect("(");
            tokens.expect("path");
            tokens.expect("=");
            MILValue path = typedValue();
            tokens.expect(",");
            tokens.expect("offset");
            tokens.expect("=");
            MILValue offset = typedValue();
            tokens.expect(")");
            require(path.type == "string" && offset.numbers.size() == 1 && offset.numbers[0] >= 0 &&
                        offset.numbers[0] < double(SIZE_MAX) &&
                        floor(offset.numbers[0]) == offset.numbers[0],
                    "Invalid MIL blob reference");
            std::string name = path.text;
            constexpr const char *prefix = "@model_path/";
            if (name.rfind(prefix, 0) == 0)
                name = directory + "/" + name.substr(strlen(prefix));
            else if (name.empty() || name[0] != '/')
                name = directory + "/" + name;
            auto &resource = resources[name];
            if (!resource)
                resource = std::make_shared<std::vector<uint8_t>>(readMILFile(name));
            size_t position = size_t(offset.numbers[0]);
            require(position <= resource->size() && resource->size() - position >= 64,
                    "Truncated MIL blob metadata");
            const uint8_t *metadata = resource->data() + position;
            uint64_t size = readLittle(metadata + 8, 8), start = readLittle(metadata + 16, 8);
            unsigned width = value.type == "fp16" ? 2 : value.type == "fp32" ? 4 : 0;
            require(width && readLittle(metadata, 4) == 0xdeadbeef &&
                        readLittle(metadata + 4, 4) == (width == 2 ? 1 : 2),
                    "Unsupported MIL blob encoding", Error::Unsupported);
            require(start <= resource->size() && size <= resource->size() - start &&
                        size == elements(value.shape) * width,
                    "MIL blob size differs from tensor shape");
            for (size_t i = 0; i < size_t(size); i += width) {
                uint32_t bits = uint32_t(readLittle(resource->data() + size_t(start) + i, width));
                float sample;
                if (width == 2)
                    sample = mine_half_to_float(uint16_t(bits));
                else
                    memcpy(&sample, &bits, 4);
                value.numbers.push_back(sample);
            }
        } else
            literal(value);
        tokens.expect(")");
        require(value.type == "string" || value.numbers.size() == elements(value.shape),
                "MIL literal size differs from tensor shape");
        if (value.type == "fp16")
            for (double &sample : value.numbers)
                sample = mine_half_to_float(mine_float_to_half(float(sample)));
        return value;
    }
    std::unordered_map<std::string, MILValue> attributes() {
        std::unordered_map<std::string, MILValue> result;
        if (!tokens.is("["))
            return result;
        tokens.next();
        while (!tokens.is("]")) {
            std::string name = tokens.name();
            tokens.expect("=");
            result.emplace(std::move(name), typedValue());
            if (!tokens.is(","))
                break;
            tokens.next();
        }
        tokens.expect("]");
        return result;
    }
    Arguments arguments() {
        Arguments result;
        tokens.expect("(");
        while (!tokens.is(")")) {
            std::string key = tokens.name();
            tokens.expect("=");
            std::vector<std::string> names;
            bool sequence = tokens.is("(");
            if (sequence)
                tokens.next();
            names.push_back(tokens.name());
            if (sequence) {
                while (tokens.is(",")) {
                    tokens.next();
                    names.push_back(tokens.name());
                }
                tokens.expect(")");
            }
            require(result.emplace(std::move(key), std::move(names)).second,
                    "Duplicate MIL operation argument");
            if (!tokens.is(","))
                break;
            tokens.next();
        }
        tokens.expect(")");
        return result;
    }
    const std::string &argument(const Arguments &arguments, const char *key) const {
        auto found = arguments.find(key);
        require(found != arguments.end() && found->second.size() == 1,
                "Missing/scalar MIL argument: " + std::string(key));
        return found->second[0];
    }
    const MILValue &constant(const Arguments &arguments, const char *key) const {
        auto found = constants.find(argument(arguments, key));
        require(found != constants.end(), "MIL attribute must be constant: " + std::string(key),
                Error::Unsupported);
        return found->second;
    }
    Shape integers(const Arguments &arguments, const char *key) const {
        Shape result;
        for (double value : constant(arguments, key).numbers) {
            require(std::isfinite(value) && value >= double(INT64_MIN) &&
                        value < double(INT64_MAX) && floor(value) == value,
                    "Invalid integer MIL attribute");
            result.push_back(int64_t(value));
        }
        return result;
    }
    double scalar(const Arguments &arguments, const char *key, double fallback) const {
        if (!arguments.count(key))
            return fallback;
        const auto &value = constant(arguments, key);
        require(value.numbers.size() == 1, "MIL attribute is not scalar: " + std::string(key));
        return value.numbers[0];
    }
    void append(Layer layer, const MILProto &parameters) {
        layer.params = plan->ownAttributes(parameters.bytes);
        plan->layers.push_back(std::move(layer));
    }
    void compile(const std::string &name, const MILValue &output, const std::string &operation,
                 const Arguments &args) {
        Layer layer;
        layer.name = name;
        layer.outputs = {name};
        MILProto p;
        bool squeezeSpatial = false;
        if (operation == "cast") {
            layer.op = MILCast;
            layer.inputs = {argument(args, "x")};
            std::string type = constant(args, "dtype").text;
            require(type == output.type, "MIL cast output type mismatch");
            p.integer(1, type == "fp16" ? 16 : type == "fp32" ? 32 : 0);
        } else if (operation == "reshape") {
            layer.op = MILReshape;
            layer.inputs = {argument(args, "x")};
            p.integers(1, integers(args, "shape"));
        } else if (operation == "transpose") {
            layer.op = 985;
            layer.inputs = {argument(args, "x")};
            Shape axes = integers(args, "perm");
            size_t rank = specifications.at(layer.inputs[0]).shape.size();
            for (auto &value : axes)
                value = axis(value, rank);
            p.integers(1, axes);
        } else if (operation == "relu" || operation == "sigmoid" || operation == "elu") {
            layer.op = 130;
            layer.inputs = {argument(args, "x")};
            MILProto settings;
            if (operation == "elu")
                settings.real(1, float(scalar(args, "alpha", 1)));
            p.message(operation == "relu" ? 10 : operation == "sigmoid" ? 40 : 50, settings);
        } else if (operation == "add" || operation == "mul" || operation == "matmul") {
            layer.op = operation == "add" ? 880 : operation == "mul" ? MILMultiply : MILMatmul;
            layer.inputs = {argument(args, "x"), argument(args, "y")};
            if (operation == "matmul") {
                p.integer(1, scalar(args, "transpose_x", 0) != 0);
                p.integer(2, scalar(args, "transpose_y", 0) != 0);
            }
        } else if (operation == "softmax") {
            layer.op = MILSoftmax;
            layer.inputs = {argument(args, "x")};
            p.integer(1, uint64_t(int64_t(scalar(args, "axis", -1))));
        } else if (operation == "concat") {
            layer.op = MILConcat;
            auto found = args.find("values");
            require(found != args.end(), "Missing MIL concat values");
            layer.inputs = found->second;
            p.integer(1, uint64_t(int64_t(scalar(args, "axis", 0))));
            p.integer(2, scalar(args, "interleave", 0) != 0);
        } else if (operation == "pad") {
            require(!args.count("mode") || constant(args, "mode").text == "constant",
                    "Unsupported MIL padding mode", Error::Unsupported);
            layer.op = MILPad;
            layer.inputs = {argument(args, "x")};
            p.integers(1, integers(args, "pad"));
            p.real(2, float(scalar(args, "constant_val", 0)));
        } else if (operation == "batch_norm") {
            layer.op = 160;
            layer.inputs = {argument(args, "x")};
            auto values = [&](const char *key, std::vector<float> &destination) {
                for (double value : constant(args, key).numbers)
                    destination.push_back(float(value));
            };
            values("mean", layer.mean);
            values("variance", layer.variance);
            values("gamma", layer.gamma);
            values("beta", layer.beta);
            p.integer(1, layer.mean.size());
            p.real(10, float(scalar(args, "epsilon", 1e-5)));
        } else if (operation == "conv" || operation == "max_pool") {
            layer.op = operation == "conv" ? 100 : 120;
            layer.inputs = {argument(args, "x")};
            auto input = specifications.at(layer.inputs[0]);
            require(input.shape.size() == 3 || input.shape.size() == 4,
                    "MIL spatial operation needs rank three or four", Error::Unsupported);
            squeezeSpatial = input.shape.size() == 3;
            if (squeezeSpatial) {
                Layer expand;
                expand.name = name + "/expand-input";
                expand.op = 1125;
                expand.inputs = layer.inputs;
                expand.outputs = {expand.name};
                MILProto dimensions;
                dimensions.integer(1, 2);
                append(std::move(expand), dimensions);
                layer.inputs = {name + "/expand-input"};
            }
            auto spatialDimensions = [&](const char *key, int64_t fill) {
                Shape values = integers(args, key);
                if (squeezeSpatial && values.size() == 1)
                    values.insert(values.begin(), fill);
                return values;
            };
            Shape kernel;
            if (operation == "conv") {
                const auto &weight = constant(args, "weight");
                require(weight.shape.size() == input.shape.size(),
                        "MIL convolution kernel rank mismatch");
                kernel = squeezeSpatial ? Shape{1, weight.shape[2]}
                                        : Shape{weight.shape[2], weight.shape[3]};
                p.integer(1, uint64_t(weight.shape[0]));
                p.integer(2, uint64_t(weight.shape[1]));
                p.integer(10, uint64_t(scalar(args, "groups", 1)));
                for (double value : weight.numbers)
                    layer.w.push_back(float(value));
                if (args.count("bias")) {
                    for (double value : constant(args, "bias").numbers)
                        layer.b.push_back(float(value));
                    p.integer(70, 1);
                }
                if (args.count("dilations"))
                    p.integers(40, spatialDimensions("dilations", 1));
            } else {
                kernel = spatialDimensions("kernel_sizes", 1);
                require(!scalar(args, "ceil_mode", 0), "Ceiling MIL pooling is unsupported",
                        Error::Unsupported);
            }
            p.integers(operation == "conv" ? 20 : 10, kernel);
            p.integers(operation == "conv" ? 30 : 20, spatialDimensions("strides", 1));
            std::string mode = args.count("pad_type") ? constant(args, "pad_type").text : "valid";
            if (mode == "same")
                p.message(operation == "conv" ? 51 : 31, MILProto{});
            else {
                require(mode == "valid" || mode == "custom", "Unsupported MIL spatial padding",
                        Error::Unsupported);
                Shape pad = args.count("pad") ? integers(args, "pad") : Shape{0, 0, 0, 0};
                if (squeezeSpatial && pad.size() == 2)
                    pad.insert(pad.begin(), 2, 0);
                require(pad.size() == 4, "Invalid MIL spatial padding");
                MILProto y, x, edges, valid;
                y.integer(1, uint64_t(pad[0]));
                y.integer(2, uint64_t(pad[1]));
                x.integer(1, uint64_t(pad[2]));
                x.integer(2, uint64_t(pad[3]));
                edges.message(10, y);
                edges.message(10, x);
                valid.message(1, edges);
                p.message(operation == "conv" ? 50 : 30, valid);
            }
        } else
            throw Error(Error::Unsupported, "Unsupported MIL operation: " + operation);
        if (squeezeSpatial) {
            std::string temporary = name + "/spatial-output";
            layer.outputs = {temporary};
            append(std::move(layer), p);
            layer = Layer{};
            layer.name = name + "/squeeze-spatial";
            layer.op = 1120;
            layer.inputs = {temporary};
            layer.outputs = {name};
            p = MILProto{};
            p.integer(1, 2);
        }
        if (output.type == "fp16" && operation != "cast") {
            std::string temporary = name + "/fp32";
            layer.outputs = {temporary};
            append(std::move(layer), p);
            Layer cast;
            cast.name = name + "/round-fp16";
            cast.op = MILCast;
            cast.inputs = {temporary};
            cast.outputs = {name};
            MILProto precision;
            precision.integer(1, 16);
            append(std::move(cast), precision);
        } else
            append(std::move(layer), p);
    }
    static Feature featureFor(const std::string &name, const MILValue &value) {
        require(value.type == "fp32" || value.type == "fp16", "Unsupported MIL model argument type",
                Error::Unsupported);
        Feature feature;
        feature.name = name;
        feature.type = 5;
        feature.shape = value.shape;
        feature.dataType = value.type == "fp32" ? 65568 : 65552;
        return feature;
    }

  public:
    MILParser(const std::string &path)
        : tokens(readMILFile(path)), directory(path.find_last_of('/') == std::string::npos
                                                   ? "."
                                                   : path.substr(0, path.find_last_of('/'))) {}
    std::shared_ptr<Plan> parse(const std::string &function, std::string *resolvedFunction) {
        plan->spec = 5;
        plan->mapping = 1;
        tokens.expect("program");
        tokens.expect("(");
        require(tokens.number() == 1, "Unsupported MIL program version", Error::Unsupported);
        tokens.expect(")");
        if (tokens.is("[")) {
            int depth = 0;
            do {
                if (tokens.is("["))
                    ++depth;
                else if (tokens.is("]"))
                    --depth;
                require(!tokens.token.empty(), "Truncated MIL metadata");
                tokens.next();
            } while (depth);
        }
        tokens.expect("{");
        tokens.expect("func");
        std::string name = tokens.name();
        require(function.empty() || function == name, "MIL function not found: " + function,
                Error::Input);
        if (tokens.is("<")) {
            tokens.next();
            tokens.name();
            tokens.expect(">");
        }
        tokens.expect("(");
        while (!tokens.is(")")) {
            MILValue value = specification();
            std::string input = tokens.name();
            require(specifications.emplace(input, value).second, "Duplicate MIL input");
            plan->inputs.push_back(featureFor(input, value));
            if (!tokens.is(","))
                break;
            tokens.next();
        }
        tokens.expect(")");
        tokens.expect("{");
        while (!tokens.is("}")) {
            MILValue output = specification();
            std::string result = tokens.name();
            require(specifications.emplace(result, output).second, "Duplicate MIL SSA value");
            tokens.expect("=");
            std::string operation = tokens.name();
            Arguments args = arguments();
            auto metadata = attributes();
            tokens.expect(";");
            if (operation == "const") {
                auto found = metadata.find("val");
                require(found != metadata.end(), "MIL constant lacks value");
                MILValue value = std::move(found->second);
                require(output.type == value.type && output.shape == value.shape,
                        "MIL constant type mismatch");
                constants.emplace(result, value);
                if (value.type != "string") {
                    Layer layer;
                    layer.name = result;
                    layer.outputs = {result};
                    layer.op = 1070;
                    for (double sample : value.numbers)
                        layer.w.push_back(float(sample));
                    MILProto p;
                    p.integers(1, value.shape);
                    append(std::move(layer), p);
                }
            } else
                compile(result, output, operation, args);
        }
        tokens.expect("}");
        tokens.expect("->");
        tokens.expect("(");
        while (!tokens.is(")")) {
            std::string output = tokens.name();
            plan->outputs.push_back(featureFor(output, specifications.at(output)));
            if (!tokens.is(","))
                break;
            tokens.next();
        }
        tokens.expect(")");
        tokens.expect(";");
        tokens.expect("}");
        require(tokens.token.empty(), "Multiple MIL functions are unsupported", Error::Unsupported);
        plan->validate(false);
        if (resolvedFunction)
            *resolvedFunction = name;
        return plan;
    }
};
std::shared_ptr<Plan> Plan::fromMIL(const std::string &path, const std::string &function,
                                    std::string *resolvedFunction) {
    return MILParser(path).parse(function, resolvedFunction);
}
} // namespace mine::ml
