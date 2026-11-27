/* SPDX-License-Identifier: MIT -- BNNS Graph using the shared Core ML executor. */
#include "../CoreML/MLNeural.hpp"
#include <Accelerate/BNNS.h>
#include <algorithm>
#include <cerrno>
#include <cstdlib>
#include <cstring>
#include <fcntl.h>
#include <mine/half.h>
#include <sys/stat.h>
#include <unistd.h>

namespace {
using namespace mine::ml;
struct Options {
    bool singleThread = false;
};
struct GraphHeader {
    char magic[8];
    uint32_t version, flags;
    uint64_t planOffset, planSize;
    uint32_t inputs, outputs;
    uint64_t functionOffset, nameOffsets, reserved;
};
static_assert(sizeof(GraphHeader) == 64 && sizeof(BNNSTensor) == 160 &&
              sizeof(bnns_graph_argument_t) == 16);
struct GraphView {
    const uint8_t *bytes;
    size_t size;
    GraphHeader header;
    explicit GraphView(bnns_graph_t graph)
        : bytes(static_cast<const uint8_t *>(graph.data)), size(graph.size) {
        require(bytes && size >= sizeof(header), "Invalid BNNS graph");
        memcpy(&header, bytes, sizeof(header));
        require(!memcmp(header.magic, "MINEBNNS", 8) && header.version == 1,
                "Unsupported BNNS graph encoding", Error::Unsupported);
        require(header.inputs <= 4096 && header.outputs <= 4096 && header.planOffset <= size &&
                    header.planSize <= size - header.planOffset,
                "Invalid BNNS graph payload");
        require(header.nameOffsets <= size && (size_t(header.inputs) + header.outputs) <=
                                                  (size - header.nameOffsets) / sizeof(uint64_t),
                "Invalid BNNS graph names");
        text(header.functionOffset);
    }
    const char *text(uint64_t offset) const {
        require(offset < size && memchr(bytes + size_t(offset), 0, size - size_t(offset)),
                "Unterminated BNNS graph name");
        return reinterpret_cast<const char *>(bytes + size_t(offset));
    }
    const char *name(size_t index) const {
        require(index < size_t(header.inputs) + header.outputs,
                "BNNS graph argument index outside bounds");
        uint64_t offset;
        memcpy(&offset, bytes + size_t(header.nameOffsets) + index * sizeof(offset),
               sizeof(offset));
        return text(offset);
    }
    void checkFunction(const char *function) const {
        require(!function || !*function || !strcmp(function, text(header.functionOffset)),
                "BNNS graph function not found", Error::Input);
    }
    Span plan() const {
        return {bytes + size_t(header.planOffset), size_t(header.planSize)};
    }
};
struct Free {
    void operator()(void *pointer) const {
        free(pointer);
    }
};
using Allocation = std::unique_ptr<void, Free>;
struct Context {
    std::shared_ptr<Plan> plan;
    std::string function;
    BNNSGraphArgumentType argumentType = BNNSGraphArgumentTypePointer;
    std::vector<Allocation> outputs;
    void checkFunction(const char *name) const {
        require(!name || !*name || function == name, "BNNS context function not found",
                Error::Input);
    }
};
Context &contextFor(bnns_graph_context_t context) {
    require(context.data && context.size == sizeof(Context), "Invalid BNNS context", Error::Input);
    return *static_cast<Context *>(context.data);
}
void failure() {
    try {
        throw;
    } catch (const Error &error) {
        errno = error.kind == Error::Unsupported ? ENOTSUP : EINVAL;
    } catch (const std::bad_alloc &) {
        errno = ENOMEM;
    } catch (...) {
        errno = EINVAL;
    }
}
std::vector<uint8_t> readGraphSource(const std::string &path) {
    int descriptor = open(path.c_str(), O_RDONLY | O_CLOEXEC);
    require(descriptor >= 0, "Cannot open BNNS model", Error::Format);
    struct File {
        int descriptor;
        ~File() {
            close(descriptor);
        }
    } file{descriptor};
    struct stat status;
    require(!fstat(descriptor, &status) && S_ISREG(status.st_mode) && status.st_size > 0 &&
                uint64_t(status.st_size) <= Plan::maxFileBytes,
            "Invalid BNNS model size");
    std::vector<uint8_t> bytes(size_t(status.st_size));
    size_t used = 0;
    while (used < bytes.size()) {
        ssize_t count = read(descriptor, bytes.data() + used, bytes.size() - used);
        if (count < 0 && errno == EINTR)
            continue;
        require(count > 0, "Truncated BNNS model");
        used += size_t(count);
    }
    return bytes;
}
std::shared_ptr<Plan> loadPlan(const char *filename, const char *function, std::string &resolved) {
    require(filename && *filename, "Missing BNNS model path", Error::Input);
    std::string path = filename;
    struct stat status;
    require(!stat(path.c_str(), &status), "Cannot stat BNNS model", Error::Format);
    if (S_ISDIR(status.st_mode)) {
        std::string mil = path + "/model.mil";
        if (!stat(mil.c_str(), &status))
            return Plan::fromMIL(mil, function ? function : "", &resolved);
        path += "/model.mineplan";
    } else if (path.size() >= 4 && path.substr(path.size() - 4) == ".mil")
        return Plan::fromMIL(path, function ? function : "", &resolved);
    resolved = "main";
    require(!function || !*function || resolved == function, "BNNS model function not found",
            Error::Input);
    auto bytes = readGraphSource(path);
    Span span{bytes.data(), bytes.size()};
    return Plan::isCompiled(span) ? Plan::fromCompiled(span)
                                  : std::make_shared<Plan>(std::move(bytes));
}
size_t appendName(std::vector<uint8_t> &bytes, const std::string &name) {
    require(name.size() <= Plan::maxFileBytes - bytes.size() - 1, "BNNS graph name too long");
    size_t offset = bytes.size();
    bytes.insert(bytes.end(), name.begin(), name.end());
    bytes.push_back(0);
    return offset;
}
BNNSTensor tensorFor(const Feature &feature) {
    require(feature.shape.size() <= BNNS_MAX_TENSOR_DIMENSION, "BNNS tensor rank is unsupported",
            Error::Unsupported);
    require(feature.dataType == 65568 || feature.dataType == 65552,
            "BNNS tensor data type is unsupported", Error::Unsupported);
    BNNSTensor tensor{};
    tensor.data_type = feature.dataType == 65568 ? BNNSDataTypeFloat32 : BNNSDataTypeFloat16;
    tensor.rank = uint8_t(feature.shape.size());
    tensor.name = feature.name.c_str();
    size_t stride = 1;
    for (size_t i = feature.shape.size(); i > 0; --i) {
        require(feature.shape[i - 1] > 0 && uint64_t(feature.shape[i - 1]) <= SIZE_MAX / stride,
                "Unknown/overflowing BNNS tensor shape");
        tensor.shape[i - 1] = ssize_t(feature.shape[i - 1]);
        tensor.stride[i - 1] = ssize_t(stride);
        stride *= size_t(feature.shape[i - 1]);
    }
    size_t width = feature.dataType == 65568 ? 4 : 2;
    require(stride <= SIZE_MAX / width, "BNNS tensor allocation overflow");
    tensor.data_size_in_bytes = stride * width;
    return tensor;
}
size_t allocationSize(const BNNSTensor &tensor) {
    require(tensor.rank <= BNNS_MAX_TENSOR_DIMENSION, "Invalid BNNS tensor rank");
    size_t width = tensor.data_type == BNNSDataTypeFloat16   ? 2
                   : tensor.data_type == BNNSDataTypeFloat32 ? 4
                                                             : 0;
    require(width, "Unsupported BNNS tensor type", Error::Unsupported);
    size_t maximum = 0;
    for (size_t i = 0; i < tensor.rank; ++i) {
        require(tensor.shape[i] >= 0 && tensor.stride[i] >= 0,
                "Unresolved/negative BNNS tensor shape or stride", Error::Unsupported);
        if (!tensor.shape[i])
            return 0;
        size_t count = size_t(tensor.shape[i] - 1), stride = size_t(tensor.stride[i]);
        require(!count || stride <= (SIZE_MAX - maximum) / count, "BNNS tensor stride overflow");
        maximum += count * stride;
    }
    require(maximum < SIZE_MAX / width, "BNNS tensor allocation overflow");
    return (maximum + 1) * width;
}
struct TensorView {
    BNNSTensor descriptor;
    size_t width;
    TensorView(const Feature &feature, const bnns_graph_argument_t &argument,
               BNNSGraphArgumentType type, bool output) {
        descriptor = tensorFor(feature);
        width = descriptor.data_type == BNNSDataTypeFloat32 ? 4 : 2;
        if (type == BNNSGraphArgumentTypePointer) {
            descriptor.data = argument.data_ptr;
            require(!descriptor.data || argument.data_ptr_size >= descriptor.data_size_in_bytes,
                    "BNNS argument buffer is too short", Error::Input);
        } else {
            require(argument.tensor, "Missing BNNS tensor argument", Error::Input);
            const BNNSTensor &provided = *argument.tensor;
            require(!provided.data_type || provided.data_type == descriptor.data_type,
                    "BNNS argument type mismatch", Error::Input);
            if (provided.rank) {
                require(provided.rank == descriptor.rank, "BNNS argument rank mismatch",
                        Error::Input);
                for (size_t i = 0; i < descriptor.rank; ++i) {
                    require(!provided.shape[i] || provided.shape[i] == descriptor.shape[i],
                            "BNNS argument shape mismatch", Error::Input);
                    if (provided.stride[i])
                        descriptor.stride[i] = provided.stride[i];
                }
            }
            descriptor.data = provided.data;
            descriptor.data_size_in_bytes = allocationSize(descriptor);
            require(!descriptor.data ||
                        provided.data_size_in_bytes >= descriptor.data_size_in_bytes,
                    "BNNS tensor data is too short", Error::Input);
        }
        require(output || descriptor.data, "Missing BNNS input data", Error::Input);
    }
    size_t offset(size_t index) const {
        size_t position = 0;
        for (size_t i = descriptor.rank; i > 0; --i) {
            position +=
                (index % size_t(descriptor.shape[i - 1])) * size_t(descriptor.stride[i - 1]);
            index /= size_t(descriptor.shape[i - 1]);
        }
        return position * width;
    }
    Tensor read() const {
        Shape shape(descriptor.shape, descriptor.shape + descriptor.rank);
        Tensor tensor(shape);
        const uint8_t *data = static_cast<const uint8_t *>(descriptor.data);
        for (size_t i = 0; i < tensor.count(); ++i) {
            if (width == 4)
                memcpy(tensor.ptr() + i, data + offset(i), 4);
            else {
                uint16_t value;
                memcpy(&value, data + offset(i), 2);
                tensor.ptr()[i] = mine_half_to_float(value);
            }
        }
        return tensor;
    }
    void write(const Tensor &tensor) const {
        uint8_t *data = static_cast<uint8_t *>(descriptor.data);
        for (size_t i = 0; i < tensor.count(); ++i) {
            float value = tensor.at(i);
            if (width == 4)
                memcpy(data + offset(i), &value, 4);
            else {
                uint16_t half = mine_float_to_half(value);
                memcpy(data + offset(i), &half, 2);
            }
        }
    }
};
} // namespace

