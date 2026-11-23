#pragma once

#include <cstddef>
#include <cstdint>

namespace hibiki {

struct GraphBuilder;
struct AudioGraph;
struct AudioGraphRcuManager;
struct ParallelLevelExecutor;

using NodeProcessCallback = void (*)(void* user_data, const double* in_l,
                                     const double* in_r, const double* sc_l,
                                     const double* sc_r, double* out_l,
                                     double* out_r, int block_size);

extern "C" {
GraphBuilder* d_graph_builder_create(int max_block_size);
void d_graph_builder_destroy(GraphBuilder* b);
int d_graph_builder_add_generator(GraphBuilder* b, int track_index,
                                  NodeProcessCallback cb, void* user_data,
                                  int latency_samples);
int d_graph_builder_add_audio_stream(GraphBuilder* b, int track_index,
                                     const float* audio_data, int audio_len,
                                     int num_channels, NodeProcessCallback cb,
                                     void* user_data);
int d_graph_builder_add_plugin(GraphBuilder* b, int track_index,
                               int plugin_index, NodeProcessCallback cb,
                               void* user_data, int latency_samples, float mix,
                               bool bypassed);
int d_graph_builder_add_gain_pan_eq(GraphBuilder* b, int track_index,
                                    float volume, float pan, bool audible,
                                    bool invert_phase, float eq_low,
                                    float eq_mid, float eq_high,
                                    float stereo_sep, double sample_rate,
                                    double* external_eq_state48);
int d_graph_builder_add_sum_bus(GraphBuilder* b, int track_index,
                                float master_gain, bool invert_phase);
int d_graph_builder_add_meter_tap(GraphBuilder* b, int track_index, float* sc_l,
                                  float* sc_r, bool* sc_valid);
void d_graph_builder_set_master(GraphBuilder* b, int node_id);
bool d_graph_builder_add_edge(GraphBuilder* b, int from_node, int to_node,
                              float gain, bool is_sidechain);
AudioGraph* d_graph_builder_compile(GraphBuilder* b);

void d_audio_graph_destroy(AudioGraph* g);
void d_audio_graph_process_sequential(AudioGraph* g, double* out_master_l,
                                      double* out_master_r, int block_size);
int d_audio_graph_get_total_latency(const AudioGraph* g);
int d_audio_graph_get_num_pdc_nodes(const AudioGraph* g);
int d_audio_graph_get_num_levels(const AudioGraph* g);
int d_audio_graph_get_node_arrival_latency(const AudioGraph* g, int node_id);
bool d_audio_graph_get_meter_peaks(const AudioGraph* g, int node_id,
                                   float* out_peak_l, float* out_peak_r);

AudioGraphRcuManager* d_rcu_manager_create();
void d_rcu_manager_destroy(AudioGraphRcuManager* mgr);
void d_rcu_manager_publish(AudioGraphRcuManager* mgr, AudioGraph* new_graph);
AudioGraph* d_rcu_manager_acquire(AudioGraphRcuManager* mgr);
void d_rcu_manager_release(AudioGraphRcuManager* mgr);
int d_rcu_manager_reap(AudioGraphRcuManager* mgr);

ParallelLevelExecutor* d_parallel_executor_create(int num_workers);
void d_parallel_executor_destroy(ParallelLevelExecutor* ex);
void d_parallel_executor_process(ParallelLevelExecutor* ex, AudioGraph* g,
                                 double* out_master_l, double* out_master_r,
                                 int block_size);
}

/// RAII wrapper around the @nogc -betterC D AudioGraphRcuManager.
class AudioGraphRcuHandle {
 public:
  AudioGraphRcuHandle() : mgr_(d_rcu_manager_create()) {}
  ~AudioGraphRcuHandle() { d_rcu_manager_destroy(mgr_); }

  AudioGraphRcuHandle(const AudioGraphRcuHandle&) = delete;
  AudioGraphRcuHandle& operator=(const AudioGraphRcuHandle&) = delete;

  void publish(AudioGraph* new_graph) {
    d_rcu_manager_publish(mgr_, new_graph);
  }
  AudioGraph* acquire() { return d_rcu_manager_acquire(mgr_); }
  void release() { d_rcu_manager_release(mgr_); }
  int reap() { return d_rcu_manager_reap(mgr_); }
  AudioGraphRcuManager* raw() const { return mgr_; }

 private:
  AudioGraphRcuManager* mgr_ = nullptr;
};

/// RAII wrapper around the @nogc -betterC D ParallelLevelExecutor worker pool.
class ParallelLevelExecutorHandle {
 public:
  explicit ParallelLevelExecutorHandle(int num_workers = 4)
      : ex_(d_parallel_executor_create(num_workers)) {}
  ~ParallelLevelExecutorHandle() { d_parallel_executor_destroy(ex_); }

  ParallelLevelExecutorHandle(const ParallelLevelExecutorHandle&) = delete;
  ParallelLevelExecutorHandle& operator=(const ParallelLevelExecutorHandle&) =
      delete;

  void process(AudioGraph* g, double* out_master_l, double* out_master_r,
               int block_size) {
    d_parallel_executor_process(ex_, g, out_master_l, out_master_r, block_size);
  }

  ParallelLevelExecutor* raw() const { return ex_; }

 private:
  ParallelLevelExecutor* ex_ = nullptr;
};

}  // namespace hibiki
