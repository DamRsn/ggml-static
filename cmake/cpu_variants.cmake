# ggml-cpu once per x86-64 level, picked at run time by src/cpu_dispatch.cpp
# (docs/BUILDING.md#cpu-variants).

# The x86-64 psABI levels v2 and v3, and v2 with AVX and F16C between them.
# Each tag is part of the renamed symbols. clang-cl takes -march as clang does.
set(GGS_CPU_VARIANT_TAGS v2 f16c v3)

set(GGS_CPU_FLAGS_v2 -march=x86-64-v2)
set(GGS_CPU_FLAGS_f16c -march=x86-64-v2 -mavx -mf16c)
set(GGS_CPU_FLAGS_v3 -march=x86-64-v3)

if(MSVC AND CMAKE_CXX_COMPILER_ID STREQUAL "Clang")
    set(GGS_CPU_MANGLING msvc)
    # ggml's SSSE3 path, which no MSVC build of ggml reaches, passes block
    # pointers to _mm_prefetch, which clang-cl declares as taking const char*.
    set(GGS_CPU_EXTRA_FLAGS $<$<COMPILE_LANGUAGE:C>:-Wno-error=incompatible-pointer-types>)
elseif(MSVC)
    message(FATAL_ERROR
        "GGS_CPU_VARIANTS needs clang-cl on Windows. With cl.exe, configure with "
        "-DGGS_CPU_VARIANTS=OFF.")
else()
    set(GGS_CPU_MANGLING itanium)
endif()

# llvm-objcopy cannot rename bitcode.
if(CMAKE_CXX_COMPILER_ID MATCHES "Clang|GNU")
    set(GGS_CPU_NO_LTO -fno-lto)
endif()

# --- tools --------------------------------------------------------------

get_filename_component(GGS_COMPILER_DIR ${CMAKE_CXX_COMPILER} DIRECTORY)
find_program(GGS_LLVM_OBJCOPY llvm-objcopy
    HINTS ${GGS_COMPILER_DIR} /opt/homebrew/opt/llvm/bin /usr/local/opt/llvm/bin "$ENV{ProgramFiles}/LLVM/bin")

if(NOT GGS_LLVM_OBJCOPY)
    message(FATAL_ERROR
        "GGS_CPU_VARIANTS needs llvm-objcopy, llvm-nm, llvm-objdump and llvm-ar from an LLVM toolchain. "
        "Put them on the PATH or set GGS_LLVM_OBJCOPY to the first, or configure with "
        "-DGGS_CPU_VARIANTS=OFF.")
endif()

# The other three from the same toolchain where it has them.
get_filename_component(GGS_LLVM_DIR ${GGS_LLVM_OBJCOPY} DIRECTORY)

foreach(GGS_LLVM_TOOL nm objdump ar)
    string(TOUPPER ${GGS_LLVM_TOOL} GGS_LLVM_TOOL_UPPER)
    find_program(GGS_LLVM_${GGS_LLVM_TOOL_UPPER} llvm-${GGS_LLVM_TOOL}
        HINTS ${GGS_LLVM_DIR} NO_DEFAULT_PATH)
    find_program(GGS_LLVM_${GGS_LLVM_TOOL_UPPER} llvm-${GGS_LLVM_TOOL})

    if(NOT GGS_LLVM_${GGS_LLVM_TOOL_UPPER})
        message(FATAL_ERROR "GGS_CPU_VARIANTS needs llvm-${GGS_LLVM_TOOL} next to ${GGS_LLVM_OBJCOPY}.")
    endif()
endforeach()

set(GGS_CPU_TOOL ${CMAKE_CURRENT_LIST_DIR}/cpu_variant_tool.cmake)
set(GGS_CPU_TOOL_ARGS
    -DLLVM_NM=${GGS_LLVM_NM}
    -DLLVM_OBJCOPY=${GGS_LLVM_OBJCOPY}
    -DLLVM_OBJDUMP=${GGS_LLVM_OBJDUMP}
    -DLLVM_AR=${GGS_LLVM_AR})

# --- ggml-cpu, as the variants expect it ---------------------------------
#
# Each check fails loudly when a ggml update changes what the variants copy.

get_target_property(GGS_GGML_SRC_DIR ggml-cpu SOURCE_DIR)
get_directory_property(GGS_GGML_ARCH DIRECTORY ${GGS_GGML_SRC_DIR} DEFINITION GGML_SYSTEM_ARCH)