extern "C" {
bnns_graph_compile_options_t BNNSGraphCompileOptionsMakeDefault(void) {
    try {
        return {new Options, sizeof(Options)};
    } catch (...) {
        failure();
        return {};
    }
}
void BNNSGraphCompileOptionsDestroy(bnns_graph_compile_options_t options) {
    if (options.size == sizeof(Options))
        delete static_cast<Options *>(options.data);
}
void BNNSGraphCompileOptionsSetTargetSingleThread(bnns_graph_compile_options_t options,
                                                  bool value) {
    if (options.data && options.size == sizeof(Options))
        static_cast<Options *>(options.data)->singleThread = value;
}
bool BNNSGraphCompileOptionsGetTargetSingleThread(bnns_graph_compile_options_t options) {
    return options.data && options.size == sizeof(Options) &&
           static_cast<Options *>(options.data)->singleThread;
}
bnns_graph_t BNNSGraphCompileFromFile(const char *filename, const char *function,
                                      bnns_graph_compile_options_t options) {
    try {
        require(!options.data || options.size == sizeof(Options), "Invalid BNNS compile options");
        std::string resolved;
        auto plan = loadPlan(filename, function, resolved);
        for (const auto &feature : plan->inputs)
            tensorFor(feature);
        for (const auto &feature : plan->outputs)
            tensorFor(feature);
        auto compiled = plan->compiled();
        GraphHeader header{};
        memcpy(header.magic, "MINEBNNS", 8);
        header.version = 1;
        header.flags = BNNSGraphCompileOptionsGetTargetSingleThread(options) ? 1 : 0;
        header.inputs = uint32_t(plan->inputs.size());
        header.outputs = uint32_t(plan->outputs.size());
        header.nameOffsets = sizeof(header);
        std::vector<uint8_t> bytes(sizeof(header) +
                                   (plan->inputs.size() + plan->outputs.size()) * sizeof(uint64_t));
        header.functionOffset = appendName(bytes, resolved);
        size_t index = 0;
        for (const auto *features : {&plan->outputs, &plan->inputs})
            for (const auto &feature : *features) {
                uint64_t offset = appendName(bytes, feature.name);
                memcpy(bytes.data() + size_t(header.nameOffsets) + index++ * sizeof(offset),
                       &offset, sizeof(offset));
            }
        header.planOffset = bytes.size();
        header.planSize = compiled.size();
        bytes.insert(bytes.end(), compiled.begin(), compiled.end());
        memcpy(bytes.data(), &header, sizeof(header));
        Allocation storage(malloc(bytes.size()));
        require(bool(storage), "Cannot allocate BNNS graph");
        memcpy(storage.get(), bytes.data(), bytes.size());
        return {storage.release(), bytes.size()};
    } catch (...) {
        failure();
        return {};
    }
}
size_t BNNSGraphGetInputCount(bnns_graph_t graph, const char *function) {
    try {
        GraphView view(graph);
        view.checkFunction(function);
        return view.header.inputs;
    } catch (...) {
        failure();
        return SIZE_MAX;
    }
}
size_t BNNSGraphGetOutputCount(bnns_graph_t graph, const char *function) {
    try {
        GraphView view(graph);
        view.checkFunction(function);
        return view.header.outputs;
    } catch (...) {
        failure();
        return SIZE_MAX;
    }
}
size_t BNNSGraphGetArgumentCount(bnns_graph_t graph, const char *function) {
    try {
        GraphView view(graph);
        view.checkFunction(function);
        return size_t(view.header.inputs) + view.header.outputs;
    } catch (...) {
        failure();
        return SIZE_MAX;
    }
}
size_t BNNSGraphGetFunctionCount(bnns_graph_t graph) {
    try {
        GraphView view(graph);
        return 1;
    } catch (...) {
        failure();
        return SIZE_MAX;
    }
}
int BNNSGraphGetInputNames(bnns_graph_t graph, const char *function, size_t count,
                           const char **names) {
    try {
        GraphView view(graph);
        view.checkFunction(function);
        require(names || !count, "Missing BNNS names buffer");
        for (size_t i = 0; i < std::min(count, size_t(view.header.inputs)); ++i)
            names[i] = view.name(size_t(view.header.outputs) + i);
        return 0;
    } catch (...) {
        failure();
        return -1;
    }
}
int BNNSGraphGetOutputNames(bnns_graph_t graph, const char *function, size_t count,
                            const char **names) {
    try {
        GraphView view(graph);
        view.checkFunction(function);
        require(names || !count, "Missing BNNS names buffer");
        for (size_t i = 0; i < std::min(count, size_t(view.header.outputs)); ++i)
            names[i] = view.name(i);
        return 0;
    } catch (...) {
        failure();
        return -1;
    }
}
int BNNSGraphGetArgumentNames(bnns_graph_t graph, const char *function, size_t count,
                              const char **names) {
    try {
        GraphView view(graph);
        view.checkFunction(function);
        require(names || !count, "Missing BNNS names buffer");
        for (size_t i = 0; i < std::min(count, size_t(view.header.inputs) + view.header.outputs);
             ++i)
            names[i] = view.name(i);
        return 0;
    } catch (...) {
        failure();
        return -1;
    }
}
size_t BNNSGraphGetArgumentPosition(bnns_graph_t graph, const char *function,
                                    const char *argument) {
    try {
        GraphView view(graph);
        view.checkFunction(function);
        require(argument, "Missing BNNS argument name");
        for (size_t i = 0; i < size_t(view.header.inputs) + view.header.outputs; ++i)
            if (!strcmp(argument, view.name(i)))
                return i;
        return SIZE_MAX;
    } catch (...) {
        failure();
        return SIZE_MAX;
    }
}
bnns_graph_context_t BNNSGraphContextMake(bnns_graph_t graph) {
    try {
        GraphView view(graph);
        std::unique_ptr<Context> context(new Context);
        context->plan = Plan::fromCompiled(view.plan());
        context->function = view.text(view.header.functionOffset);
        return {context.release(), sizeof(Context)};
    } catch (...) {
        failure();
        return {};
    }
}
void BNNSGraphContextDestroy(bnns_graph_context_t context) {
    if (context.size == sizeof(Context))
        delete static_cast<Context *>(context.data);
}
int BNNSGraphContextSetArgumentType(bnns_graph_context_t context, BNNSGraphArgumentType type) {
    try {
        require(type == BNNSGraphArgumentTypePointer || type == BNNSGraphArgumentTypeTensor,
                "Unknown BNNS argument type");
        contextFor(context).argumentType = type;
        return 0;
    } catch (...) {
        failure();
        return -1;
    }
}
size_t BNNSTensorGetAllocationSize(const BNNSTensor *tensor) {
    try {
        require(tensor, "Missing BNNS tensor");
        return allocationSize(*tensor);
    } catch (...) {
        failure();
        return SIZE_MAX;
    }
}
int BNNSGraphContextGetTensor(bnns_graph_context_t context, const char *function,
                              const char *argument, bool fillKnownShapes, BNNSTensor *tensor) {
    try {
        Context &value = contextFor(context);
        value.checkFunction(function);
        require(argument && tensor, "Missing BNNS tensor query argument");
        for (const auto *features : {&value.plan->inputs, &value.plan->outputs})
            for (const Feature &feature : *features)
                if (feature.name == argument) {
                    BNNSTensor result = tensorFor(feature);
                    result.data = tensor->data;
                    *tensor = result;
                    return 0;
                }
        throw Error(Error::Input, "BNNS tensor name not found");
    } catch (...) {
        failure();
        return -1;
    }
}
size_t BNNSGraphContextGetWorkspaceSize(bnns_graph_context_t context, const char *function) {
    try {
        contextFor(context).checkFunction(function);
        return 0;
    } catch (...) {
        failure();
        return SIZE_MAX;
    }
}
int BNNSGraphContextExecute(bnns_graph_context_t context, const char *function, size_t count,
                            bnns_graph_argument_t *arguments, size_t workspaceSize,
                            char *workspace) {
    try {
        Context &value = contextFor(context);
        value.checkFunction(function);
        const auto &inputs = value.plan->inputs, &outputs = value.plan->outputs;
        require(arguments && count == inputs.size() + outputs.size(),
                "BNNS execute argument count mismatch", Error::Input);
        long page = sysconf(_SC_PAGESIZE);
        require(workspace ? page > 0 && uintptr_t(workspace) % size_t(page) == 0
                          : workspaceSize == 0,
                "Invalid BNNS workspace alignment/size", Error::Input);
        // Tensor temporaries are currently owned by the shared CPU executor.
        std::unordered_map<std::string, Tensor> provided;
        for (size_t i = 0; i < inputs.size(); ++i)
            provided.emplace(inputs[i].name, TensorView(inputs[i], arguments[outputs.size() + i],
                                                        value.argumentType, false)
                                                 .read());
        std::vector<TensorView> targets;
        std::vector<Allocation> allocations;
        for (size_t i = 0; i < outputs.size(); ++i) {
            targets.emplace_back(outputs[i], arguments[i], value.argumentType, true);
            if (!targets.back().descriptor.data) {
                Allocation allocation(malloc(targets.back().descriptor.data_size_in_bytes));
                require(bool(allocation), "Cannot allocate BNNS output");
                targets.back().descriptor.data = allocation.get();
                allocations.push_back(std::move(allocation));
            }
        }
        auto computed = value.plan->predict(provided);
        for (size_t i = 0; i < outputs.size(); ++i)
            targets[i].write(computed.at(outputs[i].name));
        value.outputs = std::move(allocations);
        for (size_t i = 0; i < outputs.size(); ++i) {
            if (value.argumentType == BNNSGraphArgumentTypeTensor)
                *arguments[i].tensor = targets[i].descriptor;
            else {
                arguments[i].data_ptr = targets[i].descriptor.data;
                arguments[i].data_ptr_size = targets[i].descriptor.data_size_in_bytes;
            }
        }
        return 0;
    } catch (...) {
        failure();
        return -1;
    }
}
}
