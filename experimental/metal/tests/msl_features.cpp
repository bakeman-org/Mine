// SPDX-License-Identifier: MIT -- authored MSL feature fixtures with independent
// CPU oracles. Covers integer/bitwise arithmetic, loops, switch, early discard,
// sampler filter/address state, texture variants and multiple color outputs.
// All fixtures are written for this test; no application shader body is used.
#include "../include/mine_msl.h"
#include <algorithm>
#include <array>
#include <cmath>
#include <cstring>
#include <cstdlib>
#include <fstream>
#include <iostream>
#include <iterator>
#include <stdexcept>
#include <string>
#include <vector>
#include <vulkan/vulkan.h>

static unsigned checks;
static void need(bool b, const char *m) {
    if (!b) throw std::runtime_error(m);
    checks++;
}
static void ok(VkResult r, const char *m) {
    if (r != VK_SUCCESS) throw std::runtime_error(std::string(m) + ": " + std::to_string(r));
    checks++;
}

static const char *controlFixture = R"(
#include <metal_stdlib>
using namespace metal;
struct VertexIn { float4 position [[attribute(0)]]; };
struct VertexOut { float4 position [[position]]; float coord [[user(locn0)]]; };
struct PixelIn { float coord [[user(locn0)]]; };
struct PixelOut { float4 color [[color(0)]]; };
template<class T, typename S> inline T scaled(T value, S factor) {
  T product = value * factor;
  return product;
}
void writeUnless(thread float &value, float replacement, bool skip) {
  if (skip) { return; }
  value = replacement;
}
void observeWrite(thread float &value, thread const float &alias, thread float2 &pair, float scale) {
  writeUnless(value, scale, false);
  pair = float2(alias, value);
  writeUnless(value, 0.0, true);
}
void writeColor(thread float4 &pixel, float red, float green, float blue) {
  pixel = float4(red, green, blue, 1.0);
}
bool advance(thread float &calls) {
  calls = calls + 1.0;
  return true;
}
vertex VertexOut controlVertex(VertexIn in [[stage_in]]) {
  VertexOut out = {};
  out.position = in.position;
  out.coord = in.position.x;
  return out;
}
fragment PixelOut controlFragment(PixelIn in [[stage_in]]) {
  PixelOut out = {};
  int mode = 0;
  float acc = 0.0;
  for (int i = 1; i <= 8; ++i) {
    mode += i & 3;
    acc = acc + 1.0;
    if (i == 5) { acc = acc + 10.0; }
  }
  uint packed = (uint(mode) << 3) ^ 0x11u;
  bool select = (packed & 4u) != 0u;
  float scale = select ? 0.25 : 0.75;
  switch (mode) {
    case 0: scale = 0.0; break;
    case 8: scale = scale + 1.0; break;
    case 9: scale = scale + 2.0; break;
    default: scale = scale * 0.5; break;
  }
  float value = 0.0;
  float2 pair = float2(0.0, 0.0);
  observeWrite(value, value, pair, scale);
  // The triangle's varying x always exceeds -2, but the shader must evaluate it.
  float calls = 0.0;
  bool inside = in.coord > -2.0;
  bool first = inside ? true : advance(calls);
  bool second = !inside ? advance(calls) : true;
  bool neither = !inside && advance(calls);
  bool either = inside || advance(calls);
  int rounds = 0;
  while (rounds < 2 && advance(calls)) { rounds += 1; }
  bool ordered = first && second && !neither && either && calls == 2.0;
  // All three reads must see scale, including the const alias after the write.
  float2 measured = scaled(pair + pair, 0.5);
  writeColor(out.color, ordered ? acc / 18.0 : 0.0, float(mode) / 16.0,
             (measured.x + measured.y + scaled(value, 1.0)) / 3.0);
  return out;
}
)";

static const char *discardFixture = R"(
#include <metal_stdlib>
using namespace metal;
struct VertexIn { float4 position [[attribute(0)]]; };
struct VertexOut {
  float4 position [[position]];
  float2 coord [[user(locn0)]];
  float firstX [[user(locn1), flat]];
};
struct PixelOut { float4 color [[color(0)]]; };
struct DiscardIn {
  float2 coord [[user(locn0)]];
  float firstX [[flat]] [[user(locn1)]];
};
vertex VertexOut discardVertex(VertexIn in [[stage_in]]) {
  VertexOut out = {};
  out.position = in.position;
  out.firstX = in.position.x;
  out.coord = float2((in.position.x + 1.0) * 0.5, (1.0 - in.position.y) * 0.5);
  return out;
}
fragment PixelOut discardFragment(DiscardIn in [[stage_in]]) {
  PixelOut out = {};
  if (in.coord.x < 0.5) { discard_fragment(); }
  float band = 0.75 - 0.5 * float(in.coord.y > 0.5);
  float2 tail = in.coord.y > 0.5 ? float2(0.125, 1.0) : float2(0.25, 1.0);
  out.color = float4(band, float(in.firstX < -0.7), tail);
  return out;
}
)";

static const char *samplerFixture = R"(
#include <metal_stdlib>
using namespace metal;
struct VertexIn { float4 position [[attribute(0)]]; };
struct VertexOut { float4 position [[position]]; float2 uv [[user(locn0)]]; };
struct PixelOut { float4 color [[color(0)]]; };
struct SamplerIn { float2 uv [[user(locn0)]]; };
vertex VertexOut samplerVertex(VertexIn in [[stage_in]]) {
  VertexOut out = {};
  out.position = in.position;
  out.uv = float2((in.position.x + 1.0) * 0.5, (1.0 - in.position.y) * 0.5);
  return out;
}
fragment PixelOut samplerFragment(SamplerIn in [[stage_in]],
                                  texture2d<float> image [[texture(0)]],
                                  sampler state [[sampler(0)]]) {
  PixelOut out = {};
  out.color = image.sample(state, in.uv);
  return out;
}
)";

static const char *mrtFixture = R"(
#include <metal_stdlib>
using namespace metal;
struct VertexIn { float4 position [[attribute(0)]]; };
struct VertexOut { float4 position [[position]]; };
struct PixelOut { float4 first [[color(0)]]; float4 second [[color(1)]]; };
vertex VertexOut mrtVertex(VertexIn in [[stage_in]]) {
  VertexOut out = {};
  out.position = in.position;
  return out;
}
fragment PixelOut mrtFragment() {
  PixelOut out = {};
  out.first = float4(0.25, 0.5, 0.75, 1.0);
  out.second = float4(0.5, 0.25, 1.0, 0.5);
  return out;
}
)";

struct Buffer {
    VkBuffer object{};
    VkDeviceMemory memory{};
    void *mapped{};
};

struct Image {
    VkImage object{};
    VkDeviceMemory memory{};
    VkImageView view{};
};

struct Harness {
    VkInstance instance{};
    VkPhysicalDevice physical{};
    VkPhysicalDeviceProperties properties{};
    VkDevice device{};
    VkQueue queue{};
    uint32_t family{};
    VkPhysicalDeviceMemoryProperties memory{};
    VkCommandPool pool{};
    VkCommandBuffer command{};
    VkFence fence{};
    std::vector<Buffer> buffers;
    std::vector<Image> images;
    std::vector<VkShaderModule> shaders;
    static constexpr unsigned W = 64, H = 64;

