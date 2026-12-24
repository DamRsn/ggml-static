cmake_minimum_required(VERSION 3.24)
project(ggml_static LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 23)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
set(CMAKE_EXPORT_COMPILE_COMMANDS ON)

if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
    set(CMAKE_BUILD_TYPE RelWithDebInfo CACHE STRING "" FORCE)
endif()

if(TARGET ggml)
    message(FATAL_ERROR
        "The build already has a ggml target. A binary can hold only one ggml: add ggml-static first, and "
        "nothing else that builds ggml.")
endif()

# Raised when a change to the CMake functions or the headers breaks a library
# written against the previous value.
set_property(GLOBAL PROPERTY GGS_API_VERSION 1)

#[[
Fails the configure unless this ggml-static has the API version a library was
written against. The library may not have fetched it: a parent project can add
its own first.
]]
function(ggs_require_api inVersion)
    get_property(version GLOBAL PROPERTY GGS_API_VERSION)

    if(NOT version EQUAL inVersion)
        message(FATAL_ERROR
            "${PROJECT_NAME} needs ggml-static API version ${inVersion}; the one in this build has ${version}.")
    endif()
endfunction()

include(FetchContent)

# --- Apple target selection ---------------------------------------------
#
# One architecture per build tree: ggml picks its CPU kernels once per tree, and
# a multi-architecture list silently selects generic scalar code.
if(APPLE AND CMAKE_OSX_ARCHITECTURES)
    list(LENGTH CMAKE_OSX_ARCHITECTURES GGS_OSX_ARCH_COUNT)

    if(GGS_OSX_ARCH_COUNT GREATER 1)
        message(FATAL_ERROR
            "CMAKE_OSX_ARCHITECTURES=${CMAKE_OSX_ARCHITECTURES} asks for a universal build. ggml resolves "
            "its CPU architecture once per build tree, and a multi-architecture list makes it fall back to "
            "generic scalar kernels for every slice -- it builds, it just runs many times slower. Configure "
            "one tree per architecture instead.")
    endif()
endif()

# Default the macOS floor to 11.0 unless the consumer set one. The Metal shader
# compiler does not read CMAKE_OSX_DEPLOYMENT_TARGET. A target OS other than
# "macos" makes ggml pass the floor as -mtargetos=macosx<floor>, which the
# -mtargetos=macosx26.0 that ggml-tensor.metallib adds then overrides. The
# compiler rejects that flag next to -mmacosx-version-min.
if(APPLE)
    if(NOT CMAKE_OSX_DEPLOYMENT_TARGET)
        set(CMAKE_OSX_DEPLOYMENT_TARGET 11.0 CACHE STRING "Minimum macOS version" FORCE)
    endif()

    set(GGML_METAL_TARGET_OS macosx CACHE STRING "" FORCE)
    set(GGML_METAL_MACOSX_VERSION_MIN "" CACHE STRING "" FORCE)
endif()

# --- ggml ---------------------------------------------------------------
#
# Pinned by full commit. To use a local checkout instead, configure with
#   -DFETCHCONTENT_SOURCE_DIR_GGML=/path/to/ggml
set(GGS_GGML_COMMIT 00a8bf6f22f67e9ed7e8da10361732777b54e2ec)   # v1.2.0 + Metal fixes (private buffers, copies, matrix products) and the ARM F16 x F32 kernel

# No Accelerate/BLAS: ggml-blas is only reached through a backend scheduler, and
# a model here runs on a single backend.
set(GGML_ACCELERATE  OFF CACHE BOOL "" FORCE)
set(GGML_BLAS        OFF CACHE BOOL "" FORCE)

# OpenMP off: the toolchain links libomp by absolute path, which end users do not
# have; ggml's own threadpool does the same work. Normal variable as well as
# cache (CMP0077, see BUILD_SHARED_LIBS below), and checked after the fetch.
set(GGML_OPENMP      OFF CACHE BOOL "" FORCE)
set(GGML_OPENMP      OFF)

# ggml's own default depends on the build. The kernels change the rounding of
# F32 and F16 products, so a library that was validated without them must be
# checked again before an app turns them on.
option(GGS_LLAMAFILE "Use ggml's llamafile matmul kernels on the CPU" OFF)
set(GGML_LLAMAFILE   ${GGS_LLAMAFILE} CACHE BOOL "" FORCE)
set(GGML_LLAMAFILE   ${GGS_LLAMAFILE})

