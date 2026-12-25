load("@rules_cc//cc:defs.bzl", "cc_library", "cc_test")
load("//tools/d_rules:defs.bzl", "d_library", "d_test")

package(default_visibility = ["//visibility:public"])

cc_library(
    name = "status",
    hdrs = ["status.hpp"],
    deps = [
        "@abseil-cpp//absl/status",
        "@abseil-cpp//absl/status:statusor",
    ],
)

d_library(
    name = "math_d",
    srcs = ["math.d"],
    betterc = True,
)

d_library(
    name = "tempo_sequence_d",
    srcs = ["tempo_sequence.d"],
    betterc = True,
)

d_test(
    name = "tempo_sequence_d_test",
    srcs = ["tempo_sequence.d"],
)

cc_library(
    name = "tempo_sequence",
    hdrs = ["tempo_sequence.hpp"],
    deps = [":tempo_sequence_d"],
)

cc_test(
    name = "tempo_sequence_test",
    srcs = ["tempo_sequence_test.cpp"],
    linkstatic = True,
    deps = [
        ":project",
        ":tempo_sequence",
        "//engine/vst3:vst3_host_stub",
        "@googletest//:gtest_main",
    ],
)

d_library(
    name = "time_stretch_d",
    srcs = ["time_stretch.d"],
    betterc = True,
)

d_test(
    name = "time_stretch_d_test",
    srcs = ["time_stretch.d"],
)

cc_library(
    name = "time_stretch",
    hdrs = ["time_stretch.hpp"],
    deps = [":time_stretch_d"],
)

d_library(
    name = "audio_analysis_d",
    srcs = ["audio_analysis.d"],
    betterc = True,
)

d_test(
    name = "audio_analysis_d_test",
    srcs = ["audio_analysis.d"],
)

cc_library(
    name = "audio_analysis",
    hdrs = ["audio_analysis.hpp"],
    deps = [":audio_analysis_d"],
)

d_library(
    name = "loudness_d",
    srcs = ["loudness.d"],
    betterc = True,
)

d_test(
    name = "loudness_d_test",
    srcs = ["loudness.d"],
)

cc_library(
    name = "loudness",
    hdrs = ["loudness.hpp"],
    deps = [":loudness_d"],
)

cc_test(
    name = "time_stretch_test",
    srcs = ["time_stretch_test.cpp"],
    linkstatic = True,
    deps = [
        ":time_stretch",
        "@googletest//:gtest_main",
    ],
)

cc_library(
    name = "math",
    hdrs = ["math.hpp"],
    deps = [":math_d"],
)

cc_library(
    name = "fft",
    srcs = ["fft.cpp"],
    hdrs = ["fft.hpp"],
    copts = ["-fexceptions"],
    deps = [
        "@pocketfft",
    ],
)

d_library(
    name = "biquad_filter_d",
    srcs = ["biquad_filter.d"],
    betterc = True,
    deps = [":math_d"],
)

cc_library(
    name = "biquad_filter",
    hdrs = ["biquad_filter.hpp"],
    deps = [":biquad_filter_d"],
)

d_library(
    name = "modulator_d",
    srcs = ["modulator.d"],
    betterc = True,
    deps = [":math_d"],
)

d_library(
    name = "param_smoother_d",
    srcs = ["param_smoother.d"],
    betterc = True,
    deps = [":math_d"],
)

d_test(
    name = "param_smoother_d_test",
    srcs = ["param_smoother.d"],
    deps = [":math_d"],
)

cc_library(
    name = "param_smoother",
    hdrs = ["param_smoother.hpp"],
    deps = [":param_smoother_d"],
)

d_library(
    name = "resample_d",
    srcs = ["resample.d"],
    betterc = True,
    deps = [":math_d"],
)

cc_library(
    name = "resample",
    srcs = ["resample.cpp"],
    hdrs = ["resample.hpp"],
    deps = [":resample_d"],
)

d_library(
    name = "audio_file_d",
    srcs = ["audio_file.d"],
    betterc = True,
    deps = [":math_d"],
)

cc_library(
    name = "audio_file",
    srcs = ["audio_file.cpp"],
    hdrs = ["audio_file.hpp"],
    includes = ["."],
    deps = [
        ":audio_file_d",
        ":resample",
        ":status",
        "@abseil-cpp//absl/log",
        "@abseil-cpp//absl/log:absl_log",
        "@abseil-cpp//absl/strings",
    ],
)

d_library(
    name = "history_d",
    srcs = ["history.d"],
    deps = [
        "//dproto",
        "//pb:core_d_proto",
        "//pb:history_d_proto",
    ],
)

cc_library(
    name = "history",
    srcs = ["history.cpp"],
    hdrs = ["history.hpp"],
    deps = [
        "//pb:core_cc_proto",
        "//pb:history_cc_proto",
    ],
)

d_library(
    name = "midi_d",
    srcs = ["midi.d"],
)

cc_library(
    name = "midi",
    srcs = ["midi.cpp"],
    hdrs = ["midi.hpp"],
    deps = [":midi_d"],
)

d_library(
    name = "project_d",
    srcs = ["project.d"],
    deps = [
        ":midi_d",
        "//dproto",
        "//pb:core_d_proto",
    ],
)

d_test(
    name = "core_d_test",
    srcs = ["core_d_test.d"],
    deps = [
        ":audio_file_d",
        ":biquad_filter_d",
        ":history_d",
        ":math_d",
        ":midi_d",
        ":modulator_d",
        ":project_d",
        ":resample_d",
        "//engine/instruments:adsr_d",
        "//engine/instruments:multi_point_envelope_d",
    ],
)

