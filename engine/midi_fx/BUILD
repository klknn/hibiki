load("@rules_cc//cc:defs.bzl", "cc_library", "cc_test")
load("//tools/d_rules:defs.bzl", "d_library")

package(default_visibility = ["//visibility:public"])

d_library(
    name = "midi_fx_types_d",
    srcs = ["midi_fx_types.d"],
    betterc = True,
)

d_library(
    name = "arp_gen_d",
    srcs = ["arp_gen.d"],
    betterc = True,
    deps = [":midi_fx_types_d"],
)

d_library(
    name = "scale_lock_d",
    srcs = ["scale_lock.d"],
    betterc = True,
    deps = [":midi_fx_types_d"],
)

d_library(
    name = "chordify_d",
    srcs = ["chordify.d"],
    betterc = True,
    deps = [":midi_fx_types_d"],
)

d_library(
    name = "humanize_d",
    srcs = ["humanize.d"],
    betterc = True,
    deps = [":midi_fx_types_d"],
)

cc_library(
    name = "midi_fx",
    srcs = ["builtin_midi_fx.cpp"],
    hdrs = ["imidi_effect.hpp"],
    deps = [
        ":arp_gen_d",
        ":chordify_d",
        ":humanize_d",
        ":midi_fx_types_d",
        ":scale_lock_d",
        "//engine/plugin:iplugin",
    ],
)

cc_test(
    name = "midi_fx_test",
    srcs = ["midi_fx_test.cpp"],
    linkstatic = True,
    deps = [
        ":midi_fx",
        "@googletest//:gtest_main",
    ],
)
