#[[
Adds static libraries to the ggs_check_cpu_baseline target, which fails if one
of them holds an instruction above x86-64-v2: code outside the ggml-cpu
variants runs on every CPU the variants support. Names that are not targets are
skipped. Does nothing unless GGS_CPU_VARIANTS is on.

The target is not part of the default build: it disassembles every archive,
ggml-vulkan's included. `cmake --build <dir> --target ggs_check_cpu_baseline`.
]]
function(ggs_check_cpu_baseline)
    if(NOT TARGET ggs_check_cpu_baseline)
        return()
    endif()

    foreach(library IN LISTS ARGN)
        if(TARGET ${library})
            set_property(TARGET ggs_check_cpu_baseline APPEND PROPERTY GGS_LIBRARIES $<TARGET_FILE:${library}>)
            add_dependencies(ggs_check_cpu_baseline ${library})
        endif()
    endforeach()
endfunction()
