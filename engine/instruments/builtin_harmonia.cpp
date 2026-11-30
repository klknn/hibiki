#include "engine/instruments/builtin_harmonia.hpp"

#include <algorithm>
#include <cmath>
#include <cstring>

namespace hibiki {

static const std::string kHarmoniaName = BuiltinHarmonia::kName;
static const std::string kHarmoniaPath = BuiltinHarmonia::kPath;

struct HarmoniaDspState;

struct HarmoniaMidiEvent {
  int sample_offset = 0;
  int pitch = 60;
  float velocity = 0.0f;
  bool is_note_on = false;
  float pan = 0.0f;
};

HarmoniaDspState* d_harmonia_create();
void d_harmonia_destroy(HarmoniaDspState* state);
void d_harmonia_reset(HarmoniaDspState* state);
double d_harmonia_get_default_value(int id);
void d_harmonia_set_parameter(HarmoniaDspState* state, uint32_t id,
                              float value);
float d_harmonia_get_parameter(const HarmoniaDspState* state, uint32_t id);
void d_harmonia_set_partials(HarmoniaDspState* state, const float* amps,
                             int count);
void d_harmonia_get_partials(const HarmoniaDspState* state, float* out_amps,
                             int count);
void d_harmonia_process(HarmoniaDspState* state, float* out_l, float* out_r,
                        int num_samples, double sample_rate,
                        const HarmoniaMidiEvent* events, int num_events);

struct BuiltinHarmonia::Impl {
  HarmoniaDspState* state = nullptr;
  double sample_rate = 44100.0;
  int current_program = 0;

