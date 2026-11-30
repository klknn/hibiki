load("@rules_cc//cc:defs.bzl", "cc_library", "cc_test")
load("//tools/d_rules:defs.bzl", "d_library", "d_test")

package(default_visibility = ["//visibility:public"])

d_library(
    name = "builtin_aetherverb_d",
    srcs = ["builtin_aetherverb.d"],
    betterc = True,
    deps = ["//engine/core:math_d"],
)

cc_library(
    name = "builtin_aetherverb",
    srcs = ["builtin_aetherverb.cpp"],
    hdrs = ["builtin_aetherverb.hpp"],
    deps = [
        ":builtin_aetherverb_d",
        "//engine/plugin:iplugin",
    ],
)

d_library(
    name = "builtin_aux_d",
    srcs = ["builtin_aux.d"],
    betterc = True,
    deps = ["//engine/core:math_d"],
)

cc_library(
    name = "builtin_aux",
    srcs = ["builtin_aux.cpp"],
    hdrs = ["builtin_aux.hpp"],
    deps = [
        ":builtin_aux_d",
        "//engine/plugin:iplugin",
    ],
)

d_library(
    name = "builtin_compressor_d",
    srcs = ["builtin_compressor.d"],
    betterc = True,
)

cc_library(
    name = "builtin_compressor",
    srcs = ["builtin_compressor.cpp"],
    hdrs = ["builtin_compressor.hpp"],
    deps = [
        ":builtin_compressor_d",
        "//engine/plugin:iplugin",
    ],
)

d_library(
    name = "builtin_delay_d",
    srcs = ["builtin_delay.d"],
    betterc = True,
    deps = ["//engine/core:math_d"],
)

cc_library(
    name = "builtin_delay",
    srcs = ["builtin_delay.cpp"],
    hdrs = ["builtin_delay.hpp"],
    deps = [
        ":builtin_delay_d",
        "//engine/core:math",
        "//engine/plugin:iplugin",
    ],
)

d_library(
    name = "builtin_driftshift_d",
    srcs = ["builtin_driftshift.d"],
    betterc = True,
    deps = ["//engine/core:math_d"],
)

cc_library(
    name = "builtin_driftshift",
    srcs = ["builtin_driftshift.cpp"],
    hdrs = ["builtin_driftshift.hpp"],
    deps = [
        ":builtin_driftshift_d",
        "//engine/plugin:iplugin",
    ],
)

d_library(
    name = "builtin_eq_d",
    srcs = ["builtin_eq.d"],
    betterc = True,
    deps = [
        "//engine/core:biquad_filter_d",
        "//engine/core:math_d",
        "//engine/core:param_smoother_d",
    ],
)

cc_library(
    name = "builtin_eq",
    srcs = ["builtin_eq.cpp"],
    hdrs = ["builtin_eq.hpp"],
    deps = [
        ":builtin_eq_d",
        "//engine/core:fft",
        "//engine/plugin:iplugin",
    ],
)

d_library(
    name = "builtin_hott_d",
    srcs = ["builtin_hott.d"],
    betterc = True,
    deps = [
        ":builtin_compressor_d",
        "//engine/core:biquad_filter_d",
        "//engine/core:math_d",
    ],
)

cc_library(
    name = "builtin_hott",
    srcs = ["builtin_hott.cpp"],
    hdrs = ["builtin_hott.hpp"],
    deps = [
        ":builtin_hott_d",
        "//engine/plugin:iplugin",
    ],
)

d_library(
    name = "builtin_kasset_d",
    srcs = ["builtin_kasset.d"],
    betterc = True,
    deps = [
        "//engine/core:biquad_filter_d",
        "//engine/core:math_d",
    ],
)

cc_library(
    name = "builtin_kasset",
    srcs = ["builtin_kasset.cpp"],
    hdrs = ["builtin_kasset.hpp"],
    deps = [
        ":builtin_kasset_d",
        "//engine/plugin:iplugin",
    ],
)

d_library(
    name = "builtin_limiter_d",
    srcs = ["builtin_limiter.d"],
    betterc = True,
)

cc_library(
    name = "builtin_limiter",
    srcs = ["builtin_limiter.cpp"],
    hdrs = ["builtin_limiter.hpp"],
    deps = [
        ":builtin_limiter_d",
        "//engine/plugin:iplugin",
    ],
)

d_library(
    name = "builtin_bitcrusher_d",
    srcs = ["builtin_bitcrusher.d"],
    betterc = True,
)

cc_library(
    name = "builtin_bitcrusher",
    srcs = ["builtin_bitcrusher.cpp"],
    hdrs = ["builtin_bitcrusher.hpp"],
    deps = [
        ":builtin_bitcrusher_d",
        "//engine/plugin:iplugin",
    ],
)

