load("@hibiki//tools/d_rules:defs.bzl", "d_library")

d_library(
    name = "stb_image_resize2",
    srcs = glob(["source/**/*.d"]),
    includes = ["source"],
    deps = ["@intel_intrinsics//:intel_intrinsics"],
    visibility = ["//visibility:public"],
)
