load("@rules_cc//cc:defs.bzl", "cc_library", "cc_test")
load("//tools/d_rules:defs.bzl", "d_library", "d_test")

package(default_visibility = ["//visibility:public"])

d_library(
    name = "adsr_d",
    srcs = ["adsr.d"],
    betterc = True,
    deps = ["//engine/core:math_d"],
)

cc_library(
    name = "adsr",
    hdrs = ["adsr.hpp"],
    deps = [":adsr_d"],
)

d_library(
    name = "multi_point_envelope_d",
    srcs = ["multi_point_envelope.d"],
    betterc = True,
    deps = ["//engine/core:math_d"],
)

cc_library(
    name = "multi_point_envelope",
    srcs = ["multi_point_envelope.cpp"],
    hdrs = ["multi_point_envelope.hpp"],
    deps = [":multi_point_envelope_d"],
)

d_library(
    name = "builtin_3xosc_d",
    srcs = ["builtin_3xosc.d"],
    betterc = True,
    deps = [
        ":adsr_d",
        "//engine/core:biquad_filter_d",
        "//engine/core:math_d",
        "//engine/core:param_smoother_d",
    ],
)

cc_library(
    name = "builtin_3xosc",
    srcs = ["builtin_3xosc.cpp"],
    hdrs = ["builtin_3xosc.hpp"],
    deps = [
        ":builtin_3xosc_d",
        "//engine/plugin:iplugin",
    ],
)

d_library(
    name = "builtin_acid_bass_d",
    srcs = ["builtin_acid_bass.d"],
    betterc = True,
    deps = ["//engine/core:math_d"],
)

cc_library(
    name = "builtin_acid_bass",
    srcs = ["builtin_acid_bass.cpp"],
    hdrs = ["builtin_acid_bass.hpp"],
    deps = [
        ":builtin_acid_bass_d",
        "//engine/core:math",
        "//engine/plugin:iplugin",
    ],
)

d_library(
    name = "builtin_dr8_kick_d",
    srcs = ["builtin_dr8_kick.d"],
    betterc = True,
    deps = ["//engine/core:math_d"],
)

cc_library(
    name = "builtin_dr8_kick",
    srcs = ["builtin_dr8_kick.cpp"],
    hdrs = ["builtin_dr8_kick.hpp"],
    deps = [
        ":builtin_dr8_kick_d",
        "//engine/core:math",
        "//engine/plugin:iplugin",
    ],
)

d_library(
    name = "builtin_dr8_snare_d",
    srcs = ["builtin_dr8_snare.d"],
    betterc = True,
    deps = ["//engine/core:math_d"],
)

cc_library(
    name = "builtin_dr8_snare",
    srcs = ["builtin_dr8_snare.cpp"],
    hdrs = ["builtin_dr8_snare.hpp"],
    deps = [
        ":builtin_dr8_snare_d",
        "//engine/core:math",
        "//engine/plugin:iplugin",
    ],
)

d_library(
    name = "builtin_dr8_hat_d",
    srcs = ["builtin_dr8_hat.d"],
    betterc = True,
    deps = [
        "//engine/core:biquad_filter_d",
        "//engine/core:math_d",
    ],
)

cc_library(
    name = "builtin_dr8_hat",
    srcs = ["builtin_dr8_hat.cpp"],
    hdrs = ["builtin_dr8_hat.hpp"],
    deps = [
        ":builtin_dr8_hat_d",
        "//engine/plugin:iplugin",
    ],
)

d_library(
    name = "builtin_dr8_tom_d",
    srcs = ["builtin_dr8_tom.d"],
    betterc = True,
    deps = [
        "//engine/core:biquad_filter_d",
        "//engine/core:math_d",
    ],
)

cc_library(
    name = "builtin_dr8_tom",
    srcs = ["builtin_dr8_tom.cpp"],
    hdrs = ["builtin_dr8_tom.hpp"],
    deps = [
        ":builtin_dr8_tom_d",
        "//engine/plugin:iplugin",
    ],
)

d_library(
    name = "builtin_dr8_clap_d",
    srcs = ["builtin_dr8_clap.d"],
    betterc = True,
    deps = [
        "//engine/core:biquad_filter_d",
        "//engine/core:math_d",
    ],
)

cc_library(
    name = "builtin_dr8_clap",
    srcs = ["builtin_dr8_clap.cpp"],
    hdrs = ["builtin_dr8_clap.hpp"],
    deps = [
        ":builtin_dr8_clap_d",
        "//engine/plugin:iplugin",
    ],
)

d_library(
    name = "builtin_dr8_cowbell_d",
    srcs = ["builtin_dr8_cowbell.d"],
    betterc = True,
    deps = [
        "//engine/core:biquad_filter_d",
        "//engine/core:math_d",
    ],
)