    uint32_t memoryType(uint32_t bits, VkMemoryPropertyFlags flags) {
        for (unsigned i = 0; i < memory.memoryTypeCount; i++)
            if ((bits & (1u << i)) && (memory.memoryTypes[i].propertyFlags & flags) == flags)
                return i;
        throw std::runtime_error("memory type unavailable");
    }
    unsigned buffer(size_t bytes, VkBufferUsageFlags usage, const void *data = nullptr) {
        Buffer b;
        VkBufferCreateInfo c{VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO};
        c.size = bytes;
        c.usage = usage;
        c.sharingMode = VK_SHARING_MODE_EXCLUSIVE;
        ok(vkCreateBuffer(device, &c, nullptr, &b.object), "buffer");
        VkMemoryRequirements req;
        vkGetBufferMemoryRequirements(device, b.object, &req);
        VkMemoryAllocateInfo alloc{VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO};
        alloc.allocationSize = req.size;
        alloc.memoryTypeIndex = memoryType(req.memoryTypeBits,
            VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT);
        ok(vkAllocateMemory(device, &alloc, nullptr, &b.memory), "buffer allocate");
        ok(vkBindBufferMemory(device, b.object, b.memory, 0), "buffer bind");
        ok(vkMapMemory(device, b.memory, 0, bytes, 0, &b.mapped), "map");
        if (data) memcpy(b.mapped, data, bytes);
        buffers.push_back(b);
        return unsigned(buffers.size() - 1);
    }
    unsigned image(VkFormat format, VkImageUsageFlags usage, VkImageAspectFlags aspect,
                   uint32_t width = W, uint32_t height = H) {
        Image i;
        VkImageCreateInfo c{VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO};
        c.imageType = VK_IMAGE_TYPE_2D;
        c.format = format;
        c.extent = {width, height, 1};
        c.mipLevels = c.arrayLayers = 1;
        c.samples = VK_SAMPLE_COUNT_1_BIT;
        c.tiling = VK_IMAGE_TILING_OPTIMAL;
        c.usage = usage;
        c.sharingMode = VK_SHARING_MODE_EXCLUSIVE;
        c.initialLayout = VK_IMAGE_LAYOUT_UNDEFINED;
        ok(vkCreateImage(device, &c, nullptr, &i.object), "image");
        VkMemoryRequirements req;
        vkGetImageMemoryRequirements(device, i.object, &req);
        VkMemoryAllocateInfo alloc{VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO};
        alloc.allocationSize = req.size;
        alloc.memoryTypeIndex = memoryType(req.memoryTypeBits, VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT);
        ok(vkAllocateMemory(device, &alloc, nullptr, &i.memory), "image allocate");
        ok(vkBindImageMemory(device, i.object, i.memory, 0), "image bind");
        VkImageViewCreateInfo v{VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO};
        v.image = i.object;
        v.viewType = VK_IMAGE_VIEW_TYPE_2D;
        v.format = format;
        v.subresourceRange = {aspect, 0, 1, 0, 1};
        ok(vkCreateImageView(device, &v, nullptr, &i.view), "view");
        images.push_back(i);
        return unsigned(images.size() - 1);
    }
    VkShaderModule shader(mine_msl_module *m) {
        size_t n;
        auto words = mine_msl_module_words(m, &n);
        VkShaderModuleCreateInfo c{VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO};
        c.codeSize = n * 4;
        c.pCode = words;
        VkShaderModule s;
        ok(vkCreateShaderModule(device, &c, nullptr, &s), "shader module");
        shaders.push_back(s);
        return s;
    }
    void init() {
        VkApplicationInfo a{VK_STRUCTURE_TYPE_APPLICATION_INFO};
        a.pApplicationName = "Mine authored MSL feature test";
        a.apiVersion = VK_API_VERSION_1_0;
        VkInstanceCreateInfo c{VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO};
        c.pApplicationInfo = &a;
        ok(vkCreateInstance(&c, nullptr, &instance), "instance");
        uint32_t n;
        ok(vkEnumeratePhysicalDevices(instance, &n, nullptr), "enumerate");
        std::vector<VkPhysicalDevice> devices(n);
        ok(vkEnumeratePhysicalDevices(instance, &n, devices.data()), "devices");
        const char *selected = std::getenv("MINE_METAL_TEST_VENDOR");
        uint32_t vendor = selected ? uint32_t(std::stoul(selected, nullptr, 0)) : 0;
        for (auto d : devices) {
            VkPhysicalDeviceProperties props;
            vkGetPhysicalDeviceProperties(d, &props);
            if (props.deviceType == VK_PHYSICAL_DEVICE_TYPE_CPU || (vendor && props.vendorID != vendor))
                continue;
            uint32_t count;
            vkGetPhysicalDeviceQueueFamilyProperties(d, &count, nullptr);
            std::vector<VkQueueFamilyProperties> qs(count);
            vkGetPhysicalDeviceQueueFamilyProperties(d, &count, qs.data());
            for (unsigned j = 0; j < count; j++)
                if (qs[j].queueFlags & VK_QUEUE_GRAPHICS_BIT) {
                    physical = d;
                    properties = props;
                    family = j;
                    break;
                }
            if (physical) break;
        }
        need(physical != VK_NULL_HANDLE,
             "real matching graphics hardware required; software fallback disabled");
        vkGetPhysicalDeviceMemoryProperties(physical, &memory);
        float priority = 1;
        VkDeviceQueueCreateInfo q{VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO};
        q.queueFamilyIndex = family;
        q.queueCount = 1;
        q.pQueuePriorities = &priority;
        VkDeviceCreateInfo d{VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO};
        d.queueCreateInfoCount = 1;
        d.pQueueCreateInfos = &q;
        ok(vkCreateDevice(physical, &d, nullptr, &device), "device");
        vkGetDeviceQueue(device, family, 0, &queue);
        VkCommandPoolCreateInfo p{VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO};
        p.queueFamilyIndex = family;
        p.flags = VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT;
        ok(vkCreateCommandPool(device, &p, nullptr, &pool), "pool");
        VkCommandBufferAllocateInfo ba{VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO};
        ba.commandPool = pool;
        ba.level = VK_COMMAND_BUFFER_LEVEL_PRIMARY;
        ba.commandBufferCount = 1;
        ok(vkAllocateCommandBuffers(device, &ba, &command), "command");
        VkFenceCreateInfo fi{VK_STRUCTURE_TYPE_FENCE_CREATE_INFO};
        ok(vkCreateFence(device, &fi, nullptr, &fence), "fence");
    }
    ~Harness() {
        if (device) {
            vkDeviceWaitIdle(device);
            for (auto s : shaders) vkDestroyShaderModule(device, s, nullptr);
            for (auto &i : images) {
                vkDestroyImageView(device, i.view, nullptr);
                vkDestroyImage(device, i.object, nullptr);
                vkFreeMemory(device, i.memory, nullptr);
            }
            for (auto &b : buffers) {
                vkUnmapMemory(device, b.memory);
                vkDestroyBuffer(device, b.object, nullptr);
                vkFreeMemory(device, b.memory, nullptr);
            }
            if (fence) vkDestroyFence(device, fence, nullptr);
            if (pool) vkDestroyCommandPool(device, pool, nullptr);
            vkDestroyDevice(device, nullptr);
        }
        if (instance) vkDestroyInstance(instance, nullptr);
    }
};

struct Pipeline {
    VkRenderPass pass{};
    VkFramebuffer framebuffer{};
    VkPipelineLayout layout{};
    VkPipeline pipeline{};
    VkDescriptorPool descriptorPool{};
    VkDescriptorSetLayout setLayout{};
    VkDescriptorSet set{};
    std::vector<unsigned> attachments;
    unsigned readback{};
};

static mine_msl_module *compileStage(const std::string &source, const char *entry, unsigned stage) {
    mine_msl_library *l{};
    char d[4096];
    int c = mine_msl_parse_library(source.data(), source.size(), &l, d, sizeof d);
    if (c) throw std::runtime_error(d);
    mine_msl_options o{sizeof(o), stage, 0, 0};
    mine_msl_module *m{};
    c = mine_msl_compile_stage(l, entry, &o, &m, d, sizeof d);
    mine_msl_library_destroy(l);
    if (c) throw std::runtime_error(d);
    return m;
}

static std::vector<unsigned char> readImage(Harness &t, unsigned readback, unsigned width,
                                            unsigned height) {
    std::vector<unsigned char> pixels(size_t(width) * height * 4);
    memcpy(pixels.data(), t.buffers[readback].mapped, pixels.size());
    return pixels;
}