# One ggml-cpu per x86-64 instruction-set level, chosen at run time
# (cmake/cpu_variants.cmake, docs/BUILDING.md#cpu-variants).
option(GGS_CPU_VARIANTS "Build ggml-cpu for several x86-64 levels and pick one at run time" OFF)

# GGML_NATIVE compiles for the build machine, and the result can fault on older
# CPUs, so it is off unless GGS_NATIVE. It must also be off for the x86_64
# slice on an Apple Silicon host, where CMAKE_CROSSCOMPILING is false.
option(GGS_NATIVE "Optimize for the build machine's CPU. Never for a shipped build" OFF)
set(GGML_NATIVE      ${GGS_NATIVE} CACHE BOOL "" FORCE)
set(GGML_NATIVE      ${GGS_NATIVE})

if(GGS_CPU_VARIANTS AND GGS_NATIVE)
    message(FATAL_ERROR "GGS_CPU_VARIANTS and GGS_NATIVE are exclusive: the variants set their own "
                        "instruction sets. Turn one of them off.")
endif()

# x86 instruction sets for ggml-cpu. Normal variable as well as cache (CMP0077),
# and checked after the fetch. Ignored on ARM, and left to ggml when native.
if(GGS_NATIVE)
    set(GGS_X86_FEATURES_ON)
    set(GGS_X86_FEATURES_OFF)
elseif(GGS_CPU_VARIANTS)
    # None: the variants add their own on top of ggml-cpu's compile flags.
    set(GGS_X86_FEATURES_ON)
    set(GGS_X86_FEATURES_OFF GGML_SSE42 GGML_AVX GGML_F16C GGML_AVX2 GGML_BMI2 GGML_FMA GGML_AVX_VNNI
        GGML_AVX512 GGML_AVX512_VBMI GGML_AVX512_VNNI GGML_AVX512_BF16 GGML_AMX_TILE GGML_AMX_INT8 GGML_AMX_BF16)
else()
    # Ivy Bridge, the oldest CPU in a Mac that boots macOS 11. With native off,
    # ggml would otherwise enable AVX2, BMI2 and FMA too.
    set(GGS_X86_FEATURES_ON GGML_SSE42 GGML_AVX GGML_F16C)
    set(GGS_X86_FEATURES_OFF GGML_AVX2 GGML_BMI2 GGML_FMA)
endif()

foreach(GGS_X86_FEATURE ${GGS_X86_FEATURES_ON})
    set(${GGS_X86_FEATURE} ON CACHE BOOL "" FORCE)
    set(${GGS_X86_FEATURE} ON)
endforeach()

foreach(GGS_X86_FEATURE ${GGS_X86_FEATURES_OFF})
    set(${GGS_X86_FEATURE} OFF CACHE BOOL "" FORCE)
    set(${GGS_X86_FEATURE} OFF)
endforeach()

# Metal, on Apple platforms only. Without a Metal device, Auto runs on the CPU.
# How the shaders are shipped: docs/BUILDING.md#metal.
if(APPLE)
    set(GGS_METAL_DEFAULT ON)
else()
    set(GGS_METAL_DEFAULT OFF)
endif()

option(GGS_METAL "Build the ggml Metal backend" ${GGS_METAL_DEFAULT})

include(CMakeDependentOption)
cmake_dependent_option(GGS_METAL_PRECOMPILED
    "Precompile the Metal shaders into a .metallib the executable ships" ON "GGS_METAL" OFF)

if(GGS_METAL)
    set(GGML_METAL ON CACHE BOOL "" FORCE)

    if(GGS_METAL_PRECOMPILED)
        set(GGML_METAL_EMBED_LIBRARY OFF CACHE BOOL "" FORCE)

        execute_process(COMMAND xcrun -sdk macosx metal --version
                        RESULT_VARIABLE GGS_METAL_TOOLCHAIN_RESULT
                        OUTPUT_QUIET ERROR_QUIET)

        if(NOT GGS_METAL_TOOLCHAIN_RESULT EQUAL 0)
            message(FATAL_ERROR
                "GGS_METAL_PRECOMPILED needs Xcode's Metal toolchain. Install it with "
                "`xcodebuild -downloadComponent MetalToolchain`, or configure with "
                "-DGGS_METAL_PRECOMPILED=OFF to compile the shaders at run time instead.")
        endif()
    else()
        set(GGML_METAL_EMBED_LIBRARY ON CACHE BOOL "" FORCE)
    endif()
