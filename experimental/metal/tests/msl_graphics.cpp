// SPDX-License-Identifier: MIT -- own Vulkan fixture and independent CPU raster oracle.
// Generic device/resource setup follows Mine's own compute-test conventions.
#include "../include/mine_msl.h"
#include <algorithm>
#include <array>
#include <cmath>
#include <cstring>
#include <cstdlib>
#include <string>
#include <fstream>
#include <iostream>
#include <iterator>
#include <stdexcept>
#include <vector>
#include <vulkan/vulkan.h>
static unsigned checks;
static void need(bool b, const char *m) {
    if (!b)
        throw std::runtime_error(m);
    checks++;
}
static void ok(VkResult r, const char *m) {
    if (r != VK_SUCCESS)
        throw std::runtime_error(std::string(m) + ": " + std::to_string(r));
    checks++;
}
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
struct Test {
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
    VkRenderPass pass{};
    VkFramebuffer framebuffer{};
    VkPipelineLayout layout{};
    VkPipeline pipeline{};
    VkDescriptorPool descriptorPool{};
    std::array<VkDescriptorSetLayout, 2> setLayouts{};
    std::array<VkDescriptorSet, 2> sets{};
    std::vector<VkShaderModule> shaders;
    std::vector<Buffer> buffers;
    std::vector<Image> images;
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
        alloc.memoryTypeIndex =
            memoryType(req.memoryTypeBits,
                       VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT);
        ok(vkAllocateMemory(device, &alloc, nullptr, &b.memory), "buffer allocate");
        ok(vkBindBufferMemory(device, b.object, b.memory, 0), "buffer bind");
        ok(vkMapMemory(device, b.memory, 0, bytes, 0, &b.mapped), "map");
        if (data)
            memcpy(b.mapped, data, bytes);
        buffers.push_back(b);
        return unsigned(buffers.size() - 1);
    }
    unsigned image(VkFormat format, VkImageUsageFlags usage, VkImageAspectFlags aspect) {
        Image i;
        VkImageCreateInfo c{VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO};
        c.imageType = VK_IMAGE_TYPE_2D;
        c.format = format;
        c.extent = {W, H, 1};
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
        a.pApplicationName = "Mine authored MSL test";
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
            if (props.deviceType == VK_PHYSICAL_DEVICE_TYPE_CPU ||
                (vendor && props.vendorID != vendor))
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
            if (physical)
                break;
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
        ok(vkCreateCommandPool(device, &p, nullptr, &pool), "pool");
        VkCommandBufferAllocateInfo ba{VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO};
        ba.commandPool = pool;
        ba.level = VK_COMMAND_BUFFER_LEVEL_PRIMARY;
        ba.commandBufferCount = 1;
        ok(vkAllocateCommandBuffers(device, &ba, &command), "command");
        VkFenceCreateInfo fi{VK_STRUCTURE_TYPE_FENCE_CREATE_INFO};
        ok(vkCreateFence(device, &fi, nullptr, &fence), "fence");
    }
    void setup(mine_msl_module *v, mine_msl_module *f, unsigned vsBuffer, unsigned fsBuffer) {
        image(VK_FORMAT_R8G8B8A8_UNORM,
              VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | VK_IMAGE_USAGE_TRANSFER_SRC_BIT,
              VK_IMAGE_ASPECT_COLOR_BIT);
        image(VK_FORMAT_D32_SFLOAT, VK_IMAGE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT,
              VK_IMAGE_ASPECT_DEPTH_BIT);
        std::array<VkAttachmentDescription, 2> attachments{};
        attachments[0].format = VK_FORMAT_R8G8B8A8_UNORM;
        attachments[0].samples = VK_SAMPLE_COUNT_1_BIT;
        attachments[0].loadOp = VK_ATTACHMENT_LOAD_OP_CLEAR;
        attachments[0].storeOp = VK_ATTACHMENT_STORE_OP_STORE;
        attachments[0].initialLayout = VK_IMAGE_LAYOUT_UNDEFINED;
        attachments[0].finalLayout = VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL;
        attachments[1] = attachments[0];
        attachments[1].format = VK_FORMAT_D32_SFLOAT;
        attachments[1].storeOp = VK_ATTACHMENT_STORE_OP_DONT_CARE;
        attachments[1].finalLayout = VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL;
        VkAttachmentReference color{0, VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL},
            depth{1, VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL};
        VkSubpassDescription sub{};
        sub.pipelineBindPoint = VK_PIPELINE_BIND_POINT_GRAPHICS;
        sub.colorAttachmentCount = 1;
        sub.pColorAttachments = &color;
        sub.pDepthStencilAttachment = &depth;
        VkSubpassDependency deps[2]{};
        deps[0].srcSubpass = VK_SUBPASS_EXTERNAL;
        deps[0].dstSubpass = 0;
        deps[0].srcStageMask = VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT;
        deps[0].dstStageMask = VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT |
                               VK_PIPELINE_STAGE_EARLY_FRAGMENT_TESTS_BIT;
        deps[0].dstAccessMask =
            VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT | VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT;
        deps[1].srcSubpass = 0;
        deps[1].dstSubpass = VK_SUBPASS_EXTERNAL;
        deps[1].srcStageMask = VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT;
        deps[1].dstStageMask = VK_PIPELINE_STAGE_TRANSFER_BIT;
        deps[1].srcAccessMask = VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT;
        deps[1].dstAccessMask = VK_ACCESS_TRANSFER_READ_BIT;
        VkRenderPassCreateInfo rp{VK_STRUCTURE_TYPE_RENDER_PASS_CREATE_INFO};
        rp.attachmentCount = 2;
        rp.pAttachments = attachments.data();
        rp.subpassCount = 1;
        rp.pSubpasses = &sub;
        rp.dependencyCount = 2;
        rp.pDependencies = deps;
        ok(vkCreateRenderPass(device, &rp, nullptr, &pass), "render pass");
        VkImageView views[2] = {images[0].view, images[1].view};
        VkFramebufferCreateInfo fb{VK_STRUCTURE_TYPE_FRAMEBUFFER_CREATE_INFO};
        fb.renderPass = pass;
        fb.attachmentCount = 2;
        fb.pAttachments = views;
        fb.width = W;
        fb.height = H;
        fb.layers = 1;
        ok(vkCreateFramebuffer(device, &fb, nullptr, &framebuffer), "framebuffer");
        for (unsigned i = 0; i < 2; i++) {
            VkDescriptorSetLayoutBinding b{
                0, VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER, 1,
                i == 0 ? VK_SHADER_STAGE_VERTEX_BIT : VK_SHADER_STAGE_FRAGMENT_BIT, nullptr};
            VkDescriptorSetLayoutCreateInfo sl{VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO};
            sl.bindingCount = 1;
            sl.pBindings = &b;
            ok(vkCreateDescriptorSetLayout(device, &sl, nullptr, &setLayouts[i]), "set layout");
        }
        VkPipelineLayoutCreateInfo pl{VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO};
        pl.setLayoutCount = 2;
        pl.pSetLayouts = setLayouts.data();
        ok(vkCreatePipelineLayout(device, &pl, nullptr, &layout), "pipeline layout");
        VkDescriptorPoolSize ps{VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER, 2};
        VkDescriptorPoolCreateInfo dp{VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO};
        dp.maxSets = 2;
        dp.poolSizeCount = 1;
        dp.pPoolSizes = &ps;
        ok(vkCreateDescriptorPool(device, &dp, nullptr, &descriptorPool), "descriptor pool");
        VkDescriptorSetAllocateInfo da{VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO};
        da.descriptorPool = descriptorPool;
        da.descriptorSetCount = 2;
        da.pSetLayouts = setLayouts.data();
        ok(vkAllocateDescriptorSets(device, &da, sets.data()), "sets");
        VkDescriptorBufferInfo bi[2] = {{buffers[vsBuffer].object, 0, 96},
                                        {buffers[fsBuffer].object, 0, 48}};
        VkWriteDescriptorSet writes[2]{};
        for (unsigned i = 0; i < 2; i++) {
            writes[i].sType = VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET;
            writes[i].dstSet = sets[i];
            writes[i].dstBinding = 0;
            writes[i].descriptorCount = 1;
            writes[i].descriptorType = VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER;
            writes[i].pBufferInfo = &bi[i];
        }
        vkUpdateDescriptorSets(device, 2, writes, 0, nullptr);
        VkPipelineShaderStageCreateInfo stages[2]{};
        for (unsigned i = 0; i < 2; i++) {
            auto *m = i ? f : v;
            stages[i].sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO;
            stages[i].stage = i ? VK_SHADER_STAGE_FRAGMENT_BIT : VK_SHADER_STAGE_VERTEX_BIT;
            stages[i].module = shader(m);
            stages[i].pName = mine_msl_module_entry(m);
        }
        VkVertexInputBindingDescription binding{0, 32, VK_VERTEX_INPUT_RATE_VERTEX};
        VkVertexInputAttributeDescription attributes[2] = {
            {0, 0, VK_FORMAT_R32G32B32A32_SFLOAT, 0}, {1, 0, VK_FORMAT_R32G32B32A32_SFLOAT, 16}};
        VkPipelineVertexInputStateCreateInfo vi{
            VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO};
        vi.vertexBindingDescriptionCount = 1;
        vi.pVertexBindingDescriptions = &binding;
        vi.vertexAttributeDescriptionCount = 2;
        vi.pVertexAttributeDescriptions = attributes;
        VkPipelineInputAssemblyStateCreateInfo ia{
            VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO};
        ia.topology = VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST;
        VkViewport viewport{0, 0, float(W), float(H), 0, 1};
        VkRect2D scissor{{0, 0}, {W, H}};
        VkPipelineViewportStateCreateInfo vp{VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO};
        vp.viewportCount = vp.scissorCount = 1;
        vp.pViewports = &viewport;
        vp.pScissors = &scissor;
        VkPipelineRasterizationStateCreateInfo rs{
            VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO};
        rs.polygonMode = VK_POLYGON_MODE_FILL;
        rs.cullMode = VK_CULL_MODE_NONE;
        rs.frontFace = VK_FRONT_FACE_CLOCKWISE;
        rs.lineWidth = 1;
        VkPipelineMultisampleStateCreateInfo ms{
            VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO};
        ms.rasterizationSamples = VK_SAMPLE_COUNT_1_BIT;
        VkPipelineDepthStencilStateCreateInfo ds{
            VK_STRUCTURE_TYPE_PIPELINE_DEPTH_STENCIL_STATE_CREATE_INFO};
        ds.depthTestEnable = ds.depthWriteEnable = VK_TRUE;
        ds.depthCompareOp = VK_COMPARE_OP_LESS;
        VkPipelineColorBlendAttachmentState colorBlend{};
        colorBlend.colorWriteMask = 15;
        VkPipelineColorBlendStateCreateInfo cb{
            VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO};
        cb.attachmentCount = 1;
        cb.pAttachments = &colorBlend;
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
        ok(vkCreateGraphicsPipelines(device, VK_NULL_HANDLE, 1, &pc, nullptr, &pipeline),
           "graphics pipeline");
    }
    void execute(unsigned vertex, unsigned readback, unsigned count) {
        VkCommandBufferBeginInfo begin{VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO};
        ok(vkBeginCommandBuffer(command, &begin), "begin");
        VkClearValue clear[2]{};
        clear[0].color = {{0, 0, 0, 1}};
        clear[1].depthStencil = {1, 0};
        VkRenderPassBeginInfo rp{VK_STRUCTURE_TYPE_RENDER_PASS_BEGIN_INFO};
        rp.renderPass = pass;
        rp.framebuffer = framebuffer;
        rp.renderArea = {{0, 0}, {W, H}};
        rp.clearValueCount = 2;
        rp.pClearValues = clear;
        vkCmdBeginRenderPass(command, &rp, VK_SUBPASS_CONTENTS_INLINE);
        vkCmdBindPipeline(command, VK_PIPELINE_BIND_POINT_GRAPHICS, pipeline);
        vkCmdBindDescriptorSets(command, VK_PIPELINE_BIND_POINT_GRAPHICS, layout, 0, 2, sets.data(),
                                0, nullptr);
        VkDeviceSize zero = 0;
        vkCmdBindVertexBuffers(command, 0, 1, &buffers[vertex].object, &zero);
        vkCmdDraw(command, count, 1, 0, 0);
        vkCmdEndRenderPass(command);
        VkBufferImageCopy copy{};
        copy.imageSubresource = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 0, 1};
        copy.imageExtent = {W, H, 1};
        vkCmdCopyImageToBuffer(command, images[0].object, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
                               buffers[readback].object, 1, &copy);
        VkBufferMemoryBarrier b{VK_STRUCTURE_TYPE_BUFFER_MEMORY_BARRIER};
        b.srcAccessMask = VK_ACCESS_TRANSFER_WRITE_BIT;
        b.dstAccessMask = VK_ACCESS_HOST_READ_BIT;
        b.srcQueueFamilyIndex = b.dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
        b.buffer = buffers[readback].object;
        b.size = VK_WHOLE_SIZE;
        vkCmdPipelineBarrier(command, VK_PIPELINE_STAGE_TRANSFER_BIT, VK_PIPELINE_STAGE_HOST_BIT, 0,
                             0, nullptr, 1, &b, 0, nullptr);
        ok(vkEndCommandBuffer(command), "end");
        VkSubmitInfo submit{VK_STRUCTURE_TYPE_SUBMIT_INFO};
        submit.commandBufferCount = 1;
        submit.pCommandBuffers = &command;
        ok(vkQueueSubmit(queue, 1, &submit, fence), "submit");
        ok(vkWaitForFences(device, 1, &fence, VK_TRUE, 10'000'000'000ull), "fence wait");
    }
    ~Test() {
        if (device) {
            vkDeviceWaitIdle(device);
            if (pipeline)
                vkDestroyPipeline(device, pipeline, nullptr);
            if (layout)
                vkDestroyPipelineLayout(device, layout, nullptr);
            if (descriptorPool)
                vkDestroyDescriptorPool(device, descriptorPool, nullptr);
            for (auto l : setLayouts)
                if (l)
                    vkDestroyDescriptorSetLayout(device, l, nullptr);
            for (auto s : shaders)
                vkDestroyShaderModule(device, s, nullptr);
            if (framebuffer)
                vkDestroyFramebuffer(device, framebuffer, nullptr);
            if (pass)
                vkDestroyRenderPass(device, pass, nullptr);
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
            if (fence)
                vkDestroyFence(device, fence, nullptr);
            if (pool)
                vkDestroyCommandPool(device, pool, nullptr);
            vkDestroyDevice(device, nullptr);
        }
        if (instance)
            vkDestroyInstance(instance, nullptr);
    }
};
int main(int argc, char **argv) {
    try {
        need(argc == 3, "graphics-test authored.metal output.rgba");
        std::ifstream input(argv[1]);
        std::string source{std::istreambuf_iterator<char>(input), {}};
        mine_msl_library *l{};
        char d[4096];
        int c = mine_msl_parse_library(source.data(), source.size(), &l, d, sizeof d);
        if (c)
            throw std::runtime_error(d);
        mine_msl_options vo{sizeof(vo), MINE_MSL_VERTEX, 0, 0},
            fo{sizeof(fo), MINE_MSL_FRAGMENT, 0, 0};
        mine_msl_module *v{}, *f{};
        c = mine_msl_compile_stage(l, "placeShape", &vo, &v, d, sizeof d);
        if (c)
            throw std::runtime_error(d);
        c = mine_msl_compile_stage(l, "paintShape", &fo, &f, d, sizeof d);
        if (c)
            throw std::runtime_error(d);
        mine_msl_library_destroy(l);
        Test t;
        t.init();
        std::array<float, 24> scene{};
        scene[0] = .5f;
        scene[8] = .5f;
        scene[13] = .75f;
        scene[18] = 1;
        scene[20] = .125f;
        scene[21] = -.125f;
        scene[23] = 1;
        std::array<float, 12> paint{};
        paint[0] = .5f;
        paint[1] = 1;
        paint[2] = .25f;
        paint[3] = 1;
        paint[8] = .8f;
        unsigned vs = t.buffer(sizeof(scene), VK_BUFFER_USAGE_UNIFORM_BUFFER_BIT, scene.data()),
                 fs = t.buffer(sizeof(paint), VK_BUFFER_USAGE_UNIFORM_BUFFER_BIT, paint.data());
        struct Vertex {
            float p[4], c[4];
        };
        std::vector<Vertex> vertices;
        std::array<std::array<float, 2>, 3> points{{{-1, -.5f}, {1, -.25f}, {-.5f, 1}}};
        for (float z : {.25f, .75f, -.25f, 1.25f})
            for (unsigned i = 0; i < 3; i++) {
                Vertex vtx{};
                vtx.p[0] = points[i][0];
                vtx.p[1] = points[i][1];
                vtx.p[2] = z;
                vtx.p[3] = 1;
                vtx.c[3] = 1;
                if (z == .25f)
                    vtx.c[i] = 1;
                else {
                    vtx.c[0] = 1;
                    vtx.c[1] = 1;
                    vtx.c[2] = 1;
                }
                vertices.push_back(vtx);
            }
        unsigned vb = t.buffer(vertices.size() * sizeof(Vertex), VK_BUFFER_USAGE_VERTEX_BUFFER_BIT,
                               vertices.data()),
                 rb = t.buffer(Test::W * Test::H * 4, VK_BUFFER_USAGE_TRANSFER_DST_BIT);
        t.setup(v, f, vs, fs);
        t.execute(vb, rb, vertices.size());
        auto pixels = (const unsigned char *)t.buffers[rb].mapped;
        std::ofstream out(argv[2], std::ios::binary);
        out.write((const char *)pixels, Test::W * Test::H * 4);
        unsigned inside = 0, outside = 0, maxError = 0, badPixels = 0;
        // Independently calculated transformed positions: (20,48), (52,42), (28,12).
        // Non-symmetric shape proves Metal Y-up clip -> top-left framebuffer mapping.
        // The later white triangles test depth rejection and z<0 / z>w clipping.
        double x0 = 20, y0 = 48, x1 = 52, y1 = 42, x2 = 28, y2 = 12;
        for (unsigned y = 0; y < Test::H; y++)
            for (unsigned x = 0; x < Test::W; x++) {
                double px = x + .5, py = y + .5,
                       den = (y1 - y2) * (x0 - x2) + (x2 - x1) * (y0 - y2);
                double a = ((y1 - y2) * (px - x2) + (x2 - x1) * (py - y2)) / den,
                       b = ((y2 - y0) * (px - x2) + (x0 - x2) * (py - y2)) / den, g = 1 - a - b;
                std::array<double, 4> expected{0, 0, 0, 255};
                if (a > 0 && b > 0 && g > 0) {
                    inside++;
                    expected = {a * .2 * 255, b * .4 * 255, g * .1 * 255, .4 * 255};
                } else
                    outside++;
                bool bad = false;
                for (unsigned c = 0; c < 4; c++) {
                    unsigned e = (unsigned)std::lround(expected[c]);
                    unsigned actual = pixels[(y * Test::W + x) * 4 + c];
                    unsigned delta = actual > e ? actual - e : e - actual;
                    maxError = std::max(maxError, delta);
                    bad |= delta > 1;
                }
                badPixels += bad;
            }
        need(inside == 552 && outside == 3544, "independent raster coverage fixture");
        need(badPixels == 0 && maxError <= 1,
             "GPU color/coverage/depth differs from independent Metal oracle");
        std::cout << "{\"device\":\"" << t.properties.deviceName
                  << "\",\"vendor\":" << t.properties.vendorID
                  << ",\"device_id\":" << t.properties.deviceID
                  << ",\"pixels\":4096,\"inside\":" << inside << ",\"outside\":" << outside
                  << ",\"max_error\":" << maxError << ",\"bad_pixels\":" << badPixels
                  << ",\"checks\":" << checks
                  << ",\"depth\":\"0..w preserved; behind/negative/far "
                     "rejected\",\"buffers\":\"VS0 and FS0 distinct descriptor sets and data\"}\n";
        mine_msl_module_destroy(v);
        mine_msl_module_destroy(f);
        return 0;
    } catch (const std::exception &e) {
        std::cerr << e.what() << "\n";
        return 1;
    }
}
