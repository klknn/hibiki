load("@hibiki//tools/d_rules:defs.bzl", "d_library")

d_library(
    name = "gamut",
    srcs = glob(["source/**/*.d"]),
    d_versions = [
        "decodeJPEG",
        "decodePNG",
        "decodeQOI",
        "decodeTGA",
        "decodeBMP",
        "encodePNG",
    ],
    includes = ["source"],
    visibility = ["//visibility:public"],
    deps = [
        "@intel_intrinsics",
        "@miniz",
    ],
)
