#pragma once

#include <cmath>
#include <cstddef>
#include <cstdint>
#include <vector>

namespace tc {

// Stateful streaming linear resampler. It carries only the previous sample and
// the fractional source phase, so packet boundaries stay continuous without
// copying/compacting an intermediate buffer.
class LinearResampler {
public:
    LinearResampler(uint32_t input_rate, uint32_t output_rate)
        : input_rate_(input_rate), output_rate_(output_rate),
          source_step_(output_rate == 0 ? 0.0 :
              static_cast<double>(input_rate) / static_cast<double>(output_rate)),
          integer_step_samples_(output_rate != 0 && input_rate % output_rate == 0
              ? input_rate / output_rate : 0) {}

    void Process(const float* input, size_t count, std::vector<float>& output) {
        output.clear();
        if (input == nullptr || count == 0 || input_rate_ == 0 || output_rate_ == 0) {
            return;
        }

        if (input_rate_ == output_rate_) {
            output.assign(input, input + count);
            return;
        }

        size_t output_count = 0;
        if (integer_step_samples_ != 0) {
            const int64_t distance = static_cast<int64_t>(count - 1) - static_cast<int64_t>(source_position_);
            if (distance > 0) {
                output_count = static_cast<size_t>(
                    (distance + static_cast<int64_t>(integer_step_samples_) - 1) /
                    static_cast<int64_t>(integer_step_samples_));
            }
        } else {
            const double distance_to_end = static_cast<double>(count - 1) - source_position_;
            if (distance_to_end > 0.0) {
                output_count = static_cast<size_t>(std::ceil(distance_to_end / source_step_));
            }
        }
        // Keep one spare slot for a possible floating-point boundary roundoff
        // in the non-integer-rate path; the final resize trims it away.
        output.resize(output_count + (integer_step_samples_ == 0 && output_count != 0 ? 1 : 0));
        size_t output_index = 0;

        if (integer_step_samples_ != 0) {
            // Common WASAPI rates (48 kHz -> 16 kHz, 32 kHz -> 16 kHz) need
            // only sample selection; avoid interpolation math entirely.
            int64_t source_index = static_cast<int64_t>(source_position_);
            const int64_t sample_count = static_cast<int64_t>(count);
            const int64_t step = static_cast<int64_t>(integer_step_samples_);
            while (source_index + 1 < sample_count) {
                output[output_index++] = source_index < 0
                    ? previous_sample_
                    : input[static_cast<size_t>(source_index)];
                source_index += step;
            }
            source_position_ = static_cast<double>(source_index - sample_count);
        } else {
            while (source_position_ + 1.0 < static_cast<double>(count)) {
                float a;
                float b;
                float fraction;

                if (source_position_ < 0.0) {
                    // The next output point lies between the previous packet's
                    // final sample (-1) and this packet's first sample (0).
                    a = previous_sample_;
                    b = input[0];
                    fraction = static_cast<float>(source_position_ + 1.0);
                } else {
                    const size_t index = static_cast<size_t>(source_position_);
                    a = input[index];
                    b = input[index + 1];
                    fraction = static_cast<float>(source_position_ - static_cast<double>(index));
                }

                output[output_index++] = a + (b - a) * fraction;
                source_position_ += source_step_;
            }
            // Move the source-position origin to the next packet. The phase
            // remains in [-1, source_step), sufficient for interpolation.
            source_position_ -= static_cast<double>(count);
        }
        output.resize(output_index);
        previous_sample_ = input[count - 1];
    }

    void Reset() noexcept {
        source_position_ = 0.0;
        previous_sample_ = 0.0f;
    }

private:
    uint32_t input_rate_;
    uint32_t output_rate_;
    double source_step_;
    uint32_t integer_step_samples_ = 0;
    double source_position_ = 0.0;
    float previous_sample_ = 0.0f;
};

} // namespace tc