cc_library(
    name = "clip",
    srcs = ["clip.cpp"],
    hdrs = ["clip.hpp"],
    deps = [
        ":audio_analysis",
        ":audio_file",
        ":midi",
        "//pb:core_cc_proto",
    ],
)

cc_library(
    name = "track",
    srcs = ["track.cpp"],
    hdrs = [
        "modulator.hpp",
        "track.hpp",
    ],
    copts = ["-fexceptions"],
    deps = [
        ":audio_file",
        ":clip",
        ":modulator_d",
        ":param_smoother",
        ":status",
        ":time_stretch",
        "//engine:builtin_registry",
        "//engine/audio:sound",
        "//engine/ipc",
        "//engine/midi_fx",
        "//engine/plugin:plugin_proxy",
        "//engine/vst3:vst3_host",
        "//pb:commands_cc_proto",
        "@abseil-cpp//absl/log",
        "@abseil-cpp//absl/log:absl_log",
    ],
)

cc_library(
    name = "project",
    srcs = ["project.cpp"],
    hdrs = ["project.hpp"],
    deps = [
        ":audio_file",
        ":loudness",
        ":status",
        ":tempo_sequence",
        ":track",
        "//engine:playback_mixer_d",
        "//engine/ipc",
        "//engine/plugin:iplugin",
        "//pb:core_cc_proto",
        "//pb:notifications_cc_proto",
        "@abseil-cpp//absl/log",
        "@abseil-cpp//absl/log:absl_log",
        "@abseil-cpp//absl/strings",
    ],
)

cc_library(
    name = "freeze",
    srcs = ["freeze.cpp"],
    hdrs = ["freeze.hpp"],
    deps = [
        ":audio_file",
        ":project",
        ":status",
        ":track",
        "@abseil-cpp//absl/log",
        "@abseil-cpp//absl/status",
        "@abseil-cpp//absl/status:statusor",
        "@abseil-cpp//absl/strings",
    ],
)

cc_test(
    name = "freeze_test",
    size = "small",
    srcs = ["freeze_test.cpp"],
    linkstatic = True,
    deps = [
        ":audio_file",
        ":clip",
        ":freeze",
        ":midi",
        ":project",
        ":track",
        "//engine/plugin:iplugin",
        "//engine/vst3:vst3_host_stub",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "audio_file_test",
    srcs = ["audio_file_test.cpp"],
    data = ["//testdata"],
    linkstatic = True,
    deps = [
        ":audio_file",
        "//engine:test_utils",
        "@abseil-cpp//absl/status:status_matchers",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "resample_test",
    srcs = ["resample_test.cpp"],
    linkstatic = True,
    deps = [
        ":resample",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "clip_test",
    srcs = ["clip_test.cpp"],
    data = ["//testdata"],
    linkstatic = True,
    deps = [
        ":clip",
        "//engine:test_utils",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "history_test",
    srcs = ["history_test.cpp"],
    deps = [
        ":history",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "midi_test",
    srcs = ["midi_test.cpp"],
    data = ["//testdata"],
    deps = [
        ":midi",
        "//engine:test_utils",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "project_test",
    size = "small",
    srcs = ["project_test.cpp"],
    data = ["//testdata"],
    linkstatic = True,
    deps = [
        ":audio_file",
        ":history",
        ":project",
        "//engine:builtin_registry",
        "//engine:test_utils",
        "//engine:test_utils_state",
        "//engine/instruments:builtin_3xosc",
        "//engine/plugin:mock_plugin",
        "//engine/vst3:vst3_host_stub",
        "@abseil-cpp//absl/log",
        "@abseil-cpp//absl/status:status_matchers",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "track_test",
    srcs = ["track_test.cpp"],
    data = ["//testdata"],
    linkstatic = True,
    deps = [
        ":track",
        "//engine:test_utils",
        "//engine/vst3:vst3_host_stub",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "timeline_playback_test",
    size = "small",
    srcs = ["timeline_playback_test.cc"],
    linkstatic = True,
    deps = [
        ":track",
        "//engine/commands",
        "//engine/ipc",
        "//engine/vst3:vst3_host_stub",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "integration_test",
    size = "medium",
    srcs = ["integration_test.cc"],
    data = ["//testdata"],
    linkstatic = True,
    deps = [
        ":clip",
        ":midi",
        ":track",
        "//engine:test_utils",
        "//engine/commands",
        "//engine/ipc",
        "//engine/vst3:vst3_host",
        "//engine/vst3:vst3_host_stub",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "fft_test",
    srcs = ["fft_test.cpp"],
    copts = ["-fexceptions"],
    linkstatic = True,
    deps = [
        ":fft",
        "@googletest//:gtest_main",
    ],
)

cc_library(
    name = "audio_editor",
    srcs = ["audio_editor.cpp"],
    hdrs = ["audio_editor.hpp"],
    copts = ["-fexceptions"],
    visibility = ["//visibility:public"],
    deps = [
        ":audio_file",
        "//engine/audio:sound",
        "@abseil-cpp//absl/status",
        "@pocketfft",
    ],
)

cc_test(
    name = "builtin_dsp_stress_test",
    size = "medium",
    srcs = ["builtin_dsp_stress_test.cpp"],
    linkstatic = True,
    deps = [
        ":track",
        "//engine/plugin:iplugin",
        "//engine/vst3:vst3_host_stub",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "audio_editor_test",
    srcs = ["audio_editor_test.cpp"],
    copts = ["-fexceptions"],
    data = ["//testdata"],
    linkstatic = True,
    deps = [
        ":audio_editor",
        "//engine:test_utils",
        "@abseil-cpp//absl/status:status_matchers",
        "@googletest//:gtest_main",
    ],
)