if(NOT GGS_GGML_ARCH STREQUAL "x86" OR NOT CMAKE_SIZEOF_VOID_P EQUAL 8)
    message(FATAL_ERROR "GGS_CPU_VARIANTS is for x86-64 targets only; ggml detected '${GGS_GGML_ARCH}'.")
endif()

get_target_property(GGS_GGML_CPU_SOURCES ggml-cpu SOURCES)
set(GGS_CPU_SOURCES)

foreach(GGS_SOURCE IN LISTS GGS_GGML_CPU_SOURCES)
    if(GGS_SOURCE MATCHES "\\$<")
        message(FATAL_ERROR "ggml-cpu lists a generator-expression source, ${GGS_SOURCE}, which the variants cannot copy.")
    endif()

    cmake_path(ABSOLUTE_PATH GGS_SOURCE BASE_DIRECTORY ${GGS_GGML_SRC_DIR})
    list(APPEND GGS_CPU_SOURCES ${GGS_SOURCE})
endforeach()

foreach(GGS_SOURCE ggml-cpu/ggml-cpu.c ggml-cpu/ggml-cpu.cpp ggml-cpu/arch/x86/quants.c ggml-cpu/arch/x86/repack.cpp)
    if(NOT ${GGS_GGML_SRC_DIR}/${GGS_SOURCE} IN_LIST GGS_CPU_SOURCES)
        message(FATAL_ERROR "ggml-cpu no longer lists ${GGS_SOURCE} among its sources.")
    endif()
endforeach()

# A variant links what ggml-cpu links, which must be ggml-base alone.
get_target_property(GGS_GGML_CPU_LIBS ggml-cpu LINK_LIBRARIES)

if(NOT GGS_GGML_CPU_LIBS STREQUAL "ggml-base")
    message(FATAL_ERROR "ggml-cpu links ${GGS_GGML_CPU_LIBS}; the variants link ggml-base only.")
endif()

# Directory-level definitions are not part of the target's own property.
get_directory_property(GGS_GGML_DIR_DEFINITIONS DIRECTORY ${GGS_GGML_SRC_DIR} COMPILE_DEFINITIONS)
get_target_property(GGS_GGML_CPU_FEATURES ggml-cpu COMPILE_FEATURES)

# ggml sets its own language standards, which this directory's would replace.
set(GGS_GGML_CPU_PROPERTIES)

foreach(GGS_PROPERTY C_STANDARD C_STANDARD_REQUIRED C_EXTENSIONS CXX_STANDARD CXX_STANDARD_REQUIRED CXX_EXTENSIONS)
    get_target_property(GGS_VALUE ggml-cpu ${GGS_PROPERTY})

    if(NOT GGS_VALUE STREQUAL "GGS_VALUE-NOTFOUND")
        list(APPEND GGS_GGML_CPU_PROPERTIES ${GGS_PROPERTY} ${GGS_VALUE})
    endif()
endforeach()

# --- variants -----------------------------------------------------------

get_property(GGS_MULTI_CONFIG GLOBAL PROPERTY GENERATOR_IS_MULTI_CONFIG)

if(GGS_MULTI_CONFIG)
    set(GGS_CPU_VARIANT_DIR ${CMAKE_CURRENT_BINARY_DIR}/ggml-cpu-variants/$<CONFIG>)
else()
    set(GGS_CPU_VARIANT_DIR ${CMAKE_CURRENT_BINARY_DIR}/ggml-cpu-variants)
endif()

set(GGS_CPU_VARIANT_LIBRARIES)