d_library(
    name = "builtin_chorus_d",
    srcs = ["builtin_chorus.d"],
    betterc = True,
    deps = ["//engine/core:math_d"],
)

cc_library(
    name = "builtin_chorus",
    srcs = ["builtin_chorus.cpp"],
    hdrs = ["builtin_chorus.hpp"],
    deps = [
        ":builtin_chorus_d",
        "//engine/core:math",
        "//engine/plugin:iplugin",
    ],
)

d_library(
    name = "builtin_stereo_width_d",
    srcs = ["builtin_stereo_width.d"],
    betterc = True,
    deps = ["//engine/core:math_d"],
)

cc_library(
    name = "builtin_stereo_width",
    srcs = ["builtin_stereo_width.cpp"],
    hdrs = ["builtin_stereo_width.hpp"],
    deps = [
        ":builtin_stereo_width_d",
        "//engine/core:math",
        "//engine/plugin:iplugin",
    ],
)

d_library(
    name = "builtin_reverb_d",
    srcs = ["builtin_reverb.d"],
    betterc = True,
    deps = ["//engine/core:math_d"],
)

cc_library(
    name = "builtin_reverb",
    srcs = ["builtin_reverb.cpp"],
    hdrs = ["builtin_reverb.hpp"],
    deps = [
        ":builtin_reverb_d",
        "//engine/plugin:iplugin",
    ],
)

d_library(
    name = "builtin_envelope_shaper_d",
    srcs = ["builtin_envelope_shaper.d"],
    betterc = True,
    deps = ["//engine/core:math_d"],
)

cc_library(
    name = "builtin_envelope_shaper",
    srcs = ["builtin_envelope_shaper.cpp"],
    hdrs = ["builtin_envelope_shaper.hpp"],
    deps = [
        ":builtin_envelope_shaper_d",
        "//engine/plugin:iplugin",
    ],
)

d_library(
    name = "builtin_phaser_d",
    srcs = ["builtin_phaser.d"],
    betterc = True,
    deps = ["//engine/core:math_d"],
)

cc_library(
    name = "builtin_phaser",
    srcs = ["builtin_phaser.cpp"],
    hdrs = ["builtin_phaser.hpp"],
    deps = [
        ":builtin_phaser_d",
        "//engine/plugin:iplugin",
    ],
)

cc_library(
    name = "builtin_convolver",
    srcs = ["builtin_convolver.cpp"],
    hdrs = ["builtin_convolver.hpp"],
    copts = ["-fexceptions"],
    deps = [
        "//engine/core:audio_file",
        "//engine/plugin:iplugin",
        "@pocketfft",
    ],
)

d_library(
    name = "builtin_maxim_d",
    srcs = ["builtin_maxim.d"],
    betterc = True,
    deps = [
        "//engine/core:biquad_filter_d",
        "//engine/core:math_d",
    ],
)

cc_library(
    name = "builtin_maxim",
    srcs = ["builtin_maxim.cpp"],
    hdrs = ["builtin_maxim.hpp"],
    deps = [
        ":builtin_maxim_d",
        "//engine/plugin:iplugin",
    ],
)

d_library(
    name = "builtin_vocodey_d",
    srcs = ["builtin_vocodey.d"],
    betterc = True,
    deps = [
        "//engine/core:biquad_filter_d",
        "//engine/core:math_d",
    ],
)

cc_library(
    name = "builtin_vocodey",
    srcs = ["builtin_vocodey.cpp"],
    hdrs = ["builtin_vocodey.hpp"],
    deps = [
        ":builtin_vocodey_d",
        "//engine/plugin:iplugin",
    ],
)

d_library(
    name = "builtin_flare_d",
    srcs = ["builtin_flare.d"],
    betterc = True,
    deps = [
        "//engine/core:biquad_filter_d",
        "//engine/core:math_d",
    ],
)

cc_library(
    name = "builtin_flare",
    srcs = ["builtin_flare.cpp"],
    hdrs = ["builtin_flare.hpp"],
    deps = [
        ":builtin_flare_d",
        "//engine/plugin:iplugin",
    ],
)

d_library(
    name = "builtin_velofilter_d",
    srcs = ["builtin_velofilter.d"],
    betterc = True,
    deps = ["//engine/core:math_d"],
)

cc_library(
    name = "builtin_velofilter",
    srcs = ["builtin_velofilter.cpp"],
    hdrs = ["builtin_velofilter.hpp"],
    deps = [
        ":builtin_velofilter_d",
        "//engine/plugin:iplugin",
    ],
)

d_library(
    name = "builtin_gator_d",
    srcs = ["builtin_gator.d"],
    betterc = True,
    deps = [
        "//engine/core:biquad_filter_d",
        "//engine/core:math_d",
    ],
)

cc_library(
    name = "builtin_gator",
    srcs = ["builtin_gator.cpp"],
    hdrs = ["builtin_gator.hpp"],
    deps = [
        ":builtin_gator_d",
        "//engine/plugin:iplugin",
    ],
)

