cmake_minimum_required(VERSION 3.20)
project(TimingScheduler LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 23)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

if(MSVC)
    add_compile_options(/utf-8 /W4 /DNOMINMAX)
endif()

add_library(TimingScheduler SHARED
    src/timing_scheduler.h
    src/timing_scheduler.cpp
)

target_compile_definitions(TimingScheduler PRIVATE TIMINGSCHEDULER_EXPORTS)
target_include_directories(TimingScheduler PUBLIC ${CMAKE_CURRENT_SOURCE_DIR}/src)

if(MSVC)
    target_compile_options(TimingScheduler PRIVATE $<$<CONFIG:Release>:/O2 /DNDEBUG>)
endif()

if(CMAKE_SIZEOF_VOID_P EQUAL 8)
    set(TS_ARCH_DIR "x64")
else()
    set(TS_ARCH_DIR "x86")
endif()

set_target_properties(TimingScheduler PROPERTIES
    RUNTIME_OUTPUT_DIRECTORY_RELEASE "${CMAKE_CURRENT_SOURCE_DIR}/${TS_ARCH_DIR}"
    LIBRARY_OUTPUT_DIRECTORY_RELEASE "${CMAKE_CURRENT_SOURCE_DIR}"
    ARCHIVE_OUTPUT_DIRECTORY_RELEASE "${CMAKE_CURRENT_SOURCE_DIR}/build/lib"
)

enable_testing()

add_executable(test_timing_scheduler
    tests/test_timing_scheduler.cpp
)
target_link_libraries(test_timing_scheduler PRIVATE TimingScheduler)
target_include_directories(test_timing_scheduler PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/src)

add_test(NAME TimingSchedulerTests COMMAND test_timing_scheduler)
