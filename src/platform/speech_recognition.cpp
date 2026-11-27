// SPDX-License-Identifier: MIT -- optional offline PocketSphinx 5 file recognition.
#include "../../sdk/include/mine/asset_reader_abi.h"
#include "../../sdk/include/mine/speech_recognition_abi.h"
#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <dlfcn.h>
#include <memory>
#include <mutex>
#include <string>
#include <string_view>
#include <unordered_map>
#include <utility>
#include <unistd.h>
#include <vector>

namespace mine {
uintptr_t asset_reader_symbol(const std::string &);
namespace {
struct Config;
struct Decoder;
struct Segment;
struct LogMath;

struct Provider {
    Config *(*configInit)(const void *) = nullptr;
    int (*configFree)(Config *) = nullptr;
    const void *(*setString)(Config *, const char *, const char *) = nullptr;
    Decoder *(*init)(Config *) = nullptr;
    int (*freeDecoder)(Decoder *) = nullptr;
    int (*start)(Decoder *) = nullptr;
    int (*process)(Decoder *, const int16_t *, size_t, int, int) = nullptr;
    int (*finish)(Decoder *) = nullptr;
    Segment *(*segments)(Decoder *) = nullptr;
    Segment *(*nextSegment)(Segment *) = nullptr;
    void (*freeSegment)(Segment *) = nullptr;
    const char *(*word)(Segment *) = nullptr;
    void (*frames)(Segment *, int *, int *) = nullptr;
    int32_t (*score)(Segment *, int32_t *, int32_t *, int32_t *) = nullptr;
    LogMath *(*logMath)(Decoder *) = nullptr;
    double (*exp)(LogMath *, int) = nullptr;
    std::string acoustic, language, dictionary;
    bool available = false;
    mutable std::mutex initializationMutex;
    mutable Decoder *preparedDecoder = nullptr;

    Decoder *createDecoder() const {
        Config *config = configInit(nullptr);
        if (!config) return nullptr;
        const bool configured = setString(config, "hmm", acoustic.c_str()) &&
                                setString(config, "lm", language.c_str()) &&
                                setString(config, "dict", dictionary.c_str()) &&
                                setString(config, "loglevel", "ERROR");
        Decoder *decoder = configured ? init(config) : nullptr;
        configFree(config);
        return decoder;
    }

    Provider() {
        const char *configured = std::getenv("MINE_SPEECH_MODEL_DIR");
        for (const char *base : {configured ? configured : "/usr/share/pocketsphinx/model/en-us",
                                 configured ? configured : "/usr/local/share/pocketsphinx/model/en-us"}) {
            if (*base != '/') continue;
            acoustic = std::string(base) + "/en-us";
            language = std::string(base) + "/en-us.lm.bin";
            dictionary = std::string(base) + "/cmudict-en-us.dict";
            if (access((acoustic + "/mdef").c_str(), R_OK) == 0 &&
                access(language.c_str(), R_OK) == 0 && access(dictionary.c_str(), R_OK) == 0)
                break;
            acoustic.clear();
        }
        if (acoustic.empty()) return;
        void *library = dlopen("libpocketsphinx.so.5", RTLD_NOW | RTLD_LOCAL);
        if (!library) return;
        // Keep the successful provider loaded for native tasks that outlive a guest image.
#define LOAD(member, name) member = reinterpret_cast<decltype(member)>(dlsym(library, name))
        LOAD(configInit, "ps_config_init");
        LOAD(configFree, "ps_config_free");
        LOAD(setString, "ps_config_set_str");
        LOAD(init, "ps_init");
        LOAD(freeDecoder, "ps_free");
        LOAD(start, "ps_start_utt");
        LOAD(process, "ps_process_raw");
        LOAD(finish, "ps_end_utt");
        LOAD(segments, "ps_seg_iter");
        LOAD(nextSegment, "ps_seg_next");
        LOAD(freeSegment, "ps_seg_free");
        LOAD(word, "ps_seg_word");
        LOAD(frames, "ps_seg_frames");
        LOAD(score, "ps_seg_prob");
        LOAD(logMath, "ps_get_logmath");
        LOAD(exp, "logmath_exp");
#undef LOAD
        available = configInit && configFree && setString && init && freeDecoder && start &&
                    process && finish && segments && nextSegment && freeSegment && word &&
                    frames && score && logMath && exp;
        if (available) {
            // Let the engine validate the complete model before advertising it.
            preparedDecoder = createDecoder();
            available = preparedDecoder != nullptr;
        }
        if (!available) dlclose(library);
    }

