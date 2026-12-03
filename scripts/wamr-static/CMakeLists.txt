# Static-library build of WAMR (interpreter + WASI) for embedding in PocketCode.
# WAMR's own ios CMakeLists builds a SHARED iwasm; we want a STATIC lib linked
# into the app (same pattern as libgit2). Configured per-SDK by build_wamr.sh.
cmake_minimum_required (VERSION 3.21)
project (iwasm_static C CXX ASM)

set (WAMR_BUILD_PLATFORM "darwin")
set (WAMR_BUILD_TARGET "AARCH64")
set (WAMR_BUILD_INTERP 1)
set (WAMR_BUILD_FAST_INTERP 1)
set (WAMR_BUILD_AOT 0)
set (WAMR_BUILD_JIT 0)
set (WAMR_BUILD_FAST_JIT 0)
set (WAMR_BUILD_LIBC_BUILTIN 1)
set (WAMR_BUILD_LIBC_WASI 1)
set (WAMR_BUILD_LIB_PTHREAD 1)
set (WAMR_BUILD_MULTI_MODULE 0)
set (WAMR_BUILD_MINI_LOADER 0)
set (WAMR_BUILD_SIMD 1)
set (WAMR_BUILD_DEBUG_INTERP 0)
# iOS has far less virtual address space than macOS: the default hardware
# bound-check mmaps a multi-GB guard region per wasm memory and the device
# kernel refuses it ("allocate linear memory failed") — the same wall as
# V8's caged heap. Software bounds checks instead.
set (WAMR_DISABLE_HW_BOUND_CHECK 1)

set (CMAKE_CXX_STANDARD 17)
if (NOT CMAKE_BUILD_TYPE)
  set (CMAKE_BUILD_TYPE Release)
endif ()

# WAMR_ROOT_DIR is passed in by build_wamr.sh (-DWAMR_ROOT_DIR=…).
if (NOT DEFINED WAMR_ROOT_DIR)
  message (FATAL_ERROR "Pass -DWAMR_ROOT_DIR=/path/to/wasm-micro-runtime")
endif ()

include (${WAMR_ROOT_DIR}/build-scripts/runtime_lib.cmake)

add_library (iwasm STATIC ${WAMR_RUNTIME_LIB_SOURCE})
target_include_directories (iwasm PUBLIC ${WAMR_ROOT_DIR}/core/iwasm/include)

install (TARGETS iwasm ARCHIVE DESTINATION lib)
install (DIRECTORY ${WAMR_ROOT_DIR}/core/iwasm/include/ DESTINATION include
         FILES_MATCHING PATTERN "*.h")
