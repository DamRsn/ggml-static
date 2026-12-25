# ggml-static

One static [ggml](https://github.com/ggml-org/ggml) for several model libraries
in the same binary.

A binary can hold only one ggml. Libraries that each fetch their own cannot be
linked together, and each has to solve the same problems again: choosing a
device, CPUs without AVX2, machines without Vulkan, shipping Metal shaders.
ggml-static does this once:

- ggml, pinned by commit and built as static libraries with fixed settings
- the list of compute devices, and the choice of one
- on x86-64, optionally several builds of the CPU backend, with the best one the
  CPU supports chosen at run time (`GGS_CPU_VARIANTS`)
- Metal shaders compiled at build time, and a check for the Vulkan loader before
  it is used
- one log callback

Used by [muscriptor.cpp](https://github.com/DamRsn/muscriptor.cpp) and
[dettato.cpp](https://github.com/DamRsn/dettato.cpp).

## In an application

Add ggml-static before the model libraries. They use the one that is there:

```cmake
set(GGS_METAL_CLASS MyAppGGMLMetalClass CACHE STRING "")
add_subdirectory(third_party/ggml-static)
add_subdirectory(third_party/muscriptor.cpp/cpp)
add_subdirectory(third_party/dettato.cpp/cpp)

target_link_libraries(my_app PRIVATE muscriptor_ggml dettato_ggml)
ggs_add_metal_library(my_app)
```

`<ggml_static/device.hpp>` has the devices and `<ggml_static/log.hpp>` the log
callback:

```cpp
ggs::setLogCallback([](ggs::LogLevel, std::string_view text) { myLog(text); });

for (const ggs::Device& device : ggs::availableDevices()) {
    // device.name, device.backend, device.integrated, device.memory_total
}
```

A model library takes an index into `availableDevices()`, or nothing for Auto.

## In a model library

Fetch it only if the parent project has not added it:

```cmake
if(NOT TARGET ggml_static)
    include(FetchContent)
    FetchContent_Declare(ggml_static
        GIT_REPOSITORY https://github.com/DamRsn/ggml-static.git
        GIT_TAG        <full commit hash>)
    FetchContent_MakeAvailable(ggml_static)
endif()

ggs_require_api(1)

target_link_libraries(my_model PUBLIC ggml_static)
ggs_check_cpu_baseline(my_model)
```

`ggs_require_api` fails the configure when the ggml-static in the build has
another API version than the library was written for.

Create backends with `<ggml_static/backend.hpp>` only, and never through ggml's
global registry: without a Vulkan loader, the registry crashes the process on
Windows and Linux.

Of `ggml-cpu`'s own functions, call only these. A build with
`GGS_CPU_VARIANTS` has no others, and fails to link:

- `ggml_backend_cpu_init`, `ggml_backend_cpu_reg`, `ggml_backend_is_cpu`
- `ggml_backend_cpu_set_n_threads`, `ggml_backend_cpu_set_abort_callback`,
  `ggml_backend_cpu_set_threadpool`
- `ggml_threadpool_new`, `ggml_threadpool_free`

To work on both at once, configure the library with
`-DFETCHCONTENT_SOURCE_DIR_GGML_STATIC=/path/to/ggml-static`.

## Building

[docs/BUILDING.md](docs/BUILDING.md) has the options, and what each platform
needs.

## License

MIT, the same as ggml.