d_library(
    name = "builtin_trim_d",
    srcs = ["builtin_trim.d"],
    betterc = True,
    deps = [
        "//engine/core:biquad_filter_d",
        "//engine/core:math_d",
    ],
)

cc_library(
    name = "builtin_trim",
    srcs = ["builtin_trim.cpp"],
    hdrs = ["builtin_trim.hpp"],
    deps = [
        ":builtin_trim_d",
        "//engine/plugin:iplugin",
    ],
)

d_library(
    name = "builtin_spectra_d",
    srcs = ["builtin_spectra.d"],
    betterc = True,
    deps = ["//engine/core:math_d"],
)

cc_library(
    name = "builtin_spectra",
    srcs = ["builtin_spectra.cpp"],
    hdrs = ["builtin_spectra.hpp"],
    deps = [
        ":builtin_spectra_d",
        "//engine/core:fft",
        "//engine/plugin:iplugin",
    ],
)

d_library(
    name = "builtin_chroma_d",
    srcs = ["builtin_chroma.d"],
    betterc = True,
    deps = ["//engine/core:math_d"],
)

cc_library(
    name = "builtin_chroma",
    srcs = ["builtin_chroma.cpp"],
    hdrs = ["builtin_chroma.hpp"],
    deps = [
        ":builtin_chroma_d",
        "//engine/plugin:iplugin",
    ],
)

d_library(
    name = "builtin_chronocut_d",
    srcs = ["builtin_chronocut.d"],
    betterc = True,
    deps = ["//engine/core:math_d"],
)

cc_library(
    name = "builtin_chronocut",
    srcs = ["builtin_chronocut.cpp"],
    hdrs = ["builtin_chronocut.hpp"],
    deps = [
        ":builtin_chronocut_d",
        "//engine/plugin:iplugin",
    ],
)

cc_library(
    name = "registry",
    srcs = ["registry.cpp"],
    hdrs = ["registry.hpp"],
    deps = [
        ":builtin_aetherverb",
        ":builtin_aux",
        ":builtin_bitcrusher",
        ":builtin_chorus",
        ":builtin_chroma",
        ":builtin_chronocut",
        ":builtin_compressor",
        ":builtin_convolver",
        ":builtin_delay",
        ":builtin_driftshift",
        ":builtin_envelope_shaper",
        ":builtin_eq",
        ":builtin_flare",
        ":builtin_gator",
        ":builtin_hott",
        ":builtin_kasset",
        ":builtin_limiter",
        ":builtin_maxim",
        ":builtin_phaser",
        ":builtin_reverb",
        ":builtin_spectra",
        ":builtin_stereo_width",
        ":builtin_trim",
        ":builtin_velofilter",
        ":builtin_vocodey",
        "//engine/plugin:iplugin",
    ],
)

cc_library(
    name = "builtin_kumi",
    srcs = ["builtin_kumi.cpp"],
    hdrs = ["builtin_kumi.hpp"],
    deps = [
        ":registry",
        "//engine/core:biquad_filter",
        "//engine/instruments:registry",
        "//engine/plugin:iplugin",
    ],
)

cc_library(
    name = "effects",
    deps = [
        ":builtin_aetherverb",
        ":builtin_aux",
        ":builtin_bitcrusher",
        ":builtin_chorus",
        ":builtin_chroma",
        ":builtin_chronocut",
        ":builtin_compressor",
        ":builtin_convolver",
        ":builtin_delay",
        ":builtin_driftshift",
        ":builtin_envelope_shaper",
        ":builtin_eq",
        ":builtin_flare",
        ":builtin_gator",
        ":builtin_hott",
        ":builtin_kasset",
        ":builtin_kumi",
        ":builtin_limiter",
        ":builtin_maxim",
        ":builtin_phaser",
        ":builtin_reverb",
        ":builtin_spectra",
        ":builtin_stereo_width",
        ":builtin_trim",
        ":builtin_velofilter",
        ":builtin_vocodey",
    ],
)

