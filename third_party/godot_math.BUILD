load("@hibiki//tools/d_rules:defs.bzl", "d_library")

d_library(
    name = "godot_math",
    srcs = glob(["source/**/*.d"]),
    includes = ["source"],
    visibility = ["//visibility:public"],
    deps = ["@numem"],
)
