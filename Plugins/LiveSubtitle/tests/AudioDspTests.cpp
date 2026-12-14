#include "TestAssert.h"
#include "audio/LinearResampler.h"

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <iostream>
#include <vector>

namespace {

std::vector<float> MakeSignal(size_t count) {
    std::vector<float> signal(count);
    for (size_t i = 0; i < count; ++i) {
        const double phase = static_cast<double>(i) * 0.013;
        signal[i] = static_cast<float>(0.65 * std::sin(phase) + 0.2 * std::cos(phase * 0.37));
    }
    return signal;
}

void TestPacketizedResamplingMatchesOneShot(uint32_t input_rate) {
    constexpr uint32_t output_rate = 16000;
    const auto input = MakeSignal(input_rate / 2);

    tc::LinearResampler one_shot(input_rate, output_rate);
    std::vector<float> expected;
    one_shot.Process(input.data(), input.size(), expected);

    tc::LinearResampler streaming(input_rate, output_rate);
    std::vector<float> packet_output;
    std::vector<float> actual;
    size_t offset = 0;
    constexpr size_t packet_sizes[] = {137, 512, 79, 1024, 251, 333};
    size_t packet_index = 0;
    while (offset < input.size()) {
        const size_t count = std::min(packet_sizes[packet_index++ % std::size(packet_sizes)], input.size() - offset);
        streaming.Process(input.data() + offset, count, packet_output);
        actual.insert(actual.end(), packet_output.begin(), packet_output.end());
        offset += count;
    }

    TC_ASSERT(actual.size() == expected.size());
    for (size_t i = 0; i < expected.size(); ++i) {
        TC_ASSERT(std::abs(actual[i] - expected[i]) < 1.0e-5f);
    }
}

void TestEqualRateIsPassThrough() {
    const auto input = MakeSignal(4096);
    tc::LinearResampler resampler(16000, 16000);
    std::vector<float> output;
    resampler.Process(input.data(), input.size(), output);
    TC_ASSERT(output == input);
}

void TestEmptyInputIsSafe() {
    tc::LinearResampler resampler(48000, 16000);
    std::vector<float> output{1.0f};
    resampler.Process(nullptr, 0, output);
    TC_ASSERT(output.empty());
}

} // namespace

int main() {
    TestPacketizedResamplingMatchesOneShot(48000);
    TestPacketizedResamplingMatchesOneShot(44100);
    TestPacketizedResamplingMatchesOneShot(8000);
    TestEqualRateIsPassThrough();
    TestEmptyInputIsSafe();
    std::cout << "[PASS] AudioDspTests (5/5)" << std::endl;
    return 0;
}
