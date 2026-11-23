load("@rules_cc//cc:defs.bzl", "cc_library", "cc_test")
load("//tools/d_rules:defs.bzl", "d_library", "d_test")

package(default_visibility = ["//visibility:public"])

d_library(
    name = "ring_buffer_d",
    srcs = ["ring_buffer.d"],
    betterc = True,
)

d_test(
    name = "ring_buffer_d_test",
    srcs = ["ring_buffer.d"],
)

d_library(
    name = "disk_streamer_d",
    srcs = ["disk_streamer.d"],
    betterc = True,
    deps = [
        ":ring_buffer_d",
        "//engine/core:audio_file_d",
    ],
)

d_test(
    name = "disk_streamer_d_test",
    srcs = ["disk_streamer.d"],
    deps = [
        ":ring_buffer_d",
        "//engine/core:audio_file_d",
    ],
)

cc_library(
    name = "disk_streamer",
    hdrs = ["disk_streamer.hpp"],
    deps = [":disk_streamer_d"],
)

cc_test(
    name = "disk_streamer_test",
    size = "small",
    srcs = ["disk_streamer_test.cpp"],
    linkstatic = True,
    deps = [
        ":disk_streamer",
        "@googletest//:gtest_main",
    ],
)

d_library(
    name = "graph_d",
    srcs = ["graph.d"],
    betterc = True,
    deps = [
        "//engine:playback_mixer_d",
        "//engine/core:math_d",
        "//engine/core:modulator_d",
        "//engine/core:param_smoother_d",
    ],
)

d_test(
    name = "graph_d_test",
    srcs = ["graph.d"],
    deps = [
        "//engine:playback_mixer_d",
        "//engine/core:math_d",
        "//engine/core:modulator_d",
        "//engine/core:param_smoother_d",
    ],
)

d_test(
    name = "rt_safety_betterc_test",
    srcs = [
        "disk_streamer.d",
        "graph.d",
        "ring_buffer.d",
    ],
    betterc = True,
    deps = [
        "//engine:playback_mixer_d",
        "//engine/core:audio_file_d",
        "//engine/core:math_d",
        "//engine/core:modulator_d",
        "//engine/core:param_smoother_d",
    ],
)

cc_library(
    name = "sound",
    srcs = select({
        "@platforms//os:windows": [
            "midi_input_winmm.cpp",
            "sound_win32.cpp",
        ],
        "@platforms//os:macos": [
            "midi_input_coremidi.cpp",
            "sound_coreaudio.cpp",
        ],
        "@platforms//os:android": [
            "midi_input_android.cpp",
            "sound_aaudio.cpp",
        ],
        "//conditions:default": [
            "midi_input_alsa.cpp",
            "sound_alsa.cpp",
        ],
    }),
    hdrs = [
        "graph.hpp",
        "midi_input.hpp",
        "ring_buffer.hpp",
        "sound.hpp",
    ],
    linkopts = select({
        "@platforms//os:windows": [
            "-DEFAULTLIB:ole32",
            "-DEFAULTLIB:winmm",
        ],
        "@platforms//os:macos": [
            "-framework CoreAudio",
            "-framework AudioUnit",
            "-framework AudioToolbox",
            "-framework CoreMIDI",
        ],
        "@platforms//os:android": [
            "-laaudio",
            "-landroid",
            "-llog",
        ],
        "//conditions:default": ["-lasound"],
    }),
    deps = [
        ":graph_d",
        ":ring_buffer_d",
        "//engine/plugin:iplugin",
        "@abseil-cpp//absl/log",
        "@abseil-cpp//absl/log:absl_log",
        "@abseil-cpp//absl/status",
        "@abseil-cpp//absl/strings",
    ],
)