  Impl() : state(d_harmonia_create()) {}
  ~Impl() { d_harmonia_destroy(state); }
};

BuiltinHarmonia::BuiltinHarmonia() : impl_(std::make_unique<Impl>()) {}
BuiltinHarmonia::~BuiltinHarmonia() = default;

bool BuiltinHarmonia::load(const std::string& /*path*/, int /*plugin_index*/,
                           double sample_rate) {
  impl_->sample_rate = sample_rate > 0.0 ? sample_rate : 44100.0;
  d_harmonia_reset(impl_->state);
  return true;
}

void BuiltinHarmonia::process(float** /*inputs*/, float** outputs,
                              int num_samples,
                              const HostProcessContext& context,
                              const std::vector<MidiNoteEvent>& events,
                              float** /*sidechain*/) {
  if (!outputs || !outputs[0] || !outputs[1] || num_samples <= 0) return;
  double sr =
      context.sampleRate > 0.0 ? context.sampleRate : impl_->sample_rate;
  std::vector<HarmoniaMidiEvent> d_events;
  d_events.reserve(events.size());
  for (const auto& ev : events) {
    HarmoniaMidiEvent dev;
    dev.sample_offset = ev.sampleOffset;
    dev.pitch = ev.pitch;
    dev.velocity = ev.velocity;
    dev.is_note_on = ev.isNoteOn;
    dev.pan = ev.pan;
    d_events.push_back(dev);
  }
  d_harmonia_process(impl_->state, outputs[0], outputs[1], num_samples, sr,
                     d_events.empty() ? nullptr : d_events.data(),
                     static_cast<int>(d_events.size()));
}

int BuiltinHarmonia::getParameterCount() const { return kTotalParams; }

bool BuiltinHarmonia::getParameterInfo(int index, VstParamInfo& info) const {
  if (index < 0 || index >= kTotalParams) return false;
  static const char* kParamNames[kTotalParams] = {
      "Filter Cutoff", "Filter Res",     "Filter Width",  "Filter Slope",
      "Prism",         "Harmonizer Mix", "Harm Even/Odd", "Harm Octave",
      "Blur Attack",   "Blur Release",   "Spectral Tilt", "Env Attack",
      "Env Decay",     "Env Sustain",    "Env Release",   "Stereo Spread",
      "Master Volume", "Enable",
  };
  info.id = static_cast<uint32_t>(index);
  info.name = kParamNames[index];
  info.defaultValue = d_harmonia_get_default_value(index);
  return true;
}

void BuiltinHarmonia::setParameterValue(uint32_t id, double value) {
  d_harmonia_set_parameter(impl_->state, id, static_cast<float>(value));
}

double BuiltinHarmonia::getParameterValue(uint32_t id) const {
  return d_harmonia_get_parameter(impl_->state, id);
}

const std::string& BuiltinHarmonia::getName() const { return kHarmoniaName; }
const std::string& BuiltinHarmonia::getPath() const { return kHarmoniaPath; }
int BuiltinHarmonia::getPluginIndex() const { return 0; }
bool BuiltinHarmonia::isInstrument() const { return true; }

bool BuiltinHarmonia::getState(std::vector<uint8_t>& state) const {
  state.clear();
  auto appendBytes = [&](const void* ptr, size_t n) {
    const auto* b = static_cast<const uint8_t*>(ptr);
    state.insert(state.end(), b, b + n);
  };
  const char magic[4] = {'H', 'R', 'M', 'N'};
  uint32_t version = 1;
  uint32_t param_count = kTotalParams;
  uint32_t partial_count = kNumPartials;
  appendBytes(magic, 4);
  appendBytes(&version, sizeof(version));
  appendBytes(&param_count, sizeof(param_count));
  for (uint32_t i = 0; i < kTotalParams; ++i) {
    float v = d_harmonia_get_parameter(impl_->state, i);
    appendBytes(&v, sizeof(v));
  }
  std::vector<float> partials(kNumPartials, 0.0f);
  d_harmonia_get_partials(impl_->state, partials.data(), kNumPartials);
  appendBytes(&partial_count, sizeof(partial_count));
  appendBytes(partials.data(), partials.size() * sizeof(float));
  return true;
}

bool BuiltinHarmonia::setState(const std::vector<uint8_t>& state) {
  size_t off = 0;
  auto readBytes = [&](void* dst, size_t n) -> bool {
    if (off + n > state.size()) return false;
    std::memcpy(dst, state.data() + off, n);
    off += n;
    return true;
  };
  char magic[4] = {};
  uint32_t version = 0;
  uint32_t param_count = 0;
  if (!readBytes(magic, 4) || std::memcmp(magic, "HRMN", 4) != 0) return false;
  if (!readBytes(&version, sizeof(version)) || version != 1) return false;
  if (!readBytes(&param_count, sizeof(param_count)) ||
      param_count != kTotalParams) {
    return false;
  }
  std::vector<float> vals(param_count);
  if (!readBytes(vals.data(), param_count * sizeof(float))) return false;
  uint32_t partial_count = 0;
  if (!readBytes(&partial_count, sizeof(partial_count)) ||
      partial_count != kNumPartials) {
    return false;
  }
  std::vector<float> partials(partial_count);
  if (!readBytes(partials.data(), partial_count * sizeof(float))) return false;
  d_harmonia_set_partials(impl_->state, partials.data(),
                          static_cast<int>(partial_count));
  for (uint32_t i = 0; i < param_count; ++i) {
    d_harmonia_set_parameter(impl_->state, i, vals[i]);
  }
  return true;
}

namespace {

constexpr double kPi = 3.14159265358979323846;

void fftRadix2(std::vector<double>& re, std::vector<double>& im) {
  const size_t n = re.size();
  for (size_t i = 1, j = 0; i < n; ++i) {
    size_t bit = n >> 1;
    for (; j & bit; bit >>= 1) j ^= bit;
    j ^= bit;
    if (i < j) {
      std::swap(re[i], re[j]);
      std::swap(im[i], im[j]);
    }
  }
  for (size_t len = 2; len <= n; len <<= 1) {
    double ang = -2.0 * kPi / static_cast<double>(len);
    double wlen_re = std::cos(ang);
    double wlen_im = std::sin(ang);
    for (size_t i = 0; i < n; i += len) {
      double w_re = 1.0, w_im = 0.0;
      for (size_t j = 0; j < len / 2; ++j) {
        double u_re = re[i + j];
        double u_im = im[i + j];
        double v_re = re[i + j + len / 2] * w_re - im[i + j + len / 2] * w_im;
        double v_im = re[i + j + len / 2] * w_im + im[i + j + len / 2] * w_re;
        re[i + j] = u_re + v_re;
        im[i + j] = u_im + v_im;
        re[i + j + len / 2] = u_re - v_re;
        im[i + j + len / 2] = u_im - v_im;
        double next_re = w_re * wlen_re - w_im * wlen_im;
        w_im = w_re * wlen_im + w_im * wlen_re;
        w_re = next_re;
      }
    }
  }
}

}  // namespace

bool BuiltinHarmonia::analyzeSampleToPartials(const float* samples,
                                              int num_samples,
                                              double sample_rate,
                                              double fundamental_hz) {
  if (!samples || num_samples < 64 || sample_rate <= 0.0) return false;

  // Choose power-of-two FFT size up to 4096
  size_t fft_n = 64;
  while (fft_n * 2 <= static_cast<size_t>(num_samples) && fft_n < 4096) {
    fft_n *= 2;
  }

  std::vector<double> re(fft_n, 0.0), im(fft_n, 0.0);
  for (size_t i = 0; i < fft_n; ++i) {
    double win = 0.5 - 0.5 * std::cos(2.0 * kPi * static_cast<double>(i) /
                                      static_cast<double>(fft_n - 1));
    re[i] = static_cast<double>(samples[i]) * win;
  }
  fftRadix2(re, im);

  const size_t half = fft_n / 2;
  std::vector<double> mag(half + 1, 0.0);
  for (size_t k = 0; k <= half; ++k) {
    mag[k] = std::sqrt(re[k] * re[k] + im[k] * im[k]);
  }

  const double bin_hz = sample_rate / static_cast<double>(fft_n);
  double f0 = fundamental_hz;
  if (f0 <= 0.0) {
    size_t min_bin =
        std::max<size_t>(1, static_cast<size_t>(std::floor(40.0 / bin_hz)));
    size_t max_bin = std::min<size_t>(
        half - 1, static_cast<size_t>(std::ceil(2000.0 / bin_hz)));
    size_t best_bin = min_bin;
    double best_mag = -1.0;
    for (size_t k = min_bin; k <= max_bin; ++k) {
      if (mag[k] > best_mag) {
        best_mag = mag[k];
        best_bin = k;
      }
    }
    if (best_mag <= 1e-9) return false;
    // Parabolic interpolation around best_bin
    double delta = 0.0;
    if (best_bin > 0 && best_bin < half) {
      double y0 = mag[best_bin - 1];
      double y1 = mag[best_bin];
      double y2 = mag[best_bin + 1];
      double denom = y0 - 2.0 * y1 + y2;
      if (std::fabs(denom) > 1e-12) {
        delta = 0.5 * (y0 - y2) / denom;
        delta = std::clamp(delta, -0.5, 0.5);
      }
    }
    f0 = (static_cast<double>(best_bin) + delta) * bin_hz;
  }

  if (f0 < 15.0) return false;

  float extracted[kNumPartials] = {};
  double max_amp = 0.0;
  for (int p = 0; p < kNumPartials; ++p) {
    double target_hz = f0 * static_cast<double>(p + 1);
    if (target_hz >= sample_rate * 0.48) break;
    double center_bin = target_hz / bin_hz;
    int b0 = std::max(1, static_cast<int>(std::floor(center_bin - 1.5)));
    int b1 = std::min(static_cast<int>(half),
                      static_cast<int>(std::ceil(center_bin + 1.5)));
    double peak = 0.0;
    for (int b = b0; b <= b1; ++b) {
      if (mag[static_cast<size_t>(b)] > peak) {
        peak = mag[static_cast<size_t>(b)];
      }
    }
    extracted[p] = static_cast<float>(peak);
    if (peak > max_amp) max_amp = peak;
  }

  if (max_amp <= 1e-9) return false;
  float inv_max = static_cast<float>(1.0 / max_amp);
  for (int p = 0; p < kNumPartials; ++p) {
    extracted[p] *= inv_max;
  }
  d_harmonia_set_partials(impl_->state, extracted, kNumPartials);
  return true;
}

void BuiltinHarmonia::setPartialAmplitudes(const float* amplitudes, int count) {
  d_harmonia_set_partials(impl_->state, amplitudes, count);
}

std::vector<float> BuiltinHarmonia::getPartialAmplitudes() const {
  std::vector<float> out(kNumPartials, 0.0f);
  d_harmonia_get_partials(impl_->state, out.data(), kNumPartials);
  return out;
}

int BuiltinHarmonia::getProgramCount() const { return 6; }

std::string BuiltinHarmonia::getProgramName(int index) const {
  static const char* kPresetNames[6] = {
      "Sawtooth Organ", "Glass Prism Pad", "Hollow Clarinet",
      "Octave Choir",   "Blurred Strings", "Metallic Shimmer",
  };
  if (index < 0 || index >= 6) return "";
  return kPresetNames[index];
}

int BuiltinHarmonia::getCurrentProgram() const {
  return impl_->current_program;
}

bool BuiltinHarmonia::setProgram(int index) {
  if (index < 0 || index >= 6) return false;
  static const double kPresets[6][kTotalParams] = {
      // 0: Sawtooth Organ
      {0.82, 0.12, 0.50, 0.50, 0.50, 0.20, 0.50, 0.30, 0.0, 0.0, 0.55, 0.01,
       0.20, 0.90, 0.25, 0.45, 0.80, 1.0},
      // 1: Glass Prism Pad
      {0.76, 0.28, 0.45, 0.55, 0.68, 0.45, 0.65, 0.40, 0.20, 0.30, 0.62, 0.10,
       0.35, 0.85, 0.55, 0.80, 0.78, 1.0},
      // 2: Hollow Clarinet
      {0.64, 0.20, 0.55, 0.60, 0.50, 0.85, 0.10, 0.0, 0.05, 0.05, 0.42, 0.03,
       0.25, 0.82, 0.25, 0.35, 0.82, 1.0},
      // 3: Octave Choir
      {0.70, 0.35, 0.40, 0.45, 0.52, 0.75, 0.72, 0.85, 0.18, 0.25, 0.50, 0.08,
       0.30, 0.88, 0.48, 0.75, 0.80, 1.0},
      // 4: Blurred Strings
      {0.68, 0.15, 0.60, 0.40, 0.54, 0.35, 0.55, 0.25, 0.35, 0.45, 0.48, 0.12,
       0.30, 0.90, 0.55, 0.85, 0.80, 1.0},
      // 5: Metallic Shimmer
      {0.88, 0.42, 0.35, 0.65, 0.82, 0.60, 0.80, 0.65, 0.10, 0.35, 0.70, 0.01,
       0.35, 0.65, 0.50, 0.90, 0.78, 1.0},
  };
  impl_->current_program = index;
  for (int i = 0; i < kTotalParams; ++i) {
    setParameterValue(static_cast<uint32_t>(i), kPresets[index][i]);
  }
  return true;
}

}  // namespace hibiki