    Decoder *takeDecoder() const {
        std::lock_guard lock(initializationMutex);
        if (preparedDecoder) return std::exchange(preparedDecoder, nullptr);
        return createDecoder();
    }

    ~Provider() {
        if (preparedDecoder) freeDecoder(preparedDecoder);
    }
};

const Provider &provider() {
    static const Provider instance;
    return instance;
}

constexpr uint32_t sampleRate = 16000;
constexpr size_t batchSamples = 5 * sampleRate;

struct Task {
    Decoder *decoder = nullptr;
    int (*freeDecoder)(Decoder *) = nullptr;
    void *reader = nullptr;
    std::mutex mutex;
    std::vector<int16_t> pcm;
    std::vector<int16_t> initialAudio;
    std::vector<uint8_t> result;
    double sourceOffset = 0;
    bool receivedAudio = false;
    bool streaming = false;
    int32_t status = MINE_ASR_OK;

    ~Task() {
        static const auto close = reinterpret_cast<decltype(&mine_host_asset_reader_audio_close)>(
            asset_reader_symbol("_mine_host_asset_reader_audio_close"));
        close(reader);
        if (decoder) freeDecoder(decoder);
    }

    int32_t open(int fd) {
        static const auto startAudio = reinterpret_cast<decltype(&mine_host_asset_reader_audio_open)>(
            asset_reader_symbol("_mine_host_asset_reader_audio_open"));
        const auto &engine = provider();
        if (!engine.available) return MINE_ASR_UNAVAILABLE;
        mine_reader_audio_info info{};
        if (startAudio(fd, -1, sampleRate, 1, &reader, &info) != MINE_READER_OK)
            return MINE_ASR_INVALID_AUDIO;
        freeDecoder = engine.freeDecoder;
        decoder = engine.takeDecoder();
        return decoder && engine.start(decoder) >= 0 ? MINE_ASR_OK : MINE_ASR_FAILED;
    }

    int32_t collect() {
        const auto &engine = provider();
        if (!receivedAudio) return MINE_ASR_NO_SPEECH;
        if (!streaming && engine.process(decoder, initialAudio.data(), initialAudio.size(), 0, 1) < 0)
            return MINE_ASR_FAILED;
        if (engine.finish(decoder) < 0) return MINE_ASR_FAILED;
        Segment *segment = engine.segments(decoder);
        try {
            for (; segment; segment = engine.nextSegment(segment)) {
                std::string_view word = engine.word(segment);
                if (word.empty() || word.starts_with('<') || word.starts_with('[')) continue;
                const size_t alternate = word.find('(');
                if (alternate != std::string_view::npos && word.ends_with(')'))
                    word = word.substr(0, alternate);
                if (word.empty()) continue;

                int begin = 0, end = 0;
                engine.frames(segment, &begin, &end);
                const double confidence = engine.exp(engine.logMath(decoder),
                    engine.score(segment, nullptr, nullptr, nullptr));
                // The standard English model runs at 100 decoder frames per second.
                mine_asr_word entry{sourceOffset + begin / 100.0, (end - begin + 1) / 100.0,
                    static_cast<float>(std::clamp(confidence, 0.0, 1.0)), uint32_t(word.size())};
                auto *header = reinterpret_cast<const uint8_t *>(&entry);
                result.insert(result.end(), header, header + sizeof(entry));
                result.insert(result.end(), word.begin(), word.end());
            }
        } catch (...) {
            if (segment) engine.freeSegment(segment);
            throw;
        }
        return result.empty() ? MINE_ASR_NO_SPEECH : MINE_ASR_DONE;
    }

