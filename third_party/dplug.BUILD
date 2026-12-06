load("@hibiki//tools/d_rules:defs.bzl", "d_library")

d_library(
    name = "dplug_core",
    srcs = glob(["core/dplug/core/**/*.d"]),
    includes = ["core"],
    visibility = ["//visibility:public"],
    deps = [
        "@intel_intrinsics",
        "@numem",
    ],
)

d_library(
    name = "dplug_math",
    srcs = glob(["math/dplug/math/**/*.d"]),
    includes = ["math"],
    visibility = ["//visibility:public"],
    deps = [
        "@godot_math",
        "@intel_intrinsics",
    ],
)

d_library(
    name = "dplug_graphics",
    srcs = glob(["graphics/dplug/graphics/**/*.d"]),
    includes = ["graphics"],
    visibility = ["//visibility:public"],
    deps = [
        ":dplug_core",
        ":dplug_math",
        "@gamut",
        "@intel_intrinsics",
        "@stb_image_resize2",
    ],
)

d_library(
    name = "dplug_canvas",
    srcs = glob(["canvas/dplug/canvas/**/*.d"]),
    includes = ["canvas"],
    visibility = ["//visibility:public"],
    deps = [
        ":dplug_core",
        ":dplug_graphics",
        ":dplug_math",
        "@colors",
        "@godot_math",
        "@intel_intrinsics",
    ],
)