static int runControl(Harness &t, const std::string &source, unsigned vb) {
    auto *v = compileStage(source, "controlVertex", MINE_MSL_VERTEX);
    auto *f = compileStage(source, "controlFragment", MINE_MSL_FRAGMENT);
    unsigned color = t.image(VK_FORMAT_R8G8B8A8_UNORM,
        VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | VK_IMAGE_USAGE_TRANSFER_SRC_BIT,
        VK_IMAGE_ASPECT_COLOR_BIT);
    VkAttachmentDescription att{};
    att.format = VK_FORMAT_R8G8B8A8_UNORM;
    att.samples = VK_SAMPLE_COUNT_1_BIT;
    att.loadOp = VK_ATTACHMENT_LOAD_OP_CLEAR;
    att.storeOp = VK_ATTACHMENT_STORE_OP_STORE;
    att.initialLayout = VK_IMAGE_LAYOUT_UNDEFINED;
    att.finalLayout = VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL;
    VkAttachmentReference ref{0, VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL};
    VkSubpassDescription sub{};
    sub.pipelineBindPoint = VK_PIPELINE_BIND_POINT_GRAPHICS;
    sub.colorAttachmentCount = 1;
    sub.pColorAttachments = &ref;
    VkSubpassDependency dep{};
    dep.srcSubpass = VK_SUBPASS_EXTERNAL;
    dep.dstSubpass = 0;
    dep.srcStageMask = VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT;
    dep.dstStageMask = VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT;
    dep.dstAccessMask = VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT;
    dep.dstAccessMask = VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT;
    VkRenderPassCreateInfo rp{VK_STRUCTURE_TYPE_RENDER_PASS_CREATE_INFO};
    rp.attachmentCount = 1;
    rp.pAttachments = &att;
    rp.subpassCount = 1;
    rp.pSubpasses = &sub;
    rp.dependencyCount = 1;
    rp.pDependencies = &dep;
    Pipeline p;
    ok(vkCreateRenderPass(t.device, &rp, nullptr, &p.pass), "pass");
    VkFramebufferCreateInfo fb{VK_STRUCTURE_TYPE_FRAMEBUFFER_CREATE_INFO};
    fb.renderPass = p.pass;
    fb.attachmentCount = 1;
    fb.pAttachments = &t.images[color].view;
    fb.width = Harness::W;
    fb.height = Harness::H;
    fb.layers = 1;
    ok(vkCreateFramebuffer(t.device, &fb, nullptr, &p.framebuffer), "framebuffer");
    VkDescriptorSetLayoutCreateInfo sl{VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO};
    ok(vkCreateDescriptorSetLayout(t.device, &sl, nullptr, &p.setLayout), "set layout");
    VkPipelineLayoutCreateInfo pl{VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO};
    pl.setLayoutCount = 1;
    pl.pSetLayouts = &p.setLayout;
    ok(vkCreatePipelineLayout(t.device, &pl, nullptr, &p.layout), "pipeline layout");
    VkPipelineShaderStageCreateInfo stages[2]{};
    stages[0].sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO;
    stages[0].stage = VK_SHADER_STAGE_VERTEX_BIT;
    stages[0].module = t.shader(v);
    stages[0].pName = mine_msl_module_entry(v);
    stages[1].sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO;
    stages[1].stage = VK_SHADER_STAGE_FRAGMENT_BIT;
    stages[1].module = t.shader(f);
    stages[1].pName = mine_msl_module_entry(f);
    VkVertexInputBindingDescription binding{0, 16, VK_VERTEX_INPUT_RATE_VERTEX};
    VkVertexInputAttributeDescription attribute{0, 0, VK_FORMAT_R32G32B32A32_SFLOAT, 0};
    VkPipelineVertexInputStateCreateInfo vi{VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO};
    vi.vertexBindingDescriptionCount = 1;
    vi.pVertexBindingDescriptions = &binding;
    vi.vertexAttributeDescriptionCount = 1;
    vi.pVertexAttributeDescriptions = &attribute;
    VkPipelineInputAssemblyStateCreateInfo ia{VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO};
    ia.topology = VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST;
    VkViewport viewport{0, 0, float(Harness::W), float(Harness::H), 0, 1};
    VkRect2D scissor{{0, 0}, {Harness::W, Harness::H}};
    VkPipelineViewportStateCreateInfo vp{VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO};
    vp.viewportCount = vp.scissorCount = 1;
    vp.pViewports = &viewport;
    vp.pScissors = &scissor;
    VkPipelineRasterizationStateCreateInfo rs{VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO};
    rs.polygonMode = VK_POLYGON_MODE_FILL;
    rs.cullMode = VK_CULL_MODE_NONE;
    rs.frontFace = VK_FRONT_FACE_CLOCKWISE;
    rs.lineWidth = 1;
    VkPipelineMultisampleStateCreateInfo ms{VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO};
    ms.rasterizationSamples = VK_SAMPLE_COUNT_1_BIT;
    VkPipelineDepthStencilStateCreateInfo ds{VK_STRUCTURE_TYPE_PIPELINE_DEPTH_STENCIL_STATE_CREATE_INFO};
    VkPipelineColorBlendAttachmentState blend{};
    blend.colorWriteMask = 15;
    VkPipelineColorBlendStateCreateInfo cb{VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO};
    cb.attachmentCount = 1;
    cb.pAttachments = &blend;
    VkGraphicsPipelineCreateInfo pc{VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO};
    pc.stageCount = 2;
    pc.pStages = stages;
    pc.pVertexInputState = &vi;
    pc.pInputAssemblyState = &ia;
    pc.pViewportState = &vp;
    pc.pRasterizationState = &rs;
    pc.pMultisampleState = &ms;
    pc.pDepthStencilState = &ds;
    pc.pColorBlendState = &cb;
    pc.layout = p.layout;
    pc.renderPass = p.pass;
    ok(vkCreateGraphicsPipelines(t.device, VK_NULL_HANDLE, 1, &pc, nullptr, &p.pipeline), "pipeline");
    unsigned rb = t.buffer(size_t(Harness::W) * Harness::H * 4, VK_BUFFER_USAGE_TRANSFER_DST_BIT);
    ok(vkResetCommandBuffer(t.command, 0), "command reset");
    VkCommandBufferBeginInfo begin{VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO};
    ok(vkBeginCommandBuffer(t.command, &begin), "begin");
    VkClearValue clear{};
    clear.color = {{0, 0, 0, 1}};
    VkRenderPassBeginInfo rbi{VK_STRUCTURE_TYPE_RENDER_PASS_BEGIN_INFO};
    rbi.renderPass = p.pass;
    rbi.framebuffer = p.framebuffer;
    rbi.renderArea = {{0, 0}, {Harness::W, Harness::H}};
    rbi.clearValueCount = 1;
    rbi.pClearValues = &clear;
    vkCmdBeginRenderPass(t.command, &rbi, VK_SUBPASS_CONTENTS_INLINE);
    vkCmdBindPipeline(t.command, VK_PIPELINE_BIND_POINT_GRAPHICS, p.pipeline);
    VkDeviceSize zero = 0;
    vkCmdBindVertexBuffers(t.command, 0, 1, &t.buffers[vb].object, &zero);
    vkCmdDraw(t.command, 3, 1, 0, 0);
    vkCmdEndRenderPass(t.command);
    VkBufferImageCopy copy{};
    copy.imageSubresource = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 0, 1};
    copy.imageExtent = {Harness::W, Harness::H, 1};
    vkCmdCopyImageToBuffer(t.command, t.images[color].object, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
                           t.buffers[rb].object, 1, &copy);
    VkBufferMemoryBarrier barrier{VK_STRUCTURE_TYPE_BUFFER_MEMORY_BARRIER};
    barrier.srcAccessMask = VK_ACCESS_TRANSFER_WRITE_BIT;
    barrier.dstAccessMask = VK_ACCESS_HOST_READ_BIT;
    barrier.srcQueueFamilyIndex = barrier.dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
    barrier.buffer = t.buffers[rb].object;
    barrier.size = VK_WHOLE_SIZE;
    vkCmdPipelineBarrier(t.command, VK_PIPELINE_STAGE_TRANSFER_BIT, VK_PIPELINE_STAGE_HOST_BIT, 0,
                         0, nullptr, 1, &barrier, 0, nullptr);
    ok(vkEndCommandBuffer(t.command), "end");
    VkSubmitInfo submit{VK_STRUCTURE_TYPE_SUBMIT_INFO};
    submit.commandBufferCount = 1;
    submit.pCommandBuffers = &t.command;
    ok(vkQueueSubmit(t.queue, 1, &submit, t.fence), "submit");
    ok(vkWaitForFences(t.device, 1, &t.fence, VK_TRUE, 10'000'000'000ull), "wait");
    ok(vkResetFences(t.device, 1, &t.fence), "reset");
    auto pixels = readImage(t, rb, Harness::W, Harness::H);
    // Oracle: evaluate the authored integer/loop/switch logic directly in C++.
    int mode = 0;
    double acc = 0.0;
    for (int i = 1; i <= 8; ++i) {
        mode += i & 3;
        acc = acc + 1.0;
        if (i == 5) acc = acc + 10.0;
    }
    uint32_t packed = (uint32_t(mode) << 3) ^ 0x11u;
    bool select = (packed & 4u) != 0u;
    double scale = select ? 0.25 : 0.75;
    switch (mode) {
        case 0: scale = 0.0; break;
        case 8: scale = scale + 1.0; break;
        case 9: scale = scale + 2.0; break;
        default: scale = scale * 0.5; break;
    }
    unsigned char expected[4] = {
        (unsigned char)std::lround(std::clamp(acc / 18.0, 0.0, 1.0) * 255.0),
        (unsigned char)std::lround(std::clamp(double(mode) / 16.0, 0.0, 1.0) * 255.0),
        (unsigned char)std::lround(std::clamp(scale, 0.0, 1.0) * 255.0), 255};
    unsigned mismatches = 0, sampled = 0;
    // Authored triangle in framebuffer space after one Metal Y flip.
    const double ax = 6.4, ay = 56, bx = 57.6, by = 56, cx = 32, cy = 6.4;
    const double den = (by - cy) * (ax - cx) + (cx - bx) * (ay - cy);
    for (unsigned y = 0; y < Harness::H; y++)
        for (unsigned x = 0; x < Harness::W; x++) {
            double px = x + .5, py = y + .5;
            double wa = ((by - cy) * (px - cx) + (cx - bx) * (py - cy)) / den;
            double wb = ((cy - ay) * (px - cx) + (ax - cx) * (py - cy)) / den;
            auto *p = &pixels[(y * Harness::W + x) * 4];
            if (wa > 0 && wb > 0 && 1 - wa - wb > 0) {
                sampled++;
                for (unsigned c = 0; c < 4; c++) {
                    int delta = int(p[c]) - int(expected[c]);
                    if (delta < -1 || delta > 1) mismatches++;
                }
            } else if (p[0] != 0 || p[1] != 0 || p[2] != 0 || p[3] != 255) {
                mismatches++;
            }
        }
    need(sampled > 1000, "control fixture covered the framebuffer");
    need(mismatches == 0, "integer/loop/switch/ternary result differs from the CPU oracle");
    std::cout << "{\"case\":\"integer_loop_switch_ternary\",\"mode\":" << mode
              << ",\"pixels\":" << sampled << ",\"mismatches\":" << mismatches
              << ",\"expected\":[" << unsigned(expected[0]) << "," << unsigned(expected[1]) << ","
              << unsigned(expected[2]) << "],\"device\":\"" << t.properties.deviceName << "\"}\n";
    vkDestroyPipeline(t.device, p.pipeline, nullptr);
    vkDestroyPipelineLayout(t.device, p.layout, nullptr);
    vkDestroyDescriptorSetLayout(t.device, p.setLayout, nullptr);
    vkDestroyFramebuffer(t.device, p.framebuffer, nullptr);
    vkDestroyRenderPass(t.device, p.pass, nullptr);
    mine_msl_module_destroy(v);
    mine_msl_module_destroy(f);
    return 0;
}

static int runDiscard(Harness &t, const std::string &source, unsigned vb) {
    auto *v = compileStage(source, "discardVertex", MINE_MSL_VERTEX);
    auto *f = compileStage(source, "discardFragment", MINE_MSL_FRAGMENT);
    unsigned color = t.image(VK_FORMAT_R8G8B8A8_UNORM,
        VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | VK_IMAGE_USAGE_TRANSFER_SRC_BIT,
        VK_IMAGE_ASPECT_COLOR_BIT);
    // Reuse the control pass helpers inline; this keeps one self-contained pass.
    VkAttachmentDescription att{};
    att.format = VK_FORMAT_R8G8B8A8_UNORM;
    att.samples = VK_SAMPLE_COUNT_1_BIT;
    att.loadOp = VK_ATTACHMENT_LOAD_OP_CLEAR;
    att.storeOp = VK_ATTACHMENT_STORE_OP_STORE;
    att.initialLayout = VK_IMAGE_LAYOUT_UNDEFINED;
    att.finalLayout = VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL;
    VkAttachmentReference ref{0, VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL};
    VkSubpassDescription sub{};
    sub.pipelineBindPoint = VK_PIPELINE_BIND_POINT_GRAPHICS;
    sub.colorAttachmentCount = 1;
    sub.pColorAttachments = &ref;
    VkSubpassDependency dep{};
    dep.srcSubpass = VK_SUBPASS_EXTERNAL;
    dep.dstSubpass = 0;
    dep.srcStageMask = VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT;
    dep.dstStageMask = VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT;
    dep.dstAccessMask = VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT;
    VkRenderPassCreateInfo rp{VK_STRUCTURE_TYPE_RENDER_PASS_CREATE_INFO};
    rp.attachmentCount = 1;
    rp.pAttachments = &att;
    rp.subpassCount = 1;
    rp.pSubpasses = &sub;
    rp.dependencyCount = 1;
    rp.pDependencies = &dep;
    VkRenderPass pass{};
    ok(vkCreateRenderPass(t.device, &rp, nullptr, &pass), "discard pass");
    VkFramebuffer fb{};
    VkFramebufferCreateInfo fbi{VK_STRUCTURE_TYPE_FRAMEBUFFER_CREATE_INFO};
    fbi.renderPass = pass;
    fbi.attachmentCount = 1;
    fbi.pAttachments = &t.images[color].view;
    fbi.width = Harness::W;
    fbi.height = Harness::H;
    fbi.layers = 1;
    ok(vkCreateFramebuffer(t.device, &fbi, nullptr, &fb), "discard framebuffer");
    VkDescriptorSetLayout setLayout{};
    VkDescriptorSetLayoutCreateInfo sl{VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO};
    ok(vkCreateDescriptorSetLayout(t.device, &sl, nullptr, &setLayout), "discard set layout");
    VkPipelineLayout layout{};
    VkPipelineLayoutCreateInfo pl{VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO};
    pl.setLayoutCount = 1;
    pl.pSetLayouts = &setLayout;
    ok(vkCreatePipelineLayout(t.device, &pl, nullptr, &layout), "discard layout");
    VkPipelineShaderStageCreateInfo stages[2]{};
    stages[0].sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO;
    stages[0].stage = VK_SHADER_STAGE_VERTEX_BIT;
    stages[0].module = t.shader(v);
    stages[0].pName = mine_msl_module_entry(v);
    stages[1].sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO;
    stages[1].stage = VK_SHADER_STAGE_FRAGMENT_BIT;
    stages[1].module = t.shader(f);
    stages[1].pName = mine_msl_module_entry(f);
    VkVertexInputBindingDescription binding{0, 16, VK_VERTEX_INPUT_RATE_VERTEX};
    VkVertexInputAttributeDescription attribute{0, 0, VK_FORMAT_R32G32B32A32_SFLOAT, 0};
    VkPipelineVertexInputStateCreateInfo vi{VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO};
    vi.vertexBindingDescriptionCount = 1;
    vi.pVertexBindingDescriptions = &binding;
    vi.vertexAttributeDescriptionCount = 1;
    vi.pVertexAttributeDescriptions = &attribute;
    VkPipelineInputAssemblyStateCreateInfo ia{VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO};
    ia.topology = VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST;
    VkViewport viewport{0, 0, float(Harness::W), float(Harness::H), 0, 1};
    VkRect2D scissor{{0, 0}, {Harness::W, Harness::H}};
    VkPipelineViewportStateCreateInfo vp{VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO};
    vp.viewportCount = vp.scissorCount = 1;
    vp.pViewports = &viewport;
    vp.pScissors = &scissor;
    VkPipelineRasterizationStateCreateInfo rs{VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO};
    rs.polygonMode = VK_POLYGON_MODE_FILL;
    rs.cullMode = VK_CULL_MODE_NONE;
    rs.frontFace = VK_FRONT_FACE_CLOCKWISE;
    rs.lineWidth = 1;
    VkPipelineMultisampleStateCreateInfo ms{VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO};
    ms.rasterizationSamples = VK_SAMPLE_COUNT_1_BIT;
    VkPipelineDepthStencilStateCreateInfo ds{VK_STRUCTURE_TYPE_PIPELINE_DEPTH_STENCIL_STATE_CREATE_INFO};
    VkPipelineColorBlendAttachmentState blend{};
    blend.colorWriteMask = 15;
    VkPipelineColorBlendStateCreateInfo cb{VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO};
    cb.attachmentCount = 1;
    cb.pAttachments = &blend;
    VkGraphicsPipelineCreateInfo pc{VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO};
    pc.stageCount = 2;
    pc.pStages = stages;
    pc.pVertexInputState = &vi;
    pc.pInputAssemblyState = &ia;
    pc.pViewportState = &vp;
    pc.pRasterizationState = &rs;
    pc.pMultisampleState = &ms;
    pc.pDepthStencilState = &ds;
    pc.pColorBlendState = &cb;
    pc.layout = layout;
    pc.renderPass = pass;
    VkPipeline pipeline{};
    ok(vkCreateGraphicsPipelines(t.device, VK_NULL_HANDLE, 1, &pc, nullptr, &pipeline), "discard pipeline");
    unsigned rb = t.buffer(size_t(Harness::W) * Harness::H * 4, VK_BUFFER_USAGE_TRANSFER_DST_BIT);
    ok(vkResetCommandBuffer(t.command, 0), "command reset");
    VkCommandBufferBeginInfo begin{VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO};
    ok(vkBeginCommandBuffer(t.command, &begin), "begin");
    VkClearValue clear{};
    clear.color = {{0.5, 0.5, 0.5, 1}};
    VkRenderPassBeginInfo rbi{VK_STRUCTURE_TYPE_RENDER_PASS_BEGIN_INFO};
    rbi.renderPass = pass;
    rbi.framebuffer = fb;
    rbi.renderArea = {{0, 0}, {Harness::W, Harness::H}};
    rbi.clearValueCount = 1;
    rbi.pClearValues = &clear;
    vkCmdBeginRenderPass(t.command, &rbi, VK_SUBPASS_CONTENTS_INLINE);
    vkCmdBindPipeline(t.command, VK_PIPELINE_BIND_POINT_GRAPHICS, pipeline);
    VkDeviceSize zero = 0;
    vkCmdBindVertexBuffers(t.command, 0, 1, &t.buffers[vb].object, &zero);
    vkCmdDraw(t.command, 3, 1, 0, 0);
    vkCmdEndRenderPass(t.command);
    VkBufferImageCopy copy{};
    copy.imageSubresource = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 0, 1};
    copy.imageExtent = {Harness::W, Harness::H, 1};
    vkCmdCopyImageToBuffer(t.command, t.images[color].object, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
                           t.buffers[rb].object, 1, &copy);
    VkBufferMemoryBarrier barrier{VK_STRUCTURE_TYPE_BUFFER_MEMORY_BARRIER};
    barrier.srcAccessMask = VK_ACCESS_TRANSFER_WRITE_BIT;
    barrier.dstAccessMask = VK_ACCESS_HOST_READ_BIT;
    barrier.srcQueueFamilyIndex = barrier.dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
    barrier.buffer = t.buffers[rb].object;
    barrier.size = VK_WHOLE_SIZE;
    vkCmdPipelineBarrier(t.command, VK_PIPELINE_STAGE_TRANSFER_BIT, VK_PIPELINE_STAGE_HOST_BIT, 0,
                         0, nullptr, 1, &barrier, 0, nullptr);
    ok(vkEndCommandBuffer(t.command), "end");
    VkSubmitInfo submit{VK_STRUCTURE_TYPE_SUBMIT_INFO};
    submit.commandBufferCount = 1;
    submit.pCommandBuffers = &t.command;
    ok(vkQueueSubmit(t.queue, 1, &submit, t.fence), "submit");
    ok(vkWaitForFences(t.device, 1, &t.fence, VK_TRUE, 10'000'000'000ull), "wait");
    ok(vkResetFences(t.device, 1, &t.fence), "reset");
    auto pixels = readImage(t, rb, Harness::W, Harness::H);
    // Triangle in clip space: x from -0.8..0.8, y -0.75..0.8. Metal Y-up clip maps
    // to a positive-height Vulkan viewport, so framebuffer y is flipped once.
    // Same authored triangle as every other fixture: clip (-0.8,-0.75),
    // (0.8,-0.75), (0,0.8). Inside-ness is decided geometrically, so the clear
    // colour outside the triangle is never mistaken for a discarding fragment.
    const double ax = 6.4, ay = 56, bx = 57.6, by = 56, cx = 32, cy = 6.4;
    const double den = (by - cy) * (ax - cx) + (cx - bx) * (ay - cy);
    unsigned discarded = 0, upper = 0, lower = 0, mismatches = 0;
    for (unsigned y = 0; y < Harness::H; y++)
        for (unsigned x = 0; x < Harness::W; x++) {
            double px = x + .5, py = y + .5;
            double wa = ((by - cy) * (px - cx) + (cx - bx) * (py - cy)) / den;
            double wb = ((cy - ay) * (px - cx) + (ax - cx) * (py - cy)) / den;
            if (!(wa > 0 && wb > 0 && 1 - wa - wb > 0)) continue;
            auto *p = &pixels[(y * Harness::W + x) * 4];
            /* UNORM8 rounding of the 0.5 clear colour is driver-specific
             * (127 on NVIDIA, 128 on Intel), so accept both. */
            bool cleared = (p[0] == 127 || p[0] == 128) && p[0] == p[1] && p[1] == p[2];
            bool leftHalf = double(x) + 0.5 < Harness::W * 0.5;
            if (leftHalf) {
                if (!cleared) mismatches++;
                else discarded++;
                continue;
            }
            if (cleared) {
                mismatches++;
                continue;
            }
            bool wantUpper = double(y) + 0.5 > Harness::H * 0.5;
            if (std::abs(int(p[0]) - (wantUpper ? 64 : 191)) > 2 ||
                p[1] != 255 || std::abs(int(p[2]) - (wantUpper ? 32 : 64)) > 2 || p[3] != 255)
                mismatches++;
            if (wantUpper) upper++;
            else lower++;
        }
    need(discarded > 200, "discard_fragment did not cover the left half of the triangle");
    need(upper > 50 && lower > 50, "authored discard band covered both surviving halves");
    need(mismatches == 0, "surviving fragments do not match the CPU oracle");
    need(mismatches == 0, "surviving fragments do not match the CPU oracle");
    std::cout << "{\"case\":\"discard_fragment\",\"discarded\":" << discarded
              << ",\"upper\":" << upper << ",\"lower\":" << lower
              << ",\"mismatches\":" << mismatches << "}\n";
    vkDestroyPipeline(t.device, pipeline, nullptr);
    vkDestroyPipelineLayout(t.device, layout, nullptr);
    vkDestroyDescriptorSetLayout(t.device, setLayout, nullptr);
    vkDestroyFramebuffer(t.device, fb, nullptr);
    vkDestroyRenderPass(t.device, pass, nullptr);
    mine_msl_module_destroy(v);
    mine_msl_module_destroy(f);
    return 0;
}

static int runMrt(Harness &t, const std::string &source, unsigned vb) {
    auto *v = compileStage(source, "mrtVertex", MINE_MSL_VERTEX);
    auto *f = compileStage(source, "mrtFragment", MINE_MSL_FRAGMENT);
    // Two distinct 1x1-cleared attachments prove independent [[color(n)]] stores.
    unsigned a0 = t.image(VK_FORMAT_R8G8B8A8_UNORM,
        VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | VK_IMAGE_USAGE_TRANSFER_SRC_BIT,
        VK_IMAGE_ASPECT_COLOR_BIT);
    unsigned a1 = t.image(VK_FORMAT_R8G8B8A8_UNORM,
        VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | VK_IMAGE_USAGE_TRANSFER_SRC_BIT,
        VK_IMAGE_ASPECT_COLOR_BIT);
    std::array<VkAttachmentDescription, 2> att{};
    for (unsigned i = 0; i < 2; i++) {
        att[i].format = VK_FORMAT_R8G8B8A8_UNORM;
        att[i].samples = VK_SAMPLE_COUNT_1_BIT;
        att[i].loadOp = VK_ATTACHMENT_LOAD_OP_CLEAR;
        att[i].storeOp = VK_ATTACHMENT_STORE_OP_STORE;
        att[i].initialLayout = VK_IMAGE_LAYOUT_UNDEFINED;
        att[i].finalLayout = VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL;
    }
    VkAttachmentReference refs[2] = {{0, VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL},
                                     {1, VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL}};
    VkSubpassDescription sub{};
    sub.pipelineBindPoint = VK_PIPELINE_BIND_POINT_GRAPHICS;
    sub.colorAttachmentCount = 2;
    sub.pColorAttachments = refs;
    VkSubpassDependency dep{};
    dep.srcSubpass = VK_SUBPASS_EXTERNAL;
    dep.dstSubpass = 0;
    dep.srcStageMask = VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT;
    dep.dstStageMask = VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT;
    dep.dstAccessMask = VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT;
    VkRenderPassCreateInfo rp{VK_STRUCTURE_TYPE_RENDER_PASS_CREATE_INFO};
    rp.attachmentCount = 2;
    rp.pAttachments = att.data();
    rp.subpassCount = 1;
    rp.pSubpasses = &sub;
    rp.dependencyCount = 1;
    rp.pDependencies = &dep;
    VkRenderPass pass{};
    ok(vkCreateRenderPass(t.device, &rp, nullptr, &pass), "mrt pass");
    VkImageView views[2] = {t.images[a0].view, t.images[a1].view};
    VkFramebuffer fb{};
    VkFramebufferCreateInfo fbi{VK_STRUCTURE_TYPE_FRAMEBUFFER_CREATE_INFO};
    fbi.renderPass = pass;
    fbi.attachmentCount = 2;
    fbi.pAttachments = views;
    fbi.width = Harness::W;
    fbi.height = Harness::H;
    fbi.layers = 1;
    ok(vkCreateFramebuffer(t.device, &fbi, nullptr, &fb), "mrt framebuffer");
    VkDescriptorSetLayout setLayout{};
    VkDescriptorSetLayoutCreateInfo sl{VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO};
    ok(vkCreateDescriptorSetLayout(t.device, &sl, nullptr, &setLayout), "mrt set layout");
    VkPipelineLayout layout{};
    VkPipelineLayoutCreateInfo pl{VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO};
    pl.setLayoutCount = 1;
    pl.pSetLayouts = &setLayout;
    ok(vkCreatePipelineLayout(t.device, &pl, nullptr, &layout), "mrt layout");
    VkPipelineShaderStageCreateInfo stages[2]{};
    stages[0].sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO;
    stages[0].stage = VK_SHADER_STAGE_VERTEX_BIT;
    stages[0].module = t.shader(v);
    stages[0].pName = mine_msl_module_entry(v);
    stages[1].sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO;
    stages[1].stage = VK_SHADER_STAGE_FRAGMENT_BIT;
    stages[1].module = t.shader(f);
    stages[1].pName = mine_msl_module_entry(f);
    VkVertexInputBindingDescription binding{0, 16, VK_VERTEX_INPUT_RATE_VERTEX};
    VkVertexInputAttributeDescription attribute{0, 0, VK_FORMAT_R32G32B32A32_SFLOAT, 0};
    VkPipelineVertexInputStateCreateInfo vi{VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO};
    vi.vertexBindingDescriptionCount = 1;
    vi.pVertexBindingDescriptions = &binding;
    vi.vertexAttributeDescriptionCount = 1;
    vi.pVertexAttributeDescriptions = &attribute;
    VkPipelineInputAssemblyStateCreateInfo ia{VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO};
    ia.topology = VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST;
    VkViewport viewport{0, 0, float(Harness::W), float(Harness::H), 0, 1};
    VkRect2D scissor{{0, 0}, {Harness::W, Harness::H}};
    VkPipelineViewportStateCreateInfo vp{VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO};
    vp.viewportCount = vp.scissorCount = 1;
    vp.pViewports = &viewport;
    vp.pScissors = &scissor;
    VkPipelineRasterizationStateCreateInfo rs{VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO};
    rs.polygonMode = VK_POLYGON_MODE_FILL;
    rs.cullMode = VK_CULL_MODE_NONE;
    rs.frontFace = VK_FRONT_FACE_CLOCKWISE;
    rs.lineWidth = 1;
    VkPipelineMultisampleStateCreateInfo ms{VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO};
    ms.rasterizationSamples = VK_SAMPLE_COUNT_1_BIT;
    VkPipelineDepthStencilStateCreateInfo ds{VK_STRUCTURE_TYPE_PIPELINE_DEPTH_STENCIL_STATE_CREATE_INFO};
    VkPipelineColorBlendAttachmentState blend{};
    blend.colorWriteMask = 15;
    VkPipelineColorBlendAttachmentState blends[2] = {blend, blend};
    VkPipelineColorBlendStateCreateInfo cb{VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO};
    cb.attachmentCount = 2;
    cb.pAttachments = blends;
    VkGraphicsPipelineCreateInfo pc{VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO};
    pc.stageCount = 2;
    pc.pStages = stages;
    pc.pVertexInputState = &vi;
    pc.pInputAssemblyState = &ia;
    pc.pViewportState = &vp;
    pc.pRasterizationState = &rs;
    pc.pMultisampleState = &ms;
    pc.pDepthStencilState = &ds;
    pc.pColorBlendState = &cb;
    pc.layout = layout;
    pc.renderPass = pass;
    VkPipeline pipeline{};
    ok(vkCreateGraphicsPipelines(t.device, VK_NULL_HANDLE, 1, &pc, nullptr, &pipeline), "mrt pipeline");
    unsigned rb0 = t.buffer(size_t(Harness::W) * Harness::H * 4, VK_BUFFER_USAGE_TRANSFER_DST_BIT);
    unsigned rb1 = t.buffer(size_t(Harness::W) * Harness::H * 4, VK_BUFFER_USAGE_TRANSFER_DST_BIT);
    ok(vkResetCommandBuffer(t.command, 0), "command reset");
    VkCommandBufferBeginInfo begin{VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO};
    ok(vkBeginCommandBuffer(t.command, &begin), "begin");
    VkClearValue clear[2]{};
    clear[0].color = {{0, 0, 0, 1}};
    clear[1].color = {{1, 1, 1, 1}};
    VkRenderPassBeginInfo rbi{VK_STRUCTURE_TYPE_RENDER_PASS_BEGIN_INFO};
    rbi.renderPass = pass;
    rbi.framebuffer = fb;
    rbi.renderArea = {{0, 0}, {Harness::W, Harness::H}};
    rbi.clearValueCount = 2;
    rbi.pClearValues = clear;
    vkCmdBeginRenderPass(t.command, &rbi, VK_SUBPASS_CONTENTS_INLINE);
    vkCmdBindPipeline(t.command, VK_PIPELINE_BIND_POINT_GRAPHICS, pipeline);
    VkDeviceSize zero = 0;
    vkCmdBindVertexBuffers(t.command, 0, 1, &t.buffers[vb].object, &zero);
    vkCmdDraw(t.command, 3, 1, 0, 0);
    vkCmdEndRenderPass(t.command);
    VkBufferImageCopy copy{};
    copy.imageSubresource = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 0, 1};
    copy.imageExtent = {Harness::W, Harness::H, 1};
    vkCmdCopyImageToBuffer(t.command, t.images[a0].object, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
                           t.buffers[rb0].object, 1, &copy);
    vkCmdCopyImageToBuffer(t.command, t.images[a1].object, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
                           t.buffers[rb1].object, 1, &copy);
    VkBufferMemoryBarrier barrier{VK_STRUCTURE_TYPE_BUFFER_MEMORY_BARRIER};
    barrier.srcAccessMask = VK_ACCESS_TRANSFER_WRITE_BIT;
    barrier.dstAccessMask = VK_ACCESS_HOST_READ_BIT;
    barrier.srcQueueFamilyIndex = barrier.dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
    barrier.buffer = t.buffers[rb0].object;
    barrier.size = VK_WHOLE_SIZE;
    vkCmdPipelineBarrier(t.command, VK_PIPELINE_STAGE_TRANSFER_BIT, VK_PIPELINE_STAGE_HOST_BIT, 0,
                         0, nullptr, 1, &barrier, 0, nullptr);
    barrier.buffer = t.buffers[rb1].object;
    vkCmdPipelineBarrier(t.command, VK_PIPELINE_STAGE_TRANSFER_BIT, VK_PIPELINE_STAGE_HOST_BIT, 0,
                         0, nullptr, 1, &barrier, 0, nullptr);
    ok(vkEndCommandBuffer(t.command), "end");
    VkSubmitInfo submit{VK_STRUCTURE_TYPE_SUBMIT_INFO};
    submit.commandBufferCount = 1;
    submit.pCommandBuffers = &t.command;
    ok(vkQueueSubmit(t.queue, 1, &submit, t.fence), "submit");
    ok(vkWaitForFences(t.device, 1, &t.fence, VK_TRUE, 10'000'000'000ull), "wait");
    ok(vkResetFences(t.device, 1, &t.fence), "reset");
    auto p0 = readImage(t, rb0, Harness::W, Harness::H);
    auto p1 = readImage(t, rb1, Harness::W, Harness::H);
    const unsigned char want0[4] = {64, 128, 191, 255};
    const unsigned char want1[4] = {128, 64, 255, 128};
    unsigned covered = 0, mismatches = 0;
    for (unsigned y = 0; y < Harness::H; y++)
        for (unsigned x = 0; x < Harness::W; x++) {
            auto *a = &p0[(y * Harness::W + x) * 4];
            auto *b = &p1[(y * Harness::W + x) * 4];
            bool aClear = a[0] == 0 && a[1] == 0 && a[2] == 0 && a[3] == 255;
            bool bClear = b[0] == 255 && b[1] == 255 && b[2] == 255 && b[3] == 255;
            if (aClear && bClear) continue;
            covered++;
            for (unsigned c = 0; c < 4; c++) {
                if (std::abs(int(a[c]) - int(want0[c])) > 1) mismatches++;
                if (std::abs(int(b[c]) - int(want1[c])) > 1) mismatches++;
            }
        }
    need(covered > 1000, "MRT fixture covered the framebuffer");
    need(mismatches == 0, "multi-render-target values differ from the CPU oracle");
    std::cout << "{\"case\":\"multiple_color_outputs\",\"covered\":" << covered
              << ",\"mismatches\":" << mismatches << "}\n";
    vkDestroyPipeline(t.device, pipeline, nullptr);
    vkDestroyPipelineLayout(t.device, layout, nullptr);
    vkDestroyDescriptorSetLayout(t.device, setLayout, nullptr);
    vkDestroyFramebuffer(t.device, fb, nullptr);
    vkDestroyRenderPass(t.device, pass, nullptr);
    mine_msl_module_destroy(v);
    mine_msl_module_destroy(f);
    return 0;
}

static int runSampler(Harness &t, const std::string &source, unsigned vb) {
    auto *v = compileStage(source, "samplerVertex", MINE_MSL_VERTEX);
    auto *f = compileStage(source, "samplerFragment", MINE_MSL_FRAGMENT);
    const unsigned TW = 4, TH = 4;
    unsigned texture = t.image(VK_FORMAT_R8G8B8A8_UNORM,
        VK_IMAGE_USAGE_SAMPLED_BIT | VK_IMAGE_USAGE_TRANSFER_DST_BIT,
        VK_IMAGE_ASPECT_COLOR_BIT, TW, TH);
    // 2x2 texel colour field: red, green / blue, white.
    std::vector<unsigned char> texels(size_t(TW) * TH * 4);
    for (unsigned y = 0; y < TH; y++)
        for (unsigned x = 0; x < TW; x++) {
            auto *p = &texels[(y * TW + x) * 4];
            bool right = x >= TW / 2, bottom = y >= TH / 2;
            p[0] = right ? (bottom ? 255 : 0) : (bottom ? 0 : 255);
            p[1] = right ? (bottom ? 255 : 255) : 0;
            p[2] = right ? (bottom ? 255 : 0) : 255;
            p[3] = 255;
        }
    unsigned stage = t.buffer(texels.size(), VK_BUFFER_USAGE_TRANSFER_SRC_BIT, texels.data());
    unsigned color = t.image(VK_FORMAT_R8G8B8A8_UNORM,
        VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | VK_IMAGE_USAGE_TRANSFER_SRC_BIT,
        VK_IMAGE_ASPECT_COLOR_BIT);
    VkAttachmentDescription att{};
    att.format = VK_FORMAT_R8G8B8A8_UNORM;
    att.samples = VK_SAMPLE_COUNT_1_BIT;
    att.loadOp = VK_ATTACHMENT_LOAD_OP_CLEAR;
    att.storeOp = VK_ATTACHMENT_STORE_OP_STORE;
    att.initialLayout = VK_IMAGE_LAYOUT_UNDEFINED;
    att.finalLayout = VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL;
    VkAttachmentReference ref{0, VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL};
    VkSubpassDescription sub{};
    sub.pipelineBindPoint = VK_PIPELINE_BIND_POINT_GRAPHICS;
    sub.colorAttachmentCount = 1;
    sub.pColorAttachments = &ref;
    VkSubpassDependency dep{};
    dep.srcSubpass = VK_SUBPASS_EXTERNAL;
    dep.dstSubpass = 0;
    dep.srcStageMask = VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT;
    dep.dstStageMask = VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT |
                       VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT;
    dep.dstAccessMask = VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT | VK_ACCESS_SHADER_READ_BIT;
    VkRenderPassCreateInfo rp{VK_STRUCTURE_TYPE_RENDER_PASS_CREATE_INFO};
    rp.attachmentCount = 1;
    rp.pAttachments = &att;
    rp.subpassCount = 1;
    rp.pSubpasses = &sub;
    rp.dependencyCount = 1;
    rp.pDependencies = &dep;
    VkRenderPass pass{};
    ok(vkCreateRenderPass(t.device, &rp, nullptr, &pass), "sampler pass");
    VkFramebuffer fb{};
    VkFramebufferCreateInfo fbi{VK_STRUCTURE_TYPE_FRAMEBUFFER_CREATE_INFO};
    fbi.renderPass = pass;
    fbi.attachmentCount = 1;
    fbi.pAttachments = &t.images[color].view;
    fbi.width = Harness::W;
    fbi.height = Harness::H;
    fbi.layers = 1;
    ok(vkCreateFramebuffer(t.device, &fbi, nullptr, &fb), "sampler framebuffer");
    // Fragment sampled resources live in descriptor set 1: textures start at
    // MINE_MSL_FRAGMENT_TEXTURE_BASE and samplers at MINE_MSL_FRAGMENT_SAMPLER_BASE.
    VkDescriptorSetLayoutBinding bindings[2]{
        {MINE_MSL_FRAGMENT_TEXTURE_BASE, VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE, 1,
         VK_SHADER_STAGE_FRAGMENT_BIT, nullptr},
        {MINE_MSL_FRAGMENT_SAMPLER_BASE, VK_DESCRIPTOR_TYPE_SAMPLER, 1,
         VK_SHADER_STAGE_FRAGMENT_BIT, nullptr}};
    std::array<VkDescriptorSetLayout, 2> setLayouts{};
    VkDescriptorSetLayoutCreateInfo emptySl{VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO};
    ok(vkCreateDescriptorSetLayout(t.device, &emptySl, nullptr, &setLayouts[0]), "empty set layout");
    VkDescriptorSetLayoutCreateInfo sl{VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO};
    sl.bindingCount = 2;
    sl.pBindings = bindings;
    ok(vkCreateDescriptorSetLayout(t.device, &sl, nullptr, &setLayouts[1]), "sampler set layout");
    VkPipelineLayout layout{};
    VkPipelineLayoutCreateInfo pl{VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO};
    pl.setLayoutCount = 2;
    pl.pSetLayouts = setLayouts.data();
    ok(vkCreatePipelineLayout(t.device, &pl, nullptr, &layout), "sampler layout");
    VkDescriptorPoolSize sizes[2]{{VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE, 1},
                                  {VK_DESCRIPTOR_TYPE_SAMPLER, 2}};
    VkDescriptorPool pool{};
    VkDescriptorPoolCreateInfo dp{VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO};
    dp.maxSets = 2;
    dp.poolSizeCount = 2;
    dp.pPoolSizes = sizes;
    ok(vkCreateDescriptorPool(t.device, &dp, nullptr, &pool), "sampler pool");
    VkDescriptorSet sets[2]{};
    VkDescriptorSetAllocateInfo da{VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO};
    da.descriptorPool = pool;
    da.descriptorSetCount = 2;
    da.pSetLayouts = setLayouts.data();
    ok(vkAllocateDescriptorSets(t.device, &da, sets), "sampler sets");
    VkDescriptorSet set = sets[1];
    VkSampler samplers[2]{};
    VkSamplerCreateInfo sci{VK_STRUCTURE_TYPE_SAMPLER_CREATE_INFO};
    sci.magFilter = VK_FILTER_LINEAR;
    sci.minFilter = VK_FILTER_LINEAR;
    sci.mipmapMode = VK_SAMPLER_MIPMAP_MODE_NEAREST;
    sci.addressModeU = sci.addressModeV = sci.addressModeW = VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE;
    sci.maxLod = 0;
    ok(vkCreateSampler(t.device, &sci, nullptr, &samplers[0]), "linear sampler");
    VkSamplerCreateInfo nci = sci;
    nci.magFilter = nci.minFilter = VK_FILTER_NEAREST;
    ok(vkCreateSampler(t.device, &nci, nullptr, &samplers[1]), "nearest sampler");
    VkDescriptorImageInfo imageInfo{};
    imageInfo.imageView = t.images[texture].view;
    imageInfo.imageLayout = VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL;
    VkWriteDescriptorSet write{VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET};
    write.dstSet = set;
    write.dstBinding = MINE_MSL_FRAGMENT_TEXTURE_BASE;
    write.descriptorCount = 1;
    write.descriptorType = VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE;
    write.pImageInfo = &imageInfo;
    VkDescriptorImageInfo samplerInfo{};
    samplerInfo.sampler = samplers[0];
    samplerInfo.imageView = VK_NULL_HANDLE;
    samplerInfo.imageLayout = VK_IMAGE_LAYOUT_UNDEFINED;
    VkWriteDescriptorSet samplerWrite{VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET};
    samplerWrite.dstSet = set;
    samplerWrite.dstBinding = MINE_MSL_FRAGMENT_SAMPLER_BASE;
    samplerWrite.descriptorCount = 1;
    samplerWrite.descriptorType = VK_DESCRIPTOR_TYPE_SAMPLER;
    samplerWrite.pImageInfo = &samplerInfo;
    VkWriteDescriptorSet writes[2] = {write, samplerWrite};
    vkUpdateDescriptorSets(t.device, 2, writes, 0, nullptr);
    VkPipelineShaderStageCreateInfo stages[2]{};
    stages[0].sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO;
    stages[0].stage = VK_SHADER_STAGE_VERTEX_BIT;
    stages[0].module = t.shader(v);
    stages[0].pName = mine_msl_module_entry(v);
    stages[1].sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO;
    stages[1].stage = VK_SHADER_STAGE_FRAGMENT_BIT;
    stages[1].module = t.shader(f);
    stages[1].pName = mine_msl_module_entry(f);
    VkVertexInputBindingDescription binding{0, 16, VK_VERTEX_INPUT_RATE_VERTEX};
    VkVertexInputAttributeDescription attribute{0, 0, VK_FORMAT_R32G32B32A32_SFLOAT, 0};
    VkPipelineVertexInputStateCreateInfo vi{VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO};
    vi.vertexBindingDescriptionCount = 1;
    vi.pVertexBindingDescriptions = &binding;
    vi.vertexAttributeDescriptionCount = 1;
    vi.pVertexAttributeDescriptions = &attribute;
    VkPipelineInputAssemblyStateCreateInfo ia{VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO};
    ia.topology = VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST;
    VkViewport viewport{0, 0, float(Harness::W), float(Harness::H), 0, 1};
    VkRect2D scissor{{0, 0}, {Harness::W, Harness::H}};
    VkPipelineViewportStateCreateInfo vp{VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO};
    vp.viewportCount = vp.scissorCount = 1;
    vp.pViewports = &viewport;
    vp.pScissors = &scissor;
    VkPipelineRasterizationStateCreateInfo rs{VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO};
    rs.polygonMode = VK_POLYGON_MODE_FILL;
    rs.cullMode = VK_CULL_MODE_NONE;
    rs.frontFace = VK_FRONT_FACE_CLOCKWISE;
    rs.lineWidth = 1;
    VkPipelineMultisampleStateCreateInfo ms{VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO};
    ms.rasterizationSamples = VK_SAMPLE_COUNT_1_BIT;
    VkPipelineDepthStencilStateCreateInfo ds{VK_STRUCTURE_TYPE_PIPELINE_DEPTH_STENCIL_STATE_CREATE_INFO};
    VkPipelineColorBlendAttachmentState blend{};
    blend.colorWriteMask = 15;
    VkPipelineColorBlendStateCreateInfo cb{VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO};
    cb.attachmentCount = 1;
    cb.pAttachments = &blend;
    VkGraphicsPipelineCreateInfo pc{VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO};
    pc.stageCount = 2;
    pc.pStages = stages;
    pc.pVertexInputState = &vi;
    pc.pInputAssemblyState = &ia;
    pc.pViewportState = &vp;
    pc.pRasterizationState = &rs;
    pc.pMultisampleState = &ms;
    pc.pDepthStencilState = &ds;
    pc.pColorBlendState = &cb;
    pc.layout = layout;
    pc.renderPass = pass;
    VkPipeline pipeline{};
    ok(vkCreateGraphicsPipelines(t.device, VK_NULL_HANDLE, 1, &pc, nullptr, &pipeline), "sampler pipeline");
    unsigned rb = t.buffer(size_t(Harness::W) * Harness::H * 4, VK_BUFFER_USAGE_TRANSFER_DST_BIT);
    ok(vkResetCommandBuffer(t.command, 0), "command reset");
    VkCommandBufferBeginInfo begin{VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO};
    ok(vkBeginCommandBuffer(t.command, &begin), "begin");
    VkImageMemoryBarrier upload{VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER};
    upload.oldLayout = VK_IMAGE_LAYOUT_UNDEFINED;
    upload.newLayout = VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL;
    upload.srcQueueFamilyIndex = upload.dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
    upload.image = t.images[texture].object;
    upload.subresourceRange = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1};
    upload.dstAccessMask = VK_ACCESS_TRANSFER_WRITE_BIT;
    vkCmdPipelineBarrier(t.command, VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT,
                         0, 0, nullptr, 0, nullptr, 1, &upload);
    VkBufferImageCopy region{};
    region.imageSubresource = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 0, 1};
    region.imageExtent = {TW, TH, 1};
    vkCmdCopyBufferToImage(t.command, t.buffers[stage].object, t.images[texture].object,
                           VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, 1, &region);
    VkImageMemoryBarrier toSample = upload;
    toSample.oldLayout = VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL;
    toSample.newLayout = VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL;
    toSample.srcAccessMask = VK_ACCESS_TRANSFER_WRITE_BIT;
    toSample.dstAccessMask = VK_ACCESS_SHADER_READ_BIT;
    vkCmdPipelineBarrier(t.command, VK_PIPELINE_STAGE_TRANSFER_BIT, VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT,
                         0, 0, nullptr, 0, nullptr, 1, &toSample);
    VkClearValue clear{};
    clear.color = {{0, 0, 0, 1}};
    VkRenderPassBeginInfo rbi{VK_STRUCTURE_TYPE_RENDER_PASS_BEGIN_INFO};
    rbi.renderPass = pass;
    rbi.framebuffer = fb;
    rbi.renderArea = {{0, 0}, {Harness::W, Harness::H}};
    rbi.clearValueCount = 1;
    rbi.pClearValues = &clear;
    vkCmdBeginRenderPass(t.command, &rbi, VK_SUBPASS_CONTENTS_INLINE);
    vkCmdBindPipeline(t.command, VK_PIPELINE_BIND_POINT_GRAPHICS, pipeline);
    vkCmdBindDescriptorSets(t.command, VK_PIPELINE_BIND_POINT_GRAPHICS, layout, 0, 2, sets, 0, nullptr);
    VkDeviceSize zero = 0;
    vkCmdBindVertexBuffers(t.command, 0, 1, &t.buffers[vb].object, &zero);
    vkCmdDraw(t.command, 3, 1, 0, 0);
    vkCmdEndRenderPass(t.command);
    VkBufferImageCopy copy{};
    copy.imageSubresource = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 0, 1};
    copy.imageExtent = {Harness::W, Harness::H, 1};
    vkCmdCopyImageToBuffer(t.command, t.images[color].object, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
                           t.buffers[rb].object, 1, &copy);
    VkBufferMemoryBarrier barrier{VK_STRUCTURE_TYPE_BUFFER_MEMORY_BARRIER};
    barrier.srcAccessMask = VK_ACCESS_TRANSFER_WRITE_BIT;
    barrier.dstAccessMask = VK_ACCESS_HOST_READ_BIT;
    barrier.srcQueueFamilyIndex = barrier.dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
    barrier.buffer = t.buffers[rb].object;
    barrier.size = VK_WHOLE_SIZE;
    vkCmdPipelineBarrier(t.command, VK_PIPELINE_STAGE_TRANSFER_BIT, VK_PIPELINE_STAGE_HOST_BIT, 0,
                         0, nullptr, 1, &barrier, 0, nullptr);
    ok(vkEndCommandBuffer(t.command), "end");
    VkSubmitInfo submit{VK_STRUCTURE_TYPE_SUBMIT_INFO};
    submit.commandBufferCount = 1;
    submit.pCommandBuffers = &t.command;
    ok(vkQueueSubmit(t.queue, 1, &submit, t.fence), "submit");
    ok(vkWaitForFences(t.device, 1, &t.fence, VK_TRUE, 10'000'000'000ull), "wait");
    ok(vkResetFences(t.device, 1, &t.fence), "reset");
    auto pixels = readImage(t, rb, Harness::W, Harness::H);
    // Independent bilinear oracle on the authored 4x4 texel field.
    auto texel = [&](int x, int y, int c) -> double {
        x = std::clamp(x, 0, int(TW) - 1);
        y = std::clamp(y, 0, int(TH) - 1);
        return texels[(size_t(y) * TW + x) * 4 + c] / 255.0;
    };
    unsigned checked = 0, mismatches = 0;
    double maxError = 0;
    for (unsigned y = 0; y < Harness::H; y++)
        for (unsigned x = 0; x < Harness::W; x++) {
            auto *p = &pixels[(y * Harness::W + x) * 4];
            if (p[0] == 0 && p[1] == 0 && p[2] == 0) continue;
            double u = (x + 0.5) / Harness::W, v = (y + 0.5) / Harness::H;
            double fx = u * TW - 0.5, fy = v * TH - 0.5;
            int x0 = int(std::floor(fx)), y0 = int(std::floor(fy));
            double ax = fx - x0, ay = fy - y0;
            checked++;
            for (unsigned c = 0; c < 3; c++) {
                double value = (1 - ay) * ((1 - ax) * texel(x0, y0, int(c)) + ax * texel(x0 + 1, y0, int(c))) +
                               ay * ((1 - ax) * texel(x0, y0 + 1, int(c)) + ax * texel(x0 + 1, y0 + 1, int(c)));
                double actual = p[c] / 255.0;
                maxError = std::max(maxError, std::fabs(actual - value));
                if (std::fabs(actual - value) > 2.0 / 255.0) mismatches++;
            }
        }
    need(checked > 1000, "sampler fixture covered the framebuffer");
    need(mismatches == 0, "linear-filtered texture sampling differs from the bilinear oracle");
    (void)samplerWrite;
    std::cout << "{\"case\":\"texture_linear_sampling\",\"pixels\":" << checked
              << ",\"max_error\":" << maxError << ",\"mismatches\":" << mismatches
              << ",\"texture\":\"4x4 authored RGBA8\"}\n";
    vkDestroyPipeline(t.device, pipeline, nullptr);
    vkDestroyPipelineLayout(t.device, layout, nullptr);
    vkDestroyDescriptorPool(t.device, pool, nullptr);
    for (auto l : setLayouts)
        if (l) vkDestroyDescriptorSetLayout(t.device, l, nullptr);
    for (auto sampler : samplers)
        if (sampler) vkDestroySampler(t.device, sampler, nullptr);
    vkDestroyFramebuffer(t.device, fb, nullptr);
    vkDestroyRenderPass(t.device, pass, nullptr);
    mine_msl_module_destroy(v);
    mine_msl_module_destroy(f);
    return 0;
}

int main(int argc, char **argv) {
    try {
        need(argc == 1, "feature test takes no fixtures; all inputs are authored here");
        Harness t;
        t.init();
        struct Vertex { float p[4]; };
        std::vector<Vertex> vertices;
        std::array<std::array<float, 2>, 3> points{{{-0.8f, -0.75f}, {0.8f, -0.75f}, {0, 0.8f}}};
        for (auto &point : points) {
            Vertex v{};
            v.p[0] = point[0];
            v.p[1] = point[1];
            v.p[2] = 0.25f;
            v.p[3] = 1;
            vertices.push_back(v);
        }
        unsigned vb = t.buffer(vertices.size() * sizeof(Vertex), VK_BUFFER_USAGE_VERTEX_BUFFER_BIT,
                               vertices.data());
        runControl(t, controlFixture, vb);
        runDiscard(t, discardFixture, vb);
        runMrt(t, mrtFixture, vb);
        runSampler(t, samplerFixture, vb);
        std::cout << "{\"checks\":" << checks << ",\"device\":\"" << t.properties.deviceName
                  << "\",\"vendor\":" << t.properties.vendorID << "}\n";
        return 0;
    } catch (const std::exception &e) {
        std::cerr << e.what() << "\n";
        return 1;
    }
}