else()
    set(GGML_METAL OFF CACHE BOOL "" FORCE)
endif()

# Vulkan, everywhere Metal is not. Needs the SDK's headers and glslc at build
# time, so it defaults on only when the SDK is found.
if(APPLE)
    set(GGS_VULKAN_DEFAULT OFF)
else()
    find_package(Vulkan QUIET COMPONENTS glslc)
    set(GGS_VULKAN_DEFAULT ${Vulkan_FOUND})
endif()

option(GGS_VULKAN "Build the ggml Vulkan backend" ${GGS_VULKAN_DEFAULT})

if(GGS_VULKAN)
    set(GGML_VULKAN ON  CACHE BOOL "" FORCE)

    # ggml builds its shader generator as a nested project that sees only the
    # environment, so on Windows it needs CC/CXX or a Visual Studio prompt.
    if(WIN32 AND NOT (DEFINED ENV{CC} AND DEFINED ENV{CXX}))
        find_program(GGS_HOST_CL cl)

        if(NOT GGS_HOST_CL)
            message(FATAL_ERROR
                "GGS_VULKAN needs a host compiler discoverable without CMake arguments, for ggml's "
                "nested vulkan-shaders-gen build. Set CC, CXX and RC in the environment (e.g. clang, clang++ "
                "and llvm-rc), or configure and build from a Visual Studio developer prompt. "
                "-DGGS_VULKAN=OFF builds without the Vulkan backend.")
        endif()
    endif()

    # With clang-cl, ggml-vulkan sets _ITERATOR_DEBUG_LEVEL=0 on itself only. Linked
    # statically, every other object must match or the link fails /failifmismatch.
    # Consumers get it from ggml_static below.
    if(MSVC AND CMAKE_CXX_COMPILER_ID STREQUAL "Clang")
        add_compile_definitions(_ITERATOR_DEBUG_LEVEL=0)
    endif()
else()
    set(GGML_VULKAN OFF CACHE BOOL "" FORCE)
endif()

set(GGML_BUILD_TESTS OFF CACHE BOOL "" FORCE)
set(GGML_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)

FetchContent_Declare(ggml
    GIT_REPOSITORY https://github.com/DamRsn/ggml.git
    GIT_TAG        ${GGS_GGML_COMMIT}
    GIT_SHALLOW    FALSE
)

# ggml defaults BUILD_SHARED_LIBS to ON; ggml is linked statically here. Saved and
# restored around the fetch so a consumer's own libraries are unaffected. Forced
# as a normal variable as well as in the cache: a consumer's normal variable would
# shadow the cache entry, and ggml's option() reads it under CMP0077. Checked
# below.
if(DEFINED BUILD_SHARED_LIBS)
    set(GGS_SAVED_BUILD_SHARED_LIBS ${BUILD_SHARED_LIBS})
endif()

set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
set(BUILD_SHARED_LIBS OFF)
FetchContent_MakeAvailable(ggml)

# Restore the normal variable too; it is the one that wins on read.
unset(BUILD_SHARED_LIBS)

if(DEFINED GGS_SAVED_BUILD_SHARED_LIBS)
    set(BUILD_SHARED_LIBS ${GGS_SAVED_BUILD_SHARED_LIBS} CACHE BOOL "" FORCE)
    set(BUILD_SHARED_LIBS ${GGS_SAVED_BUILD_SHARED_LIBS})
else()
    unset(BUILD_SHARED_LIBS CACHE)
endif()

# Fail at configure time if any ggml target is not static.
foreach(GGS_GGML_TARGET ggml ggml-base ggml-cpu ggml-metal ggml-vulkan)
    if(TARGET ${GGS_GGML_TARGET})
        get_target_property(GGS_GGML_TARGET_TYPE ${GGS_GGML_TARGET} TYPE)

        if(NOT GGS_GGML_TARGET_TYPE STREQUAL "STATIC_LIBRARY")
            message(FATAL_ERROR
                "ggml target '${GGS_GGML_TARGET}' built as ${GGS_GGML_TARGET_TYPE}, "
                "not STATIC_LIBRARY. ggml-static links ggml statically; something re-enabled "
                "BUILD_SHARED_LIBS for the fetch.")
        endif()
    endif()
endforeach()