foreach(GGS_TAG ${GGS_CPU_VARIANT_TAGS})
    set(GGS_TARGET ggs_ggml_cpu_${GGS_TAG})

    # Built only for the rename below.
    add_library(${GGS_TARGET} STATIC EXCLUDE_FROM_ALL ${GGS_CPU_SOURCES})

    # Through generator expressions, so flags a consumer adds to ggml-cpu after
    # add_subdirectory reach the variants too.
    target_include_directories(${GGS_TARGET} PRIVATE $<TARGET_PROPERTY:ggml-cpu,INCLUDE_DIRECTORIES>)
    target_compile_definitions(${GGS_TARGET}
        PRIVATE
            ${GGS_GGML_DIR_DEFINITIONS}
            $<TARGET_PROPERTY:ggml-cpu,COMPILE_DEFINITIONS>)
    target_compile_options(${GGS_TARGET}
        PRIVATE
            $<TARGET_PROPERTY:ggml-cpu,COMPILE_OPTIONS>
            ${GGS_CPU_FLAGS_${GGS_TAG}}
            ${GGS_CPU_NO_LTO}
            ${GGS_CPU_EXTRA_FLAGS})
    target_compile_features(${GGS_TARGET} PRIVATE ${GGS_GGML_CPU_FEATURES})
    target_link_libraries(${GGS_TARGET} PRIVATE ggml-base)
    set_target_properties(${GGS_TARGET} PROPERTIES
        ${GGS_GGML_CPU_PROPERTIES}
        INTERPROCEDURAL_OPTIMIZATION OFF
        POSITION_INDEPENDENT_CODE ON)

    set(GGS_RENAMED
        ${GGS_CPU_VARIANT_DIR}/${CMAKE_STATIC_LIBRARY_PREFIX}ggml-cpu-${GGS_TAG}${CMAKE_STATIC_LIBRARY_SUFFIX})

    add_custom_command(
        OUTPUT ${GGS_RENAMED}
        COMMAND ${CMAKE_COMMAND} ${GGS_CPU_TOOL_ARGS}
                -DACTION=rename
                -DINPUT=$<TARGET_FILE:${GGS_TARGET}>
                -DOUTPUT=${GGS_RENAMED}
                -DTAG=${GGS_TAG}
                -DMANGLING=${GGS_CPU_MANGLING}
                -P ${GGS_CPU_TOOL}
        DEPENDS ${GGS_TARGET} ${GGS_CPU_TOOL}
        COMMENT "Renaming the symbols of the ${GGS_TAG} ggml-cpu variant"
        VERBATIM)

    list(APPEND GGS_CPU_VARIANT_LIBRARIES ${GGS_RENAMED})
endforeach()

add_custom_target(ggs_ggml_cpu_variants DEPENDS ${GGS_CPU_VARIANT_LIBRARIES})

# --- dispatcher ---------------------------------------------------------

add_library(ggs_ggml_cpu STATIC ${CMAKE_CURRENT_SOURCE_DIR}/src/cpu_dispatch.cpp)
add_dependencies(ggs_ggml_cpu ggs_ggml_cpu_variants)
target_link_libraries(ggs_ggml_cpu PUBLIC ${GGS_CPU_VARIANT_LIBRARIES} ggml-base)
target_compile_features(ggs_ggml_cpu PRIVATE cxx_std_23)
set_target_properties(ggs_ggml_cpu PROPERTIES POSITION_INDEPENDENT_CODE ON)

if(MSVC)
    target_compile_options(ggs_ggml_cpu PRIVATE /W4)
    # The UCRT marks std::getenv deprecated.
    target_compile_definitions(ggs_ggml_cpu PRIVATE _CRT_SECURE_NO_WARNINGS)
else()
    target_compile_options(ggs_ggml_cpu PRIVATE -Wall -Wextra -Wpedantic)
endif()

# In ggml-cpu's place, for ggml (whose registry calls ggml_backend_cpu_reg) and
# for everything that links ggml.
foreach(GGS_PROPERTY LINK_LIBRARIES INTERFACE_LINK_LIBRARIES)
    get_target_property(GGS_GGML_LIBS ggml ${GGS_PROPERTY})

    if(NOT "ggml-cpu" IN_LIST GGS_GGML_LIBS)
        message(FATAL_ERROR "ggml's ${GGS_PROPERTY} (${GGS_GGML_LIBS}) no longer names ggml-cpu.")
    endif()

    list(TRANSFORM GGS_GGML_LIBS REPLACE "^ggml-cpu$" ggs_ggml_cpu)
    set_property(TARGET ggml PROPERTY ${GGS_PROPERTY} ${GGS_GGML_LIBS})
endforeach()

set_property(TARGET ggml-cpu PROPERTY EXCLUDE_FROM_ALL TRUE)

# --- instruction check of everything else ---------------------------------
#
# ggs_check_cpu_baseline() (cmake/cpu_baseline.cmake) adds the libraries.

add_custom_target(ggs_check_cpu_baseline
    COMMAND ${CMAKE_COMMAND} ${GGS_CPU_TOOL_ARGS}
            -DACTION=check
            -DLEVEL=v2
            "-DINPUTS=$<JOIN:$<GENEX_EVAL:$<TARGET_PROPERTY:ggs_check_cpu_baseline,GGS_LIBRARIES>>,|>"
            -DWORK_DIR=${CMAKE_CURRENT_BINARY_DIR}/ggml-cpu-variants
            -P ${GGS_CPU_TOOL}
    COMMENT "Checking the code outside the ggml-cpu variants for instructions above x86-64-v2"
    VERBATIM)