cc_library(
    name = "builtin_dr8_cowbell",
    srcs = ["builtin_dr8_cowbell.cpp"],
    hdrs = ["builtin_dr8_cowbell.hpp"],
    deps = [
        ":builtin_dr8_cowbell_d",
        "//engine/plugin:iplugin",
    ],
)

d_library(
    name = "builtin_dr8_crash_d",
    srcs = ["builtin_dr8_crash.d"],
    betterc = True,
    deps = [
        "//engine/core:biquad_filter_d",
        "//engine/core:math_d",
    ],
)

cc_library(
    name = "builtin_dr8_crash",
    srcs = ["builtin_dr8_crash.cpp"],
    hdrs = ["builtin_dr8_crash.hpp"],
    deps = [
        ":builtin_dr8_crash_d",
        "//engine/plugin:iplugin",
    ],
)

d_library(
    name = "builtin_dr8_rim_d",
    srcs = ["builtin_dr8_rim.d"],
    betterc = True,
    deps = [
        "//engine/core:biquad_filter_d",
        "//engine/core:math_d",
    ],
)

cc_library(
    name = "builtin_dr8_rim",
    srcs = ["builtin_dr8_rim.cpp"],
    hdrs = ["builtin_dr8_rim.hpp"],
    deps = [
        ":builtin_dr8_rim_d",
        "//engine/plugin:iplugin",
    ],
)

d_library(
    name = "builtin_dr8_conga_d",
    srcs = ["builtin_dr8_conga.d"],
    betterc = True,
    deps = [
        "//engine/core:biquad_filter_d",
        "//engine/core:math_d",
    ],
)

cc_library(
    name = "builtin_dr8_conga",
    srcs = ["builtin_dr8_conga.cpp"],
    hdrs = ["builtin_dr8_conga.hpp"],
    deps = [
        ":builtin_dr8_conga_d",
        "//engine/plugin:iplugin",
    ],
)

cc_library(
    name = "builtin_organ",
    srcs = ["builtin_organ.cpp"],
    hdrs = ["builtin_organ.hpp"],
    deps = [
        "//engine/core:math",
        "//engine/plugin:iplugin",
    ],
)

cc_library(
    name = "builtin_epiano",
    srcs = ["builtin_epiano.cpp"],
    hdrs = [
        "builtin_epiano.hpp",
        "builtin_epiano_data.h",
    ],
    deps = [
        "//engine/core:math",
        "//engine/plugin:iplugin",
    ],
)

cc_library(
    name = "builtin_sampler",
    srcs = ["builtin_sampler.cpp"],
    hdrs = ["builtin_sampler.hpp"],
    deps = [
        ":adsr",
        "//engine/core:audio_file",
        "//engine/core:biquad_filter",
        "//engine/plugin:iplugin",
    ],
)

cc_library(
    name = "builtin_film",
    srcs = ["builtin_film.cpp"],
    hdrs = ["builtin_film.hpp"],
    deps = [
        ":adsr",
        ":multi_point_envelope",
        "//engine/core:biquad_filter",
        "//engine/plugin:iplugin",
        "@abseil-cpp//absl/base",
    ],
)

d_library(
    name = "builtin_sylph_d",
    srcs = ["builtin_sylph.d"],
    betterc = True,
    deps = [
        ":adsr_d",
        "//engine/core:math_d",
    ],
)

cc_library(
    name = "builtin_sylph",
    srcs = ["builtin_sylph.cpp"],
    hdrs = ["builtin_sylph.hpp"],
    deps = [
        ":builtin_sylph_d",
        "//engine/plugin:iplugin",
    ],
)

d_library(
    name = "builtin_prism_wt_d",
    srcs = ["builtin_prism_wt.d"],
    betterc = True,
    deps = [
        ":adsr_d",
        "//engine/core:math_d",
    ],
)

cc_library(
    name = "builtin_prism_wt",
    srcs = ["builtin_prism_wt.cpp"],
    hdrs = ["builtin_prism_wt.hpp"],
    deps = [
        ":builtin_prism_wt_d",
        "//engine/core:audio_file",
        "//engine/plugin:iplugin",
    ],
)

d_library(
    name = "builtin_nebula_d",
    srcs = ["builtin_nebula.d"],
    betterc = True,
    deps = [
        ":adsr_d",
        "//engine/core:math_d",
    ],
)

cc_library(
    name = "builtin_nebula",
    srcs = ["builtin_nebula.cpp"],
    hdrs = ["builtin_nebula.hpp"],
    deps = [
        ":builtin_nebula_d",
        "//engine/core:audio_file",
        "//engine/plugin:iplugin",
    ],
)

