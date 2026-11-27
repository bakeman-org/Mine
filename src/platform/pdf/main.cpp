// SPDX-License-Identifier: MIT -- native helper linked to a source-built Poppler.
#include "../../../sdk/include/mine/pdf_abi.h"
#include "../../../sdk/include/mine/render_protocol.h"
#include <cerrno>
#include <charconv>
#include <cmath>
#include <cstring>
#include <memory>
#include <poppler-document.h>
#include <poppler-page-renderer.h>
#include <poppler-page.h>
#include <poppler-page-private.h>
#include <poppler-document-private.h>
#include <SplashOutputDev.h>
#include <splash/SplashBitmap.h>
#include <algorithm>
#include <limits>
#include <string>
#include <string_view>
#include <sys/mman.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <unistd.h>

namespace {
bool writeAll(const void *data, size_t length) {
    auto p = static_cast<const char *>(data);
    while (length) {
        ssize_t n = write(STDOUT_FILENO, p, length);
        if (n < 0 && errno == EINTR)
            continue;
        if (n <= 0)
            return false;
        p += n;
        length -= static_cast<size_t>(n);
    }
    return true;
}
bool parse(const char *arg, int &value) {
    auto end = arg + strlen(arg);
    auto result = std::from_chars(arg, end, value);
    return result.ec == std::errc() && result.ptr == end && value >= 0;
}
int produceText(const char *bytes, int length, int index, size_t limit) {
    std::unique_ptr<poppler::document> document(poppler::document::load_from_raw_data(bytes, length));
    if (!document || document->is_locked() || index >= document->pages()) return 2;
    int first = index < 0 ? 0 : index;
    int end = index < 0 ? document->pages() : index + 1;
    std::string text;
    bool hasText = false;
    for (int i = first; i < end; ++i) {
        std::unique_ptr<poppler::page> page(document->create_page(i));
        if (!page) return 2;
        auto utf8 = page->text({}, poppler::page::non_raw_non_physical_layout).to_utf8();
        // Poppler adds trailing line breaks and a form feed to its page output.
        while (!utf8.empty() && (utf8.back() == '\n' || utf8.back() == '\r' || utf8.back() == '\f'))
            utf8.pop_back();
        size_t separator = i != first;
        if (separator > limit - text.size() || utf8.size() > limit - text.size() - separator)
            return 3;
        if (separator) text.push_back('\n');
        if (!utf8.empty()) {
            hasText = true;
            text.append(utf8.data(), utf8.size());
        }
    }
    return !hasText || writeAll(text.data(), text.size()) ? 0 : 3;
}
// Explicit-box rendering uses the same Poppler document/parser and Splash backend.
// Map the selected user-space box through Poppler's page CTM, then request that
// viewport from the full media page. The legacy crop renderer below is unchanged.
poppler::image renderBox(const poppler::page *page, const mine_pdf_info &info, int box, int width, int height) {
    const double *bounds = info.boxes[box];
    bool quarter = info.rotation % 180 != 0;
    double horizontal = quarter ? bounds[3] : bounds[2];
    double vertical = quarter ? bounds[2] : bounds[3];
    if (!(horizontal > 0 && vertical > 0))
        return {};
    double xdpi = 72.0 * width / horizontal, ydpi = 72.0 * height / vertical;
    auto internals = poppler::page_private::get(page);
    double ctm[6];
    internals->page->getDefaultCTM(ctm, xdpi, ydpi, 0, true, true);
    double left = std::numeric_limits<double>::infinity();
    double top = left;
    for (int y = 0; y < 2; ++y) {
        for (int x = 0; x < 2; ++x) {
            double px = bounds[0] + x * bounds[2], py = bounds[1] + y * bounds[3];
            left = std::min(left, ctm[0] * px + ctm[2] * py + ctm[4]);
            top = std::min(top, ctm[1] * px + ctm[3] * py + ctm[5]);
        }
    }
    if (!std::isfinite(left) || !std::isfinite(top) ||
        left < std::numeric_limits<int>::min() || left > std::numeric_limits<int>::max() ||
        top < std::numeric_limits<int>::min() || top > std::numeric_limits<int>::max())
        return {};
    int sx = static_cast<int>(std::floor(left + 1e-9));
    int sy = static_cast<int>(std::floor(top + 1e-9));
    SplashOutputDev output(splashModeXBGR8, 4, nullptr, true);
    output.setFontAntialias(true);
    output.setVectorAntialias(true);
    PDFDoc *document = internals->doc->doc.get();
    output.startDoc(document);
    document->displayPageSlice(&output, internals->index + 1, xdpi, ydpi, 0,
                               true, false, false, sx, sy, width, height);
    SplashBitmap *bitmap = output.getBitmap();
    if (!bitmap || bitmap->getWidth() != width || bitmap->getHeight() != height ||
        !bitmap->convertToXBGR(SplashBitmap::conversionAlpha))
        return {};
    poppler::image image(reinterpret_cast<char *>(bitmap->getDataPtr()), width, height,
                         poppler::image::format_argb32);
    return image.copy();
}
int produce(const char *bytes, int length, int index, int width, int height, int box, bool explicitBox) {
    std::unique_ptr<poppler::document> doc(poppler::document::load_from_raw_data(bytes, length));
    if (!doc || doc->is_locked() || index >= doc->pages())
        return 2;
    std::unique_ptr<poppler::page> page(doc->create_page(index));
    if (!page)
        return 2;
    mine_pdf_info info{};
    info.pages = doc->pages();
    switch (page->orientation()) {
    case poppler::page::landscape:
        info.rotation = 90;
        break;
    case poppler::page::upside_down:
        info.rotation = 180;
        break;
    case poppler::page::seascape:
        info.rotation = 270;
        break;
    default:
        break;
    }
    for (int i = 0; i < 5; i++) {
        auto r = page->page_rect(static_cast<poppler::page_box_enum>(i));
        double *box = info.boxes[i];
        box[0] = r.x();
        box[1] = r.y();
        box[2] = r.width();
        box[3] = r.height();
        for (unsigned j = 0; j < 4; j++)
            if (!std::isfinite(box[j]))
                return 2;
    }
    if (!width && !height)
        return writeAll(&info, sizeof(info)) ? 0 : 3;
    double w = info.boxes[1][2], h = info.boxes[1][3];
    if (!(w > 0 && h > 0))
        return 2;
    bool quarter = info.rotation % 180 != 0;
    poppler::page_renderer renderer;
    renderer.set_render_hints(poppler::page_renderer::antialiasing |
                              poppler::page_renderer::text_antialiasing |
                              poppler::page_renderer::ignore_paper_color);
    renderer.set_image_format(poppler::image::format_argb32);
    auto img = explicitBox && box != 1
                   ? renderBox(page.get(), info, box, width, height)
                   : renderer.render_page(page.get(), 72.0 * width / (quarter ? h : w),
                                          72.0 * height / (quarter ? w : h), 0, 0, width, height);
    if (!img.is_valid() || img.width() != width || img.height() != height)
        return 3;
    // Splash supplies straight BGRA. Mine canvases store premultiplied ARGB words.
    for (int y = 0; y < height; y++) {
        auto row = reinterpret_cast<uint8_t *>(img.data() + size_t(y) * img.bytes_per_row());
        for (int x = 0; x < width; x++) {
            auto p = row + 4 * x;
            for (int c = 0; c < 3; c++)
                p[c] = uint8_t((p[c] * p[3] + 127) / 255);
        }
        if (!writeAll(row, size_t(width) * 4))
            return 3;
    }
    return 0;
}
} // namespace
static int renderMain(int argc, char **argv) {
    if (argc != 4) return 2;
    int index = 0, width = 0, height = 0, box = 1;
    bool text = !strncmp(argv[1], "text:", 5);
    bool explicitBox = !strncmp(argv[1], "box:", 4);
    bool pageValid = false;
    if (text) {
        if (std::string_view(argv[1] + 5) == "-1") {
            index = -1;
            pageValid = true;
        } else {
            pageValid = parse(argv[1] + 5, index);
        }
    } else if (explicitBox) {
        const char *separator = strchr(argv[1] + 4, ':');
        if (separator) {
            auto parsed = std::from_chars(argv[1] + 4, separator, index);
            pageValid = parsed.ec == std::errc() && parsed.ptr == separator && index >= 0 &&
                        parse(separator + 1, box) && box <= 4;
        }
    } else {
        pageValid = parse(argv[1], index);
    }
    struct stat st{};
    if (!pageValid || !parse(argv[2], width) || !parse(argv[3], height) ||
        fstat(0, &st) || st.st_size <= 0 || st.st_size > MINE_PDF_MAX_BYTES)
        return 2;
    if (text) {
        if (!width || width > MINE_PDF_MAX_TEXT_BYTES || height) return 2;
    } else if (bool(width) != bool(height) || width > MINE_PDF_MAX_SIDE || height > MINE_PDF_MAX_SIDE ||
               int64_t(width) * height > MINE_PDF_MAX_PIXELS) return 2;
    rlimit cpu{15, 16}, memory{1024ull * 1024 * 1024, 1024ull * 1024 * 1024};
    setrlimit(RLIMIT_CPU, &cpu);
    setrlimit(RLIMIT_AS, &memory);
    void *base = mmap(nullptr, st.st_size, PROT_READ, MAP_PRIVATE, 0, 0);
    if (base == MAP_FAILED)
        return 2;
    auto *source = static_cast<const char *>(base);
    int length = static_cast<int>(st.st_size);
    int result = text ? produceText(source, length, index, size_t(width))
                      : produce(source, length, index, width, height, box, explicitBox);
    munmap(base, st.st_size);
    return result;
}
int main(int argc, char **argv) {
    bool completion = argc == 5 && !strcmp(argv[4], MINE_RENDER_RESULT_ARGUMENT);
    int status = renderMain(completion ? 4 : argc, argv);
    return completion ? mine_render_complete(status) : status;
}