# The same check for OpenMP, which ggml links into ggml-base and ggml-cpu only,
# as OpenMP:: targets.
foreach(GGS_OMP_TARGET ggml-base ggml-cpu)
    if(TARGET ${GGS_OMP_TARGET})
        get_target_property(GGS_OMP_LIBS ${GGS_OMP_TARGET} LINK_LIBRARIES)

        if(GGS_OMP_LIBS MATCHES "OpenMP::")
            message(FATAL_ERROR
                "ggml target '${GGS_OMP_TARGET}' links OpenMP (${GGS_OMP_LIBS}). "
                "ggml-static builds without OpenMP; something re-enabled GGML_OPENMP for the fetch.")
        endif()
    endif()
endforeach()

# And for the x86 instruction set, read from the compile line. No match on ARM.
# The CPU variants check their own (cmake/cpu_variants.cmake).
if(TARGET ggml-cpu AND NOT GGS_CPU_VARIANTS AND NOT GGS_NATIVE)
    get_target_property(GGS_CPU_FLAGS ggml-cpu COMPILE_OPTIONS)

    if(GGS_CPU_FLAGS MATCHES "-mavx2|-mfma|-mbmi2|-mavx512|/arch:AVX2|/arch:AVX512")
        message(FATAL_ERROR
            "ggml-cpu compiles with ${GGS_CPU_FLAGS}. The x86_64 build targets Ivy Bridge, the "
            "oldest CPU in a Mac that boots macOS 11, and AVX2, BMI2, FMA and AVX-512 all fault there.")
    endif()
endif()

# On ARM with fp16 vector arithmetic, ggml's F16 matmul kernels sum in fp16
# (GGML_F16_VEC is float16x8_t); the CPU test tolerances assume fp32 sums.
# Undefining the feature macro selects the fp32 fallbacks. Under
# GGS_NATIVE the -U has to land after ggml's -mcpu=native+fp16;
# ggml_cpu_has_fp16_va() returns 0 when it took.
option(GGS_GGML_FP32_ACCUM "Accumulate F16 matmuls in fp32 on ARM" ON)
if(GGS_GGML_FP32_ACCUM AND TARGET ggml-cpu)
    target_compile_options(ggml-cpu PRIVATE -U__ARM_FEATURE_FP16_VECTOR_ARITHMETIC)
endif()

include(${CMAKE_CURRENT_SOURCE_DIR}/cmake/metal.cmake)

# ggml finds default.metallib through the bundle of an Objective-C class, and
# class names are process-wide: another ggml in the same host (a second plugin)
# could win the name and point the lookup at its own bundle.
set(GGS_METAL_CLASS GgmlStaticMetalClass CACHE STRING
    "Name for ggml's Objective-C class. An app or plugin should set one of its own")

if(GGS_METAL)
    target_compile_definitions(ggml-metal PRIVATE GGMLMetalClass=${GGS_METAL_CLASS})
endif()

if(GGS_METAL_PRECOMPILED)
    set(GGS_GGML_METAL_DIR ${ggml_SOURCE_DIR}/src/ggml-metal)
    get_directory_property(GGS_METAL_LIBRARY_DIR
        DIRECTORY ${GGS_GGML_METAL_DIR} DEFINITION CMAKE_RUNTIME_OUTPUT_DIRECTORY)
    get_directory_property(GGS_METAL_HAS_TENSOR_LIBRARY
        DIRECTORY ${GGS_GGML_METAL_DIR} DEFINITION GGML_METAL_HAS_TENSOR_LIB)

    set(GGS_METAL_LIBRARIES ${GGS_METAL_LIBRARY_DIR}/default.metallib)

    # The tensor API kernels, used on M5-class GPUs only. ggml builds them with
    # the macOS 26 SDK or later; without them it runs its other kernels.
    if(GGS_METAL_HAS_TENSOR_LIBRARY)
        list(APPEND GGS_METAL_LIBRARIES ${GGS_METAL_LIBRARY_DIR}/ggml-tensor.metallib)
    else()
        message(WARNING
            "The Metal SDK is older than 26, so ggml-tensor.metallib is not built and M5-class GPUs "
            "will not use the tensor API.")
    endif()

    set_property(GLOBAL PROPERTY GGS_METAL_LIBRARIES ${GGS_METAL_LIBRARIES})
endif()

# --- library ------------------------------------------------------------
#
# STATIC explicitly, so a consumer's BUILD_SHARED_LIBS does not make it shared.