d_library(
    name = "builtin_kizami_d",
    srcs = ["builtin_kizami.d"],
    betterc = True,
    deps = [
        ":adsr_d",
        "//engine/core:math_d",
        "//engine/core:time_stretch_d",
    ],
)

cc_library(
    name = "builtin_kizami",
    srcs = ["builtin_kizami.cpp"],
    hdrs = ["builtin_kizami.hpp"],
    deps = [
        ":builtin_kizami_d",
        "//engine/core:audio_file",
        "//engine/core:time_stretch",
        "//engine/plugin:iplugin",
    ],
)

d_library(
    name = "builtin_resona_d",
    srcs = ["builtin_resona.d"],
    betterc = True,
    deps = ["//engine/core:math_d"],
)

cc_library(
    name = "builtin_resona",
    srcs = ["builtin_resona.cpp"],
    hdrs = ["builtin_resona.hpp"],
    deps = [
        ":builtin_resona_d",
        "//engine/plugin:iplugin",
    ],
)

d_library(
    name = "builtin_harmonia_d",
    srcs = ["builtin_harmonia.d"],
    betterc = True,
    deps = [
        ":adsr_d",
        "//engine/core:math_d",
    ],
)

cc_library(
    name = "builtin_harmonia",
    srcs = ["builtin_harmonia.cpp"],
    hdrs = ["builtin_harmonia.hpp"],
    deps = [
        ":builtin_harmonia_d",
        "//engine/plugin:iplugin",
    ],
)

cc_library(
    name = "registry",
    srcs = ["registry.cpp"],
    hdrs = ["registry.hpp"],
    deps = [
        ":builtin_3xosc",
        ":builtin_acid_bass",
        ":builtin_dr8_clap",
        ":builtin_dr8_conga",
        ":builtin_dr8_cowbell",
        ":builtin_dr8_crash",
        ":builtin_dr8_hat",
        ":builtin_dr8_kick",
        ":builtin_dr8_rim",
        ":builtin_dr8_snare",
        ":builtin_dr8_tom",
        ":builtin_epiano",
        ":builtin_film",
        ":builtin_harmonia",
        ":builtin_kizami",
        ":builtin_nebula",
        ":builtin_organ",
        ":builtin_prism_wt",
        ":builtin_resona",
        ":builtin_sampler",
        ":builtin_sylph",
        "//engine/plugin:iplugin",
    ],
)

cc_library(
    name = "builtin_drum_machine",
    srcs = ["builtin_drum_machine.cpp"],
    hdrs = ["builtin_drum_machine.hpp"],
    deps = [
        ":builtin_sampler",
        ":registry",
        "//engine/effects:registry",
        "//engine/ipc",
        "//engine/plugin:iplugin",
        "//engine/plugin:plugin_proxy",
        "//engine/vst3:vst3_host",
        "//pb:commands_cc_proto",
        "//pb:core_cc_proto",
        "//pb:notifications_cc_proto",
    ],
)

cc_library(
    name = "instruments",
    deps = [
        ":builtin_3xosc",
        ":builtin_acid_bass",
        ":builtin_dr8_clap",
        ":builtin_dr8_conga",
        ":builtin_dr8_cowbell",
        ":builtin_dr8_crash",
        ":builtin_dr8_hat",
        ":builtin_dr8_kick",
        ":builtin_dr8_rim",
        ":builtin_dr8_snare",
        ":builtin_dr8_tom",
        ":builtin_drum_machine",
        ":builtin_epiano",
        ":builtin_film",
        ":builtin_harmonia",
        ":builtin_kizami",
        ":builtin_nebula",
        ":builtin_organ",
        ":builtin_prism_wt",
        ":builtin_resona",
        ":builtin_sampler",
        ":builtin_sylph",
    ],
)