    int32_t step() {
        static const auto nextAudio = reinterpret_cast<decltype(&mine_host_asset_reader_audio_next)>(
            asset_reader_symbol("_mine_host_asset_reader_audio_next"));
        // Bound a host call so guest cancellation can be observed between chunks.
        for (int batch = 0; batch < 8; ++batch) {
            mine_reader_audio_frame frame{};
            const int32_t read = nextAudio(reader, &frame);
            if (read == MINE_READER_END) return collect();
            if (read != MINE_READER_OK) return MINE_ASR_INVALID_AUDIO;
            if (!receivedAudio) {
                receivedAudio = true;
                sourceOffset = std::max<int64_t>(0, frame.start) / double(sampleRate);
            }
            pcm.resize(frame.frames);
            for (size_t i = 0; i < pcm.size(); ++i) {
                const float sample = frame.samples[i];
                pcm[i] = std::isfinite(sample)
                    ? int16_t(std::lrint(std::clamp(sample, -1.0f, 32767.0f / 32768) * 32768)) : 0;
            }
            const auto &engine = provider();
            if (!streaming && initialAudio.size() + pcm.size() <= batchSamples) {
                // Short files fit in a bounded buffer and benefit from batch
                // cepstral normalization. Larger files retain streaming memory use.
                initialAudio.insert(initialAudio.end(), pcm.begin(), pcm.end());
                continue;
            }
            if (!streaming) {
                streaming = true;
                if (!initialAudio.empty() && engine.process(decoder, initialAudio.data(), initialAudio.size(), 0, 0) < 0)
                    return MINE_ASR_FAILED;
                std::vector<int16_t>().swap(initialAudio);
            }
            if (engine.process(decoder, pcm.data(), pcm.size(), 0, 0) < 0)
                return MINE_ASR_FAILED;
        }
        return MINE_ASR_OK;
    }
};

std::mutex taskMutex;
std::unordered_map<uint64_t, std::shared_ptr<Task>> tasks;
uint64_t nextToken = 1;

std::shared_ptr<Task> findTask(uint64_t token) {
    std::lock_guard lock(taskMutex);
    auto found = tasks.find(token);
    return found == tasks.end() ? nullptr : found->second;
}
}

extern "C" int32_t mine_host_asr_available(void) {
    try { return provider().available; } catch (...) { return 0; }
}

extern "C" int32_t mine_host_asr_open(int32_t fd, uint64_t *token) {
    if (!token) return MINE_ASR_FAILED;
    *token = 0;
    try {
        auto task = std::make_shared<Task>();
        const int32_t status = task->open(fd);
        if (status != MINE_ASR_OK) return status;
        std::lock_guard lock(taskMutex);
        const uint64_t id = nextToken++;
        tasks.emplace(id, std::move(task));
        *token = id;
        return MINE_ASR_OK;
    } catch (...) {
        return MINE_ASR_FAILED;
    }
}

extern "C" int32_t mine_host_asr_step(uint64_t token, uint64_t *length) {
    if (!length) return MINE_ASR_FAILED;
    *length = 0;
    const auto task = findTask(token);
    if (!task) return MINE_ASR_FAILED;
    std::lock_guard lock(task->mutex);
    if (task->status == MINE_ASR_OK) {
        try { task->status = task->step(); }
        catch (...) { task->status = MINE_ASR_FAILED; }
    }
    if (task->status == MINE_ASR_DONE) *length = task->result.size();
    return task->status;
}

extern "C" int32_t mine_host_asr_copy_result(uint64_t token, void *bytes, uint64_t length) {
    const auto task = findTask(token);
    if (!task || !bytes) return MINE_ASR_FAILED;
    std::lock_guard lock(task->mutex);
    if (task->status != MINE_ASR_DONE || length != task->result.size()) return MINE_ASR_FAILED;
    std::memcpy(bytes, task->result.data(), length);
    return MINE_ASR_OK;
}

extern "C" void mine_host_asr_close(uint64_t token) {
    std::shared_ptr<Task> closing;
    std::lock_guard lock(taskMutex);
    auto found = tasks.find(token);
    if (found == tasks.end()) return;
    closing = std::move(found->second);
    tasks.erase(found);
}
}