add_library(ggml_static STATIC
    src/device.cpp
    src/error.cpp
    src/log.cpp
)
target_include_directories(ggml_static
    PUBLIC $<BUILD_INTERFACE:${CMAKE_CURRENT_SOURCE_DIR}/include>
    PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/src
)
target_link_libraries(ggml_static PUBLIC ggml)
set_target_properties(ggml_static PROPERTIES POSITION_INDEPENDENT_CODE ON)

# The public headers need C++23; CMAKE_CXX_STANDARD alone does not reach a
# consumer's targets.
target_compile_features(ggml_static PUBLIC cxx_std_23)

# clang-cl reads the MSVC spellings first, and there /Wall means -Weverything.
if(MSVC)
    target_compile_options(ggml_static PRIVATE /W4)
else()
    target_compile_options(ggml_static PRIVATE -Wall -Wextra -Wpedantic)
endif()

if(GGS_METAL)
    target_compile_definitions(ggml_static PUBLIC GGS_HAS_METAL)
endif()

if(GGS_VULKAN)
    target_compile_definitions(ggml_static PUBLIC GGS_HAS_VULKAN)

    if(MSVC AND CMAKE_CXX_COMPILER_ID STREQUAL "Clang")
        target_compile_definitions(ggml_static INTERFACE _ITERATOR_DEBUG_LEVEL=0)
    endif()

    # Delay-load vulkan-1.dll so a binary still loads on a machine without Vulkan;
    # device.cpp checks for the DLL before its first Vulkan call. INTERFACE so
    # the flags reach the consuming executable. MinGW has no delay-load.
    if(WIN32 AND NOT MINGW)
        target_link_libraries(ggml_static INTERFACE delayimp)

        # CMAKE_CXX_COMPILER_FRONTEND_VARIANT is only set for cl.exe from
        # CMake 3.26; MSVC covers it (and clang-cl) on the 3.24 minimum.
        if(MSVC OR CMAKE_CXX_COMPILER_FRONTEND_VARIANT STREQUAL "MSVC")
            target_link_options(ggml_static INTERFACE /DELAYLOAD:vulkan-1.dll)
        else()
            target_link_options(ggml_static INTERFACE -Wl,/DELAYLOAD:vulkan-1.dll)
        endif()
    endif()

    # Linux has no delay-load: ggml-vulkan's link to libvulkan is dropped instead,
    # and the few functions it calls directly come from vulkan_loader_linux.cpp,
    # which opens the loader at run time. Hidden, so these definitions never
    # interpose on a host's own Vulkan loader.
    if(CMAKE_SYSTEM_NAME STREQUAL "Linux")
        add_library(ggs_vulkan_loader STATIC src/vulkan_loader_linux.cpp)
        target_link_libraries(ggs_vulkan_loader PRIVATE Vulkan::Headers ${CMAKE_DL_LIBS})
        set_target_properties(ggs_vulkan_loader PROPERTIES
            POSITION_INDEPENDENT_CODE ON
            CXX_VISIBILITY_PRESET hidden)

        get_target_property(GGS_VK_INTERFACE_LIBS ggml-vulkan INTERFACE_LINK_LIBRARIES)

        if(NOT GGS_VK_INTERFACE_LIBS MATCHES "Vulkan::Vulkan")
            message(FATAL_ERROR
                "ggml-vulkan no longer links the loader as Vulkan::Vulkan (${GGS_VK_INTERFACE_LIBS}), "
                "so it cannot be dropped and binaries would not load on a system without Vulkan.")
        endif()

        list(FILTER GGS_VK_INTERFACE_LIBS EXCLUDE REGEX "Vulkan::Vulkan")
        set_target_properties(ggml-vulkan PROPERTIES INTERFACE_LINK_LIBRARIES "${GGS_VK_INTERFACE_LIBS}")
        target_link_libraries(ggml-vulkan INTERFACE ggs_vulkan_loader)
        target_compile_definitions(ggml_static PRIVATE GGS_VULKAN_RUNTIME_LOADER)
    endif()
endif()

# --- instruction check --------------------------------------------------

include(${CMAKE_CURRENT_SOURCE_DIR}/cmake/cpu_baseline.cmake)

if(GGS_CPU_VARIANTS)
    include(${CMAKE_CURRENT_SOURCE_DIR}/cmake/cpu_variants.cmake)
    target_compile_definitions(ggml_static PRIVATE GGS_CPU_DISPATCH)
endif()

ggs_check_cpu_baseline(ggml_static ggs_ggml_cpu ggml ggml-base ggml-metal ggml-vulkan ggs_vulkan_loader)
