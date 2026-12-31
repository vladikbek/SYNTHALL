cmake_minimum_required(VERSION 3.25)
set(CMAKE_OSX_DEPLOYMENT_TARGET "13.0" CACHE STRING "Minimum macOS version")
set(CMAKE_OSX_ARCHITECTURES arm64 CACHE STRING "Apple silicon" FORCE)
project(SYNTHALL VERSION 1.1.1 LANGUAGES C CXX OBJCXX)
if(NOT APPLE OR NOT CMAKE_HOST_SYSTEM_PROCESSOR STREQUAL "arm64")
    message(FATAL_ERROR "Build SYNTHALL natively on Apple silicon.")
endif()

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_OBJCXX_STANDARD 20)
set(CMAKE_CXX_VISIBILITY_PRESET hidden)
set(CMAKE_OBJCXX_VISIBILITY_PRESET hidden)
set(CMAKE_VISIBILITY_INLINES_HIDDEN TRUE)
set(SMTG_CREATE_PLUGIN_LINK OFF CACHE BOOL "" FORCE)
set(SMTG_ENABLE_VST3_PLUGIN_EXAMPLES OFF CACHE BOOL "" FORCE)
set(SMTG_ENABLE_VSTGUI_SUPPORT OFF CACHE BOOL "" FORCE)
set(SMTG_RUN_VST_VALIDATOR OFF CACHE BOOL "" FORCE)
set(SMTG_ENABLE_IOS_TARGETS OFF CACHE BOOL "" FORCE)
set(SMTG_DISABLE_CODE_SIGNING ON CACHE BOOL "" FORCE)
set(VST3_SDK "${CMAKE_SOURCE_DIR}/.deps/vst3sdk" CACHE PATH "Steinberg VST 3 SDK")
set(PY_SOURCE "${CMAKE_SOURCE_DIR}/.deps/Python-3.14.11" CACHE PATH "Configured static CPython")
add_subdirectory("${VST3_SDK}" vst3 EXCLUDE_FROM_ALL)
find_package(Python3 3.9 COMPONENTS Interpreter REQUIRED)

function(synth_target target)
    target_compile_options(${target} PRIVATE
        "$<$<COMPILE_LANGUAGE:OBJCXX>:-fobjc-arc>"
        -Wall -Wextra -Wpedantic -Wno-unused-parameter -Wno-gnu-zero-variadic-macro-arguments
        -ffp-contract=off "-ffile-prefix-map=${CMAKE_SOURCE_DIR}=/source"
        "-ffile-prefix-map=${VST3_SDK}=/sdk" "-ffile-prefix-map=${CMAKE_BINARY_DIR}=/build")
    target_include_directories(${target} PRIVATE src)
    target_link_libraries(${target} PRIVATE "-framework Cocoa" "-framework CoreText")
    target_compile_definitions(${target} PRIVATE SYNTHALL_VERSION="${PROJECT_VERSION}")
endfunction()

add_library(SYNTHALL MODULE
    src/Plugin.mm src/Editor.mm src/State.mm src/Engine.cpp src/Convolution.cpp src/Modes.cpp src/Bridge.mm src/Microphone.mm src/Library.mm
    "${VST3_SDK}/public.sdk/source/main/macmain.cpp"
    "${VST3_SDK}/public.sdk/source/vst/vstsinglecomponenteffect.cpp")
set_target_properties(SYNTHALL PROPERTIES PREFIX "" SUFFIX "")
synth_target(SYNTHALL)
target_compile_definitions(SYNTHALL PRIVATE PROJECT_INCLUDES_VSTEDITCONTROLLER=1)
target_link_libraries(SYNTHALL PRIVATE sdk z "-framework QuartzCore" "-framework UniformTypeIdentifiers" "-framework ImageIO" "-framework AudioToolbox" "-framework Accelerate")
target_include_directories(SYNTHALL PRIVATE "${CMAKE_BINARY_DIR}")
target_link_options(SYNTHALL PRIVATE -Wl,-dead_strip -Wl,-x)

add_executable(synthall-worker src/Worker.c src/Render.mm src/Fit.cpp src/Spectral.cpp src/Engine.cpp src/Convolution.cpp src/Modes.cpp src/State.mm)
synth_target(synthall-worker)
target_include_directories(synthall-worker PRIVATE "${PY_SOURCE}" "${PY_SOURCE}/Include")
target_link_libraries(synthall-worker PRIVATE "${PY_SOURCE}/libpython3.14.a" z "-framework Accelerate"
    "-framework ImageIO" "-framework CoreFoundation" "-framework SystemConfiguration")
target_link_options(synthall-worker PRIVATE -Wl,-dead_strip -Wl,-x)

add_executable(Capture src/Capture.mm)
synth_target(Capture)
target_link_libraries(Capture PRIVATE "-framework AVFoundation" "-framework QuartzCore")

file(GLOB TEST_PATCHES CONFIGURE_DEPENDS tests/fixtures/*.py)
add_custom_command(OUTPUT "${CMAKE_BINARY_DIR}/Fixtures.hpp"
    COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/scripts/fixtures.py" "${CMAKE_BINARY_DIR}/Fixtures.hpp"
    DEPENDS scripts/fixtures.py python/patch.py python/analyze.py tests/fixtures/prism.jpg ${TEST_PATCHES})
add_executable(synthall-host tests/Host.mm "${CMAKE_BINARY_DIR}/Fixtures.hpp"
    "${VST3_SDK}/public.sdk/source/vst/hosting/module_mac.mm"
    "${VST3_SDK}/public.sdk/source/common/memorystream.cpp")
synth_target(synthall-host)
target_include_directories(synthall-host PRIVATE "${CMAKE_BINARY_DIR}")
target_compile_options(synthall-host PRIVATE -Wno-unnecessary-virtual-specifier)
target_link_libraries(synthall-host PRIVATE sdk_hosting z)

add_executable(capture-fixture EXCLUDE_FROM_ALL src/Capture.mm)
synth_target(capture-fixture)
target_compile_definitions(capture-fixture PRIVATE SYNTHALL_CAPTURE_FIXTURE=1)
target_link_libraries(capture-fixture PRIVATE "-framework AVFoundation" "-framework QuartzCore")
add_executable(capture-test EXCLUDE_FROM_ALL tests/CaptureTest.mm src/Microphone.mm)
synth_target(capture-test)
add_executable(synthall-media EXCLUDE_FROM_ALL tests/Media.mm src/Bridge.mm src/Engine.cpp src/Convolution.cpp src/Modes.cpp src/State.mm)
synth_target(synthall-media)
target_link_libraries(synthall-media PRIVATE z "-framework Accelerate"  "-framework UniformTypeIdentifiers"
    "-framework ImageIO" "-framework AudioToolbox")
