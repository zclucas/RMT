cmake_minimum_required(VERSION 3.20)
project(TranslationCore LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 23)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

if(MSVC)
    add_compile_options(/utf-8 /W4 /EHsc)
    add_compile_definitions(NOMINMAX WIN32_LEAN_AND_MEAN _UNICODE UNICODE)
endif()

add_library(TranslationCoreInternal OBJECT
    src/core/TranslationEngineCore.cpp
    src/audio/WasapiCapture.cpp
    src/asr/WhisperDllAsrEngine.cpp
    src/engine/MockTranslationEngine.cpp
    src/engine/OpenAICompatEngine.cpp
    src/pipeline/InputQueue.cpp
    src/pipeline/TranslationQueue.cpp
    src/pipeline/ResultQueue.cpp
    src/notification/Win32Notifier.cpp
)

set(WHISPER_SRC_DIR "" CACHE PATH "whisper.cpp source directory")
set(WHISPER_LIB_PATH "" CACHE FILEPATH "whisper import library for the selected architecture")

target_include_directories(TranslationCoreInternal
    PUBLIC
        ${CMAKE_CURRENT_SOURCE_DIR}/include
        ${CMAKE_CURRENT_SOURCE_DIR}/src
        ${WHISPER_SRC_DIR}/include
        ${WHISPER_SRC_DIR}/ggml/include
)

add_library(TranslationCore SHARED
    src/api/Exports.cpp
    $<TARGET_OBJECTS:TranslationCoreInternal>
)

target_include_directories(TranslationCore
    PUBLIC
        ${CMAKE_CURRENT_SOURCE_DIR}/include
    PRIVATE
        ${CMAKE_CURRENT_SOURCE_DIR}/src
)

target_compile_definitions(TranslationCore
    PRIVATE
        TRANSLATIONCORE_EXPORTS
)

if(WIN32)
    target_link_libraries(TranslationCore PRIVATE user32 winhttp ole32 "${WHISPER_LIB_PATH}")
endif()

enable_testing()

function(add_tc_test test_name test_source)
    add_executable(${test_name} ${test_source} $<TARGET_OBJECTS:TranslationCoreInternal>)
    target_link_libraries(${test_name} PRIVATE TranslationCore)
    if(WIN32)
        target_link_libraries(${test_name} PRIVATE user32 winhttp ole32 "${WHISPER_LIB_PATH}")
    endif()
    target_include_directories(${test_name} PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/include ${CMAKE_CURRENT_SOURCE_DIR}/src)
    add_test(NAME ${test_name} COMMAND ${test_name})
endfunction()

add_tc_test(QueueTests tests/QueueTests.cpp)
add_tc_test(SchedulerTests tests/SchedulerTests.cpp)
add_tc_test(CancellationTests tests/CancellationTests.cpp)
add_tc_test(NotificationTests tests/NotificationTests.cpp)
add_tc_test(EngineConfigTests tests/EngineConfigTests.cpp)
add_tc_test(AudioCaptureTests tests/AudioCaptureTests.cpp)

add_executable(TestAudioToText tests/TestAudioToText.cpp)
target_link_libraries(TestAudioToText PRIVATE TranslationCoreInternal winhttp "${WHISPER_LIB_PATH}")
target_compile_features(TestAudioToText PRIVATE cxx_std_23)

find_path(SHERPA_INCLUDE_DIR sherpa-onnx/c-api/c-api.h REQUIRED)
add_executable(LiveSubtitle WIN32 src/app/LiveSubtitleMain.cpp src/audio/WasapiCapture.cpp)
target_include_directories(LiveSubtitle PRIVATE src "${SHERPA_INCLUDE_DIR}")
target_link_libraries(LiveSubtitle PRIVATE TranslationCore user32 gdi32 ole32)
target_compile_features(LiveSubtitle PRIVATE cxx_std_23)

# Platform-independent audio DSP tests and a scheduler microbenchmark. These
# targets can be built separately without the Windows capture/WinHTTP sources.
add_executable(AudioDspTests tests/AudioDspTests.cpp)
target_include_directories(AudioDspTests PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/src ${CMAKE_CURRENT_SOURCE_DIR}/tests)
add_test(NAME AudioDspTests COMMAND AudioDspTests)

add_executable(PerformanceBenchmarks
    tests/PerformanceBenchmarks.cpp
    src/pipeline/TranslationQueue.cpp
)
target_include_directories(PerformanceBenchmarks PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/include ${CMAKE_CURRENT_SOURCE_DIR}/src)
target_compile_features(PerformanceBenchmarks PRIVATE cxx_std_23)