cc_test(
    name = "builtin_3xosc_test",
    srcs = ["builtin_3xosc_test.cpp"],
    linkstatic = True,
    deps = [
        ":builtin_3xosc",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "builtin_sampler_test",
    srcs = ["builtin_sampler_test.cpp"],
    data = ["//testdata"],
    linkstatic = True,
    deps = [
        ":builtin_sampler",
        "//engine:test_utils",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "builtin_film_test",
    srcs = ["builtin_film_test.cpp"],
    data = ["//testdata"],
    linkstatic = True,
    deps = [
        ":builtin_film",
        "//engine:test_utils",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "multi_point_envelope_test",
    srcs = ["multi_point_envelope_test.cpp"],
    linkstatic = True,
    deps = [
        ":multi_point_envelope",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "builtin_drum_machine_test",
    srcs = ["builtin_drum_machine_test.cpp"],
    data = ["//testdata"],
    linkstatic = True,
    deps = [
        ":builtin_drum_machine",
        "//engine:test_utils",
        "//engine:test_utils_state",
        "//engine/vst3:vst3_host_stub",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "builtin_acid_bass_test",
    srcs = ["builtin_acid_bass_test.cpp"],
    linkstatic = True,
    deps = [
        ":builtin_acid_bass",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "builtin_organ_test",
    srcs = ["builtin_organ_test.cpp"],
    linkstatic = True,
    deps = [
        ":builtin_organ",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "builtin_dr8_kick_test",
    srcs = ["builtin_dr8_kick_test.cpp"],
    linkstatic = True,
    deps = [
        ":builtin_dr8_kick",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "builtin_dr8_snare_test",
    srcs = ["builtin_dr8_snare_test.cpp"],
    linkstatic = True,
    deps = [
        ":builtin_dr8_snare",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "builtin_dr8_hat_test",
    srcs = ["builtin_dr8_hat_test.cpp"],
    linkstatic = True,
    deps = [
        ":builtin_dr8_hat",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "builtin_dr8_tom_test",
    srcs = ["builtin_dr8_tom_test.cpp"],
    linkstatic = True,
    deps = [
        ":builtin_dr8_tom",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "builtin_dr8_clap_test",
    srcs = ["builtin_dr8_clap_test.cpp"],
    linkstatic = True,
    deps = [
        ":builtin_dr8_clap",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "builtin_dr8_cowbell_test",
    srcs = ["builtin_dr8_cowbell_test.cpp"],
    linkstatic = True,
    deps = [
        ":builtin_dr8_cowbell",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "builtin_dr8_crash_test",
    srcs = ["builtin_dr8_crash_test.cpp"],
    linkstatic = True,
    deps = [
        ":builtin_dr8_crash",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "builtin_dr8_rim_test",
    srcs = ["builtin_dr8_rim_test.cpp"],
    linkstatic = True,
    deps = [
        ":builtin_dr8_rim",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "builtin_dr8_conga_test",
    srcs = ["builtin_dr8_conga_test.cpp"],
    linkstatic = True,
    deps = [
        ":builtin_dr8_conga",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "builtin_epiano_test",
    srcs = ["builtin_epiano_test.cpp"],
    linkstatic = True,
    deps = [
        ":builtin_epiano",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "builtin_sylph_test",
    srcs = ["builtin_sylph_test.cpp"],
    linkstatic = True,
    deps = [
        ":builtin_sylph",
        ":registry",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "builtin_prism_wt_test",
    srcs = ["builtin_prism_wt_test.cpp"],
    linkstatic = True,
    deps = [
        ":builtin_prism_wt",
        ":registry",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "builtin_nebula_test",
    srcs = ["builtin_nebula_test.cpp"],
    linkstatic = True,
    deps = [
        ":builtin_nebula",
        ":registry",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "builtin_kizami_test",
    srcs = ["builtin_kizami_test.cpp"],
    linkstatic = True,
    deps = [
        ":builtin_kizami",
        ":registry",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "builtin_resona_test",
    srcs = ["builtin_resona_test.cpp"],
    linkstatic = True,
    deps = [
        ":builtin_resona",
        ":registry",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "builtin_harmonia_test",
    srcs = ["builtin_harmonia_test.cpp"],
    linkstatic = True,
    deps = [
        ":builtin_harmonia",
        ":registry",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "factory_presets_test",
    srcs = ["factory_presets_test.cpp"],
    linkstatic = True,
    deps = [
        ":builtin_film",
        ":builtin_harmonia",
        ":builtin_nebula",
        ":builtin_prism_wt",
        ":builtin_resona",
        ":builtin_sylph",
        "@googletest//:gtest_main",
    ],
)

d_test(
    name = "instruments_d_test",
    srcs = ["instruments_d_test.d"],
    deps = [
        ":builtin_3xosc_d",
        ":builtin_acid_bass_d",
        ":builtin_dr8_clap_d",
        ":builtin_dr8_conga_d",
        ":builtin_dr8_cowbell_d",
        ":builtin_dr8_crash_d",
        ":builtin_dr8_hat_d",
        ":builtin_dr8_kick_d",
        ":builtin_dr8_rim_d",
        ":builtin_dr8_snare_d",
        ":builtin_dr8_tom_d",
        ":builtin_harmonia_d",
        ":builtin_kizami_d",
        ":builtin_nebula_d",
        ":builtin_prism_wt_d",
        ":builtin_resona_d",
        ":builtin_sylph_d",
    ],
)
