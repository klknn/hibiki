#pragma once

namespace hibiki {

struct LufsMeter;

struct LoudnessSnapshotPod {
  float lufs_m;
  float lufs_s;
  float lufs_i;
  float lufs_max;
  float lra_lu;
  float true_peak_db;
};

extern "C" {
LufsMeter* d_lufs_meter_create(double sample_rate);
void d_lufs_meter_destroy(LufsMeter* m);
void d_lufs_meter_init(LufsMeter* m, double sample_rate);
void d_lufs_meter_reset(LufsMeter* m);
void d_lufs_meter_reset_integrated(LufsMeter* m);
void d_lufs_meter_process_double(LufsMeter* m, const double* in_l,
                                 const double* in_r, int num_samples);
void d_lufs_meter_get_snapshot(const LufsMeter* m,
                               LoudnessSnapshotPod* out_snap);
}

class LufsMeterHandle {
 public:
  explicit LufsMeterHandle(double sample_rate = 48000.0)
      : meter_(d_lufs_meter_create(sample_rate)) {}
  ~LufsMeterHandle() { d_lufs_meter_destroy(meter_); }

  LufsMeterHandle(const LufsMeterHandle&) = delete;
  LufsMeterHandle& operator=(const LufsMeterHandle&) = delete;

  void init(double sample_rate) { d_lufs_meter_init(meter_, sample_rate); }
  void reset() { d_lufs_meter_reset(meter_); }
  void resetIntegrated() { d_lufs_meter_reset_integrated(meter_); }
  void processDouble(const double* in_l, const double* in_r, int num_samples) {
    d_lufs_meter_process_double(meter_, in_l, in_r, num_samples);
  }
  LoudnessSnapshotPod snapshot() const {
    LoudnessSnapshotPod s{-70.0f, -70.0f, -70.0f, -70.0f, 0.0f, -96.0f};
    d_lufs_meter_get_snapshot(meter_, &s);
    return s;
  }

 private:
  LufsMeter* meter_ = nullptr;
};

}  // namespace hibiki
