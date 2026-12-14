#include "pipeline/TranslationQueue.h"
#include "audio/LinearResampler.h"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <cstdint>
#include <iostream>
#include <limits>
#include <mutex>
#include <stop_token>
#include <utility>
#include <vector>

namespace {

class BaselineScanQueue {
public:
    explicit BaselineScanQueue(uint32_t capacity) : capacity_(capacity) {}

    bool Enqueue(tc::TranslationItem item) {
        std::lock_guard<std::mutex> lock(mutex_);
        if (items_.size() >= capacity_) return false;
        items_.push_back(std::move(item));
        cv_.notify_one();
        return true;
    }

    bool Pop(tc::TranslationItem& out) {
        std::unique_lock<std::mutex> lock(mutex_);
        cv_.wait(lock, std::stop_token{}, [this] { return !items_.empty(); });
        const auto now = std::chrono::steady_clock::now();
        auto best = items_.begin();
        int best_priority = Effective(*best, now);
        for (auto it = std::next(items_.begin()); it != items_.end(); ++it) {
            const int priority = Effective(*it, now);
            if (priority < best_priority ||
                (priority == best_priority && it->sequence_id < best->sequence_id)) {
                best = it;
                best_priority = priority;
            }
        }
        out = std::move(*best);
        items_.erase(best);
        return true;
    }

private:
    static int Effective(const tc::TranslationItem& item,
                         std::chrono::steady_clock::time_point now) {
        const auto elapsed = std::chrono::duration_cast<std::chrono::milliseconds>(now - item.enqueue_time).count();
        const int boosts = elapsed > 0 ? static_cast<int>(elapsed / 60000) : 0;
        return std::max(0, static_cast<int>(item.priority) - boosts);
    }

    uint32_t capacity_;
    std::mutex mutex_;
    std::condition_variable_any cv_;
    std::vector<tc::TranslationItem> items_;
};

class BucketQueueAdapter {
public:
    explicit BucketQueueAdapter(uint32_t capacity) : queue_(capacity, 60000, 1) {}
    bool Enqueue(tc::TranslationItem item) { return queue_.Enqueue(std::move(item)) == TC_STATUS_OK; }
    bool Pop(tc::TranslationItem& out) { return queue_.PopNext(std::stop_token{}, out); }
private:
    tc::TranslationQueue queue_;
};

template <typename Queue, typename Push, typename Pop>
double MeasureQueue(Push push, Pop pop, int rounds) {
    constexpr uint32_t count = 256;
    const auto start = std::chrono::steady_clock::now();
    for (int round = 0; round < rounds; ++round) {
        Queue queue(count);
        const auto now = std::chrono::steady_clock::now();
        for (uint32_t i = 0; i < count; ++i) {
            tc::TranslationItem item;
            item.request_id = static_cast<uint64_t>(i + 1);
            item.sequence_id = static_cast<uint64_t>(i + 1);
            item.priority = static_cast<TC_Priority>(i % 4);
            item.enqueue_time = now;
            push(queue, std::move(item));
        }
        tc::TranslationItem out;
        for (uint32_t i = 0; i < count; ++i) pop(queue, out);
    }
    const auto elapsed = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - start).count();
    return elapsed;
}


void LegacyPacketResample(const std::vector<float>& input, std::vector<float>& output) {
    constexpr double ratio = 3.0; // 48 kHz -> 16 kHz
    const size_t count = static_cast<size_t>(static_cast<double>(input.size()) / ratio);
    output.resize(count);
    for (size_t i = 0; i < count; ++i) {
        const double source = static_cast<double>(i) * ratio;
        const size_t left = static_cast<size_t>(source);
        const size_t right = std::min(left + 1, input.size() - 1);
        const float fraction = static_cast<float>(source - static_cast<double>(left));
        output[i] = input[left] * (1.0f - fraction) + input[right] * fraction;
    }
}

template <typename Process>
double MeasureResampler(Process process, const std::vector<float>& input,
                        std::vector<float>& output, int packets, double& checksum) {
    const auto start = std::chrono::steady_clock::now();
    for (int i = 0; i < packets; ++i) {
        process(input, output);
        for (const float sample : output) {
            checksum += static_cast<double>(sample);
        }
    }
    return std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - start).count();
}

} // namespace

int main() {
    constexpr int rounds = 1500;
    const double baseline_ms = MeasureQueue<BaselineScanQueue>(
        [](auto& q, auto item) { q.Enqueue(std::move(item)); },
        [](auto& q, auto& item) { q.Pop(item); }, rounds);
    const double optimized_ms = MeasureQueue<BucketQueueAdapter>(
        [](auto& q, auto item) { q.Enqueue(std::move(item)); },
        [](auto& q, auto& item) { q.Pop(item); }, rounds);

    std::cout << "scheduler benchmark: " << rounds << " batches x 256 requests\n"
              << "baseline scan/erase: " << baseline_ms << " ms\n"
              << "four-bucket queue:   " << optimized_ms << " ms\n"
              << "speedup:             " << (baseline_ms / optimized_ms) << "x\n";

    std::vector<float> input(480);
    for (size_t i = 0; i < input.size(); ++i) {
        input[i] = static_cast<float>(0.7 * std::sin(static_cast<double>(i) * 0.013));
    }
    std::vector<float> output;
    constexpr int packet_count = 200000;
    double legacy_checksum = 0.0;
    const double legacy_resample_ms = MeasureResampler(
        [](const auto& in, auto& out) { LegacyPacketResample(in, out); },
        input, output, packet_count, legacy_checksum);

    tc::LinearResampler streaming_resampler(48000, 16000);
    double streaming_checksum = 0.0;
    const double streaming_resample_ms = MeasureResampler(
        [&streaming_resampler](const auto& in, auto& out) {
            streaming_resampler.Process(in.data(), in.size(), out);
        }, input, output, packet_count, streaming_checksum);

    std::cout << "resampler benchmark: " << packet_count << " packets of 480 samples\n"
              << "legacy stateless:    " << legacy_resample_ms << " ms\n"
              << "streaming stateful:  " << streaming_resample_ms << " ms\n"
              << "speedup:             " << (legacy_resample_ms / streaming_resample_ms) << "x\n"
              << "checksum:            " << (legacy_checksum + streaming_checksum) << "\n";
}