cc_test(
    name = "builtin_aetherverb_test",
    srcs = ["builtin_aetherverb_test.cpp"],
    linkstatic = True,
    deps = [
        ":builtin_aetherverb",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "builtin_driftshift_test",
    srcs = ["builtin_driftshift_test.cpp"],
    linkstatic = True,
    deps = [
        ":builtin_driftshift",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "builtin_eq_test",
    srcs = ["builtin_eq_test.cpp"],
    copts = ["-fexceptions"],
    linkstatic = True,
    deps = [
        ":builtin_eq",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "builtin_compressor_test",
    srcs = ["builtin_compressor_test.cpp"],
    linkstatic = True,
    deps = [
        ":builtin_compressor",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "builtin_delay_test",
    srcs = ["builtin_delay_test.cpp"],
    linkstatic = True,
    deps = [
        ":builtin_delay",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "builtin_reverb_test",
    srcs = ["builtin_reverb_test.cpp"],
    linkstatic = True,
    deps = [
        ":builtin_reverb",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "builtin_kasset_test",
    srcs = ["builtin_kasset_test.cpp"],
    linkstatic = True,
    deps = [
        ":builtin_kasset",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "builtin_limiter_test",
    srcs = ["builtin_limiter_test.cpp"],
    linkstatic = True,
    deps = [
        ":builtin_limiter",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "builtin_hott_test",
    srcs = ["builtin_hott_test.cpp"],
    linkstatic = True,
    deps = [
        ":builtin_compressor",
        ":builtin_hott",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "builtin_envelope_shaper_test",
    srcs = ["builtin_envelope_shaper_test.cpp"],
    linkstatic = True,
    deps = [
        ":builtin_envelope_shaper",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "builtin_phaser_test",
    srcs = ["builtin_phaser_test.cpp"],
    linkstatic = True,
    deps = [
        ":builtin_phaser",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "builtin_convolver_test",
    srcs = ["builtin_convolver_test.cpp"],
    copts = ["-fexceptions"],
    linkstatic = True,
    deps = [
        ":builtin_convolver",
        "//engine/core:math",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "builtin_maxim_test",
    srcs = ["builtin_maxim_test.cpp"],
    linkstatic = True,
    deps = [
        ":builtin_maxim",
        "//engine/core:math",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "builtin_bitcrusher_test",
    srcs = ["builtin_bitcrusher_test.cpp"],
    linkstatic = True,
    deps = [
        ":builtin_bitcrusher",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "builtin_chorus_test",
    srcs = ["builtin_chorus_test.cpp"],
    linkstatic = True,
    deps = [
        ":builtin_chorus",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "builtin_stereo_width_test",
    srcs = ["builtin_stereo_width_test.cpp"],
    linkstatic = True,
    deps = [
        ":builtin_stereo_width",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "builtin_vocodey_test",
    srcs = ["builtin_vocodey_test.cpp"],
    linkstatic = True,
    deps = [
        ":builtin_vocodey",
        "//engine/core:math",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "builtin_flare_test",
    srcs = ["builtin_flare_test.cpp"],
    linkstatic = True,
    deps = [
        ":builtin_flare",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "builtin_velofilter_test",
    srcs = ["builtin_velofilter_test.cpp"],
    linkstatic = True,
    deps = [
        ":builtin_velofilter",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "builtin_gator_test",
    srcs = ["builtin_gator_test.cpp"],
    linkstatic = True,
    deps = [
        ":builtin_gator",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "builtin_trim_test",
    srcs = ["builtin_trim_test.cpp"],
    linkstatic = True,
    deps = [
        ":builtin_trim",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "builtin_spectra_test",
    srcs = ["builtin_spectra_test.cpp"],
    copts = ["-fexceptions"],
    linkstatic = True,
    deps = [
        ":builtin_spectra",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "builtin_chroma_test",
    srcs = ["builtin_chroma_test.cpp"],
    linkstatic = True,
    deps = [
        ":builtin_chroma",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "builtin_chronocut_test",
    srcs = ["builtin_chronocut_test.cpp"],
    linkstatic = True,
    deps = [
        ":builtin_chronocut",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "builtin_kumi_test",
    srcs = ["builtin_kumi_test.cpp"],
    linkstatic = True,
    deps = [
        ":builtin_kumi",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "factory_presets_test",
    srcs = ["factory_presets_test.cpp"],
    linkstatic = True,
    deps = [
        ":builtin_aetherverb",
        ":builtin_chronocut",
        ":builtin_flare",
        ":builtin_kasset",
        "@googletest//:gtest_main",
    ],
)

d_test(
    name = "effects_d_test",
    srcs = ["effects_d_test.d"],
    deps = [
        ":builtin_aetherverb_d",
        ":builtin_aux_d",
        ":builtin_bitcrusher_d",
        ":builtin_chorus_d",
        ":builtin_chroma_d",
        ":builtin_chronocut_d",
        ":builtin_compressor_d",
        ":builtin_delay_d",
        ":builtin_driftshift_d",
        ":builtin_envelope_shaper_d",
        ":builtin_eq_d",
        ":builtin_flare_d",
        ":builtin_gator_d",
        ":builtin_hott_d",
        ":builtin_kasset_d",
        ":builtin_limiter_d",
        ":builtin_maxim_d",
        ":builtin_phaser_d",
        ":builtin_reverb_d",
        ":builtin_spectra_d",
        ":builtin_stereo_width_d",
        ":builtin_trim_d",
        ":builtin_velofilter_d",
        ":builtin_vocodey_d",
    ],
)
