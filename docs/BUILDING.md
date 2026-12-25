# Building

Requirements: CMake 3.24+, Ninja, a C++23 compiler, and network access, since
ggml (pinned by commit in `CMakeLists.txt`) is fetched at configure time.

```bash
cmake -S . -B build -G Ninja -DCMAKE_BUILD_TYPE=RelWithDebInfo
cmake --build build
```

To build against a local ggml checkout instead, add
`-DFETCHCONTENT_SOURCE_DIR_GGML=/path/to/ggml`.

## Options

They apply to every library in the build that uses ggml.

| Option | Default | Effect |
|---|---|---|
| `GGS_METAL` | `ON` on Apple Silicon | Builds the Metal backend. `OFF` on Intel Macs ([Metal](#metal)). |
| `GGS_METAL_PRECOMPILED` | `ON` with Metal | Compiles the Metal shaders into `.metallib` files at build time, which the executable ships. `OFF` embeds the shader source and compiles it at run time ([Metal](#metal)). |
| `GGS_METAL_CLASS` | `GgmlStaticMetalClass` | The name of ggml's Objective-C class ([Metal](#metal)). |
| `GGS_VULKAN` | `ON` outside Apple platforms, when the Vulkan SDK is found | Builds the Vulkan backend ([Vulkan](#vulkan)). |
| `GGS_CPU_VARIANTS` | `OFF` | Builds `ggml-cpu` once per x86-64 level and picks one at run time ([CPU variants](#cpu-variants)). |
| `GGS_NATIVE` | `OFF` | Tunes the build for the machine it is compiled on (ggml's `GGML_NATIVE`). For local benchmarking only: the binary may crash on other CPUs. |
| `GGS_GGML_FP32_ACCUM` | `ON` | On ARM, `ggml-cpu` sums F16 matmuls in fp32 instead of fp16. See below. |
| `GGS_LLAMAFILE` | `ON` | Uses ggml's llamafile kernels for matrix products on the CPU. They are faster, and round differently from ggml's other kernels. On ARM, F16 weights use them only with `GGS_GGML_FP32_ACCUM` on. |

The build always makes ggml static and turns OpenMP, Accelerate and BLAS off.
Static archives and OpenMP are checked after the fetch.

## `GGS_GGML_FP32_ACCUM`

On ARM with fp16 vector arithmetic, ggml's F16 matmul kernels sum each row in
fp16 (`GGML_F16_VEC` maps to `float16x8_t`). The flag undefines
`__ARM_FEATURE_FP16_VECTOR_ARITHMETIC` for the `ggml-cpu` target. Those
kernels then use their fp32 fallbacks: F16 weights, fp32 sums.

It also lets F16 weights use the `GGS_LLAMAFILE` kernels, which sum in fp32 too.
It has no effect on Metal or Vulkan. A library whose CPU test tolerances assume
fp32 sums needs it on.

The `-U` has to come after ggml's own `-mcpu=...+fp16`. With it applied,
`ggml_cpu_has_fp16_va()` returns 0. A ggml update can reorder the flags, so
check this and re-run each library's tests on CPU and GPU after changing the
pinned commit.

## macOS

- **Deployment target.** `CMAKE_OSX_DEPLOYMENT_TARGET` defaults to 11.0 when
  the consuming project hasn't set it. It is a cache entry, so it applies to
  the whole consuming project.
- **One architecture per build tree.** Configuring with more than one
  architecture in `CMAKE_OSX_ARCHITECTURES` fails, because ggml picks its CPU
  kernels once per tree and would silently fall back to generic scalar code.
  For a universal binary, build each architecture separately and combine the
  results.

## Metal

**Intel Macs.** `GGS_METAL` is off by default when the target architecture is
x86_64, so the CPU is the only device. Transcription models have given wrong
notes on AMD GPUs there, and the cause isn't known. `-DGGS_METAL=ON` builds the
backend anyway. A build tree configured with Metal on keeps it on: configure a
new one, or pass `-DGGS_METAL=OFF`.

The shaders reach the GPU in one of two ways, chosen by
`GGS_METAL_PRECOMPILED`.

- **`ON`, the default: precompiled.** The build compiles them into
  `default.metallib` and, with the macOS 26 SDK or later,
  `ggml-tensor.metallib`. The executable must ship both.
- **`OFF`: compiled at run time.** The shader source is embedded in the binary
  and compiled when Metal is first initialised. macOS caches the result per
  host application. On a cache miss (the first run in each application, and
  again after an OS update or a ggml update) this is slow. It happens in the
  process's first device enumeration, `availableDevices()` or the first load,
  and neither can be cancelled during it.

**Building.** Needs Xcode's Metal toolchain; configuring fails without it:

```bash
xcodebuild -downloadComponent MetalToolchain
```

`default.metallib` is built for `CMAKE_OSX_DEPLOYMENT_TARGET`. The tensor API
kernels in `ggml-tensor.metallib` need macOS 26 and run only on M5-class GPUs.
With an older SDK the file is not built, configuring warns, and those GPUs use
ggml's other kernels.

**Shipping.** ggml looks for `default.metallib` in the `Resources` of the bundle
that contains its code, then next to the running executable. After
`add_subdirectory`, call:

```cmake
ggs_add_metal_library(<target>)
```

for each executable, app or plugin target that links the library. A bundle
target gets the files in `Contents/Resources`; any other executable gets them
copied beside it. It does nothing when `GGS_METAL_PRECOMPILED` is off.

**A missing `default.metallib` is not reported as such.** `availableDevices()`
still lists the Metal device, but it fails to initialise: creating a
backend that names it throws `Error::DeviceUnavailable`, and Auto runs on the
CPU. Check that the files are in the shipped bundle, or that the device in use
has `backend == "Metal"`.

**ggml's Metal class.** The build renames ggml's `GGMLMetalClass`, the
Objective-C class whose bundle ggml searches, to the value of
`GGS_METAL_CLASS`. Class names are shared across a process, so another copy of
ggml in the same host could otherwise point the search at its own bundle. An
app or plugin should set a name of its own.

## x86 instruction sets

Three ways to build `ggml-cpu` for x86-64:

- **Native** (`GGS_NATIVE`). ggml picks the instruction sets of the
  build machine. For local benchmarking only.
- **CPU variants** (`GGS_CPU_VARIANTS`). For shipped Windows, Linux
  and macOS Intel builds.
- **Compiler flags**, with both off. `ggml-cpu` gets the instruction sets of the
  compiler flags, as any other code: the compiler's default, or what the project
  adds, e.g. `-march=x86-64-v3` or `/arch:AVX2`. The default runs on every
  x86-64 CPU and is slow: without F16C, F16 weights are converted in software.

### CPU variants

With `GGS_CPU_VARIANTS`, `ggml-cpu` is built three times, and the best
build the CPU can run is chosen when the process first needs it:

| Variant | Compiled with | Instruction sets | CPUs |
|---|---|---|---|
| `x86-64-v3` | `-march=x86-64-v3` | v2, plus AVX, AVX2, FMA, F16C, BMI1, BMI2, LZCNT, MOVBE | Intel Haswell and later, AMD Excavator and Zen |
| `x86-64-v2+f16c` | `-march=x86-64-v2 -mavx -mf16c` | v2, plus AVX and F16C | Intel Ivy Bridge, AMD Piledriver, Steamroller and Jaguar |
| `x86-64-v2` | `-march=x86-64-v2` | SSE3, SSSE3, SSE4.1, SSE4.2, POPCNT, CMPXCHG16B, LAHF/SAHF | Intel Nehalem, Westmere and Sandy Bridge, AMD Bulldozer, Pentium and Celeron models without AVX, and Rosetta by default |

`x86-64-v2` and `x86-64-v3` are the x86-64 psABI levels, checked exactly.

Below `x86-64-v2`, `cpuVariant()` is empty and creating a CPU backend
throws `Error::UnsupportedCpu`. AVX counts only when
the OS saves the AVX registers (XGETBV). There is no AVX-512 variant.

How it fits together:

- Each variant compiles `ggml-cpu`'s own sources with `ggml-cpu`'s own flags,
  read at generate time, so flags a consumer adds to `ggml-cpu` after
  `add_subdirectory` reach the variants too. The variant then adds its
  instruction sets and `-fno-lto`.
- `llvm-objcopy` renames every symbol a variant defines to carry the variant's
  tag (`ggml_graph_compute__v3`), the inline and template copies of
  `std::` code included. No variant shares code with another, or with the
  rest of the program. Only constants whose names spell out their value stay
  shared.
- `src/cpu_dispatch.cpp`, compiled for the baseline, defines the `ggml-cpu`
  functions the library and ggml call. It takes the chosen variant's
  `ggml_backend_cpu_reg` and reaches the rest through that registry. It
  replaces `ggml-cpu` in `ggml`'s link interface, and ggml's own `ggml-cpu`
  is not built.
- `GGS_CPU_VARIANT` set to a variant's name in the environment forces
  it, for testing. `cpuVariant()` returns the one in use.

It is built with clang-cl on Windows and Clang on macOS and Linux, and needs
`llvm-objcopy`, `llvm-nm`, `llvm-objdump` and `llvm-ar`, which configuring
looks for next to the compiler and on the `PATH` (`GGS_LLVM_OBJCOPY`
points it at another toolchain). The option is for x86-64 only and excludes
`GGS_NATIVE`.

On Windows, configure from a Developer PowerShell for Visual Studio (x64) with
`CC` and `CXX` set to `clang-cl`.

Checks, all failing the build:

- **Configure.** `ggml-cpu` must still have the shape the variants copy: its
  key sources and `ggml-base` as its only library.
- **Each variant.** The archive may not hold LTO bitcode, a static
  initialiser (it would run before the CPU is checked), or an instruction
  above the variant's level.
- **On request.** `cmake --build <dir> --target ggs_check_cpu_baseline`
  disassembles every other archive, ggml-vulkan's and those a library adds with
  `ggs_check_cpu_baseline(<target>...)` included, and fails on any instruction
  above `x86-64-v2`. It needs a build without LTO, and fails on LTO bitcode,
  which has no machine code to check.

## Vulkan

- **Build time.** Needs the Vulkan SDK: its headers, and `glslc`, which
  compiles the shaders into the binary. Nothing from the SDK is shipped.
- **Windows compiler.** ggml builds its shader generator as a nested CMake
  project that sees only the environment. Outside a Visual Studio developer
  prompt, set `CC`, `CXX` and `RC`, e.g.:

  ```bash
  CC=clang CXX=clang++ RC=llvm-rc cmake -S . -B build -G Ninja
  ```
- **clang-cl iterator debugging.** With clang-cl, ggml compiles its Vulkan
  backend with `_ITERATOR_DEBUG_LEVEL=0`. Everything linked with it must use the
  same level, or a Debug link fails on `/failifmismatch`. The library builds
  with it and passes it to consumers through `ggml_static`. A consumer's
  own C++ static libraries that don't link `ggml_static` need it too.
- **Run time.** The only dependency is the system loader, `vulkan-1.dll` on
  Windows and `libvulkan.so.1` on Linux.
  - With MSVC and clang-cl it is delay-loaded, through INTERFACE link options
    that reach the consuming binary. The library checks it can load the DLL
    before its first Vulkan call, device enumeration included, and lists no
    Vulkan devices if it cannot.
  - MinGW links the loader directly, so a MinGW binary does not load at all
    without `vulkan-1.dll`.
  - On Linux the binary does not link the loader. `ggml-vulkan`'s link to it is
    dropped, and the few Vulkan functions ggml calls directly are defined in
    `src/vulkan_loader_linux.cpp`, which opens `libvulkan.so.1` at run
    time. Without the loader, or without a Vulkan driver, the library lists no
    Vulkan devices. If a ggml update calls another Vulkan function directly,
    executables fail to link until it is added there.
    A shared library only fails that way when linked with `-Wl,-z,defs`.
- **Implicit layers.** On Windows, ggml's Vulkan instance is created with
  `VK_LOADER_LAYERS_DISABLE=~implicit~`, so system-wide layers installed by
  screen recorders and overlays are not loaded into it. Some of them crash the
  driver when ggml creates its device. The variable is set only around instance
  creation and only when the environment does not already set it, so a host
  can choose its own filter by setting it before the first device enumeration.
- **The ggml registry.** ggml's global backend registry initialises Vulkan the
  first time it is used. Without the loader, that raises an unhandled
  delay-load exception on Windows and aborts on Linux. The library never
  touches the registry, and a host on Windows or Linux must not either:
  `availableDevices()` enumerates through the Vulkan backend's own registry,
  behind the same loader check.
- **Device list.** ggml enumerates Vulkan devices once per process, so a GPU
  that appears or disappears later is seen only after a restart.
  `GGML_VK_VISIBLE_DEVICES` (comma-separated physical device indices) narrows
  the list, which is handy for testing a device that has gone away.
- **Debugging.** A `GGML_VULKAN_CHECK_RESULTS=ON` build of ggml compares every
  Vulkan op against the CPU and reports the first one that differs.
